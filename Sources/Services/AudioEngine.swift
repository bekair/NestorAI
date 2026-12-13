import AVFoundation

/// Owns the app's single `AVAudioEngine` and microphone tap.
///
/// Every input buffer is converted to 16 kHz mono Float32 and handed to the current
/// frame handler (the wake-word detector now, Gemini Live in Phase 2), so the
/// microphone never has to be torn down when the consumer changes.
final class AudioEngine {
    static let shared = AudioEngine()

    /// Called on the audio thread with 16 kHz mono samples and their RMS level (0...1).
    typealias FrameHandler = @Sendable (_ samples: [Float], _ level: Float) -> Void

    static let sampleRate: Double = 16_000

    /// Called on the main queue when the engine stopped and could not restart
    /// (for example after an interruption that did not end cleanly).
    var onUnexpectedStop: ((String) -> Void)?

    private let engine = AVAudioEngine()
    private let targetFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32,
        sampleRate: AudioEngine.sampleRate,
        channels: 1,
        interleaved: false
    )!
    private var converter: AVAudioConverter?
    private let handlerLock = NSLock()
    private var frameHandler: FrameHandler?
    private var liveHandler: (@Sendable ([Float]) -> Void)?
    private(set) var isRunning = false
    private var observers: [NSObjectProtocol] = []
    /// When we last rebuilt the engine on purpose; the config-change notification that
    /// follows (delivered asynchronously) is ignored for a short while.
    private var lastReconfigure: TimeInterval = 0

    // Gemini speech (24 kHz) and wake-reply clips.
    private let speechPlayer = AVAudioPlayerNode()
    private let speechFormat = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: 24_000, channels: 1, interleaved: false
    )!
    private let speechLock = NSLock()
    private var pendingSpeechBuffers = 0

    /// Called on the main queue whenever all queued speech has finished playing.
    var onSpeechDrained: (() -> Void)?

    // Feedback chime, played through the same engine so it works while the screen is
    // locked and ignores the ring/silent switch (unlike system sounds).
    private let chimePlayer = AVAudioPlayerNode()
    private let chimeFormat = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 1)!
    private lazy var chimeBuffer: AVAudioPCMBuffer? = Self.makeChime(format: chimeFormat)

    private init() {
        engine.attach(chimePlayer)
        engine.connect(chimePlayer, to: engine.mainMixerNode, format: chimeFormat)
        engine.attach(speechPlayer)
        engine.connect(speechPlayer, to: engine.mainMixerNode, format: speechFormat)
        observeSession()
    }

    /// Plays a short rising two-note chime. No-op when the engine is not running.
    func playChime() {
        guard isRunning, let chimeBuffer else { return }
        chimePlayer.scheduleBuffer(chimeBuffer, at: nil, options: .interrupts)
        if !chimePlayer.isPlaying { chimePlayer.play() }
    }

    private static func makeChime(format: AVAudioFormat) -> AVAudioPCMBuffer? {
        let sampleRate = format.sampleRate
        let duration = 0.34
        let frameCount = AVAudioFrameCount(sampleRate * duration)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frameCount),
              let channel = buffer.floatChannelData?[0] else { return nil }
        buffer.frameLength = frameCount

        // (start time, frequency) of each note; each decays exponentially.
        let notes: [(start: Double, frequency: Double)] = [(0.0, 880), (0.11, 1_318.5)]
        for frame in 0..<Int(frameCount) {
            let t = Double(frame) / sampleRate
            var sample = 0.0
            for note in notes where t >= note.start {
                let local = t - note.start
                let attack = min(1, local / 0.008)
                let envelope = attack * exp(-local * 14)
                sample += 0.32 * envelope * sin(2 * .pi * note.frequency * local)
            }
            channel[frame] = Float(sample)
        }
        return buffer
    }

    func setFrameHandler(_ handler: FrameHandler?) {
        handlerLock.lock()
        frameHandler = handler
        handlerLock.unlock()
    }

    /// Second consumer of the same 16 kHz frames (Gemini Live uplink).
    func setLiveHandler(_ handler: (@Sendable ([Float]) -> Void)?) {
        handlerLock.lock()
        liveHandler = handler
        handlerLock.unlock()
    }

    // MARK: - Speech playback

    /// Queues 24 kHz, 16-bit little-endian mono PCM for playback.
    func enqueueSpeech(_ pcm: Data) {
        guard isRunning else { return }
        let frames = pcm.count / 2
        guard frames > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: speechFormat, frameCapacity: AVAudioFrameCount(frames)),
              let channel = buffer.floatChannelData?[0] else { return }
        buffer.frameLength = AVAudioFrameCount(frames)
        pcm.withUnsafeBytes { raw in
            for i in 0..<frames {
                let sample = Int16(littleEndian: raw.loadUnaligned(fromByteOffset: i * 2, as: Int16.self))
                channel[i] = Float(sample) / 32_768
            }
        }

        speechLock.lock()
        pendingSpeechBuffers += 1
        speechLock.unlock()
        speechPlayer.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            self?.speechBufferFinished()
        }
        if !speechPlayer.isPlaying { speechPlayer.play() }
    }

    /// Drops everything queued (used when the user interrupts Gemini).
    func flushSpeech() {
        speechPlayer.stop()
        speechLock.lock()
        pendingSpeechBuffers = 0
        speechLock.unlock()
    }

    var isSpeechPlaying: Bool {
        speechLock.lock()
        defer { speechLock.unlock() }
        return pendingSpeechBuffers > 0
    }

    private func speechBufferFinished() {
        speechLock.lock()
        pendingSpeechBuffers = max(0, pendingSpeechBuffers - 1)
        let drained = pendingSpeechBuffers == 0
        speechLock.unlock()
        if drained {
            DispatchQueue.main.async { [weak self] in self?.onSpeechDrained?() }
        }
    }

    // MARK: - Echo cancellation

    /// Turns on Apple's voice processing (echo cancellation) so Gemini does not hear itself
    /// through the speaker. Rebuilds the engine; returns whether it is now enabled.
    @discardableResult
    func setEchoCancellation(_ enabled: Bool) -> Bool {
        let input = engine.inputNode
        guard isRunning, input.isVoiceProcessingEnabled != enabled else {
            return input.isVoiceProcessingEnabled
        }
        lastReconfigure = ProcessInfo.processInfo.systemUptime

        input.removeTap(onBus: 0)
        engine.stop()
        do {
            try input.setVoiceProcessingEnabled(enabled)
            if enabled {
                // Keep other apps' audio (music, podcasts) as loud as possible.
                input.voiceProcessingOtherAudioDuckingConfiguration =
                    AVAudioVoiceProcessingOtherAudioDuckingConfiguration(
                        enableAdvancedDucking: false,
                        duckingLevel: .min
                    )
            }
        } catch {
            // Not fatal: the conversation falls back to not listening while Gemini speaks.
        }
        do {
            try installTap()
            engine.prepare()
            try engine.start()
        } catch {
            isRunning = false
            onUnexpectedStop?("Could not restart the microphone: \(error.localizedDescription)")
        }
        return input.isVoiceProcessingEnabled
    }

    var isEchoCancelling: Bool { engine.inputNode.isVoiceProcessingEnabled }

    func start() throws {
        guard !isRunning else { return }
        try configureSession()
        try installTap()
        engine.prepare()
        try engine.start()
        isRunning = true
    }

    func stop() {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
        flushSpeech()
        if engine.inputNode.isVoiceProcessingEnabled {
            lastReconfigure = ProcessInfo.processInfo.systemUptime
            try? engine.inputNode.setVoiceProcessingEnabled(false)
        }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Setup

    private func configureSession() throws {
        let session = AVAudioSession.sharedInstance()
        // `.allowBluetooth` is the HFP option (renamed `.allowBluetoothHFP` in the iOS 26 SDK).
        try session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.mixWithOthers, .defaultToSpeaker, .allowBluetooth]
        )
        // Do not request a 16 kHz hardware rate: when the hardware switches rate, the input
        // node's cached format no longer matches and installTap throws an uncatchable
        // exception. We keep the native rate and convert in `process`.
        try? session.setPreferredIOBufferDuration(0.02)
        try session.setActive(true)
    }

    private func installTap() throws {
        let input = engine.inputNode
        // The hardware format is what installTap validates against.
        let hardwareFormat = input.inputFormat(forBus: 0)
        guard hardwareFormat.sampleRate > 0, hardwareFormat.channelCount > 0 else {
            throw AudioEngineError.noInput
        }
        converter = nil // rebuilt from the first buffer's real format

        input.removeTap(onBus: 0)
        // `format: nil` lets the engine use the node's current format, which avoids the
        // "format mismatch" exception after route or sample-rate changes.
        input.installTap(onBus: 0, bufferSize: 1_600, format: nil) { [weak self] buffer, _ in
            self?.process(buffer)
        }
    }

    private func process(_ buffer: AVAudioPCMBuffer) {
        // Called only on the tap's audio thread, so the converter needs no locking.
        if converter == nil || converter?.inputFormat != buffer.format {
            converter = AVAudioConverter(from: buffer.format, to: targetFormat)
        }
        guard let converter else { return }
        let ratio = targetFormat.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: targetFormat, frameCapacity: capacity) else { return }

        var delivered = false
        var error: NSError?
        converter.convert(to: output, error: &error) { _, status in
            if delivered {
                status.pointee = .noDataNow
                return nil
            }
            delivered = true
            status.pointee = .haveData
            return buffer
        }
        guard error == nil, output.frameLength > 0, let channel = output.floatChannelData?[0] else { return }

        let samples = Array(UnsafeBufferPointer(start: channel, count: Int(output.frameLength)))
        var sumOfSquares: Float = 0
        for sample in samples { sumOfSquares += sample * sample }
        let rms = (sumOfSquares / Float(samples.count)).squareRoot()
        let level = min(1, rms * 8)

        handlerLock.lock()
        let handler = frameHandler
        let live = liveHandler
        handlerLock.unlock()
        handler?(samples, level)
        live?(samples)
    }

    // MARK: - Interruptions & route changes

    private func observeSession() {
        let center = NotificationCenter.default

        observers.append(center.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: .main
        ) { [weak self] note in
            self?.handleInterruption(note)
        })

        // Fires when the input format changes (e.g. AirPods connect) — the tap must be rebuilt.
        observers.append(center.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            guard let self,
                  ProcessInfo.processInfo.systemUptime - self.lastReconfigure > 1.5 else { return }
            self.restart(reason: "Audio route changed")
        })

        observers.append(center.addObserver(
            forName: AVAudioSession.mediaServicesWereResetNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.restart(reason: "Audio services were reset")
        })
    }

    private func handleInterruption(_ note: Notification) {
        guard let raw = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
              let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch type {
        case .began:
            // The system already paused the engine; keep `isRunning` so we know to resume.
            break
        case .ended:
            restart(reason: "Audio was interrupted (call or Siri)")
        @unknown default:
            break
        }
    }

    private func restart(reason: String) {
        guard isRunning else { return }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        isRunning = false
        do {
            try start()
        } catch {
            onUnexpectedStop?("\(reason) and listening could not resume: \(error.localizedDescription)")
        }
    }
}

enum AudioEngineError: LocalizedError {
    case noInput
    case converterUnavailable

    var errorDescription: String? {
        switch self {
        case .noInput: return "No microphone input is available."
        case .converterUnavailable: return "Could not convert microphone audio to 16 kHz."
        }
    }
}
