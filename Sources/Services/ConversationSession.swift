import Foundation

/// One spoken conversation with Gemini Live, from "Hey Bro" until both sides go quiet.
///
/// Streams the shared microphone to Gemini, plays its replies, handles barge-in
/// (talking over Gemini), and reconnects transparently when Google ends the connection.
@MainActor
final class ConversationSession {
    enum Phase { case listening, thinking, speaking }

    var onPhaseChange: ((Phase) -> Void)?
    var onUserText: ((String) -> Void)?        // full text of the user's current turn so far
    var onAssistantText: ((String) -> Void)?   // full text of Gemini's current turn so far
    var onEnd: ((String?) -> Void)?            // nil = ended normally

    private(set) var phase: Phase = .listening
    private(set) var idleDeadline: Date?

    private let apiKey: String
    private let turkishFirst: Bool
    private var client: GeminiLiveClient?
    private var resumptionHandle: String?
    private var reconnects = 0
    private var ready = false
    private var ended = false
    private var echoCancelling = false
    private var userTurn = ""
    private var assistantTurn = ""
    private var turnFinished = false
    private var greetingPlaying = false
    /// Raised each time the server rejects the setup: 1 drops resumption/compression,
    /// 2 also drops Google Search.
    private var fallbackLevel = 0

    /// Last reason Gemini closed a connection, for the diagnostics panel.
    static var lastCloseReason: String?
    private var idleTask: Task<Void, Never>?
    private var thinkingTask: Task<Void, Never>?
    private let uplink = Uplink()

    init(apiKey: String, turkishFirst: Bool) {
        self.apiKey = apiKey
        self.turkishFirst = turkishFirst
    }

    // MARK: - Lifecycle

    func start() {
        LocationService.shared.refresh()
        echoCancelling = AudioEngine.shared.setEchoCancellation(true)
        uplink.muteWhileSpeaking = !echoCancelling

        AudioEngine.shared.onSpeechDrained = { [weak self] in self?.speechDrained() }
        AudioEngine.shared.setLiveHandler { [uplink] samples in uplink.accept(samples) }
        // Weather goes into the instructions, so get it first if stale (mic audio is
        // buffered meanwhile, and the greeting clip covers the wait).
        Task { [weak self] in
            await WeatherProvider.shared.refreshIfStale(timeout: 1.5)
            guard let self, !self.ended else { return }
            self.connect()
        }
        resetIdleTimer()
    }

    /// Plays the cached "Efendim?" clip. Without echo cancellation the mic is muted
    /// meanwhile, so Gemini doesn't answer its own greeting.
    func playGreeting(_ pcm: Data) {
        guard !ended else { return }
        greetingPlaying = true
        uplink.speaking = true
        AudioEngine.shared.enqueueSpeech(pcm)
    }

    func end(reason: String? = nil) {
        guard !ended else { return }
        ended = true
        idleTask?.cancel()
        thinkingTask?.cancel()
        AudioEngine.shared.setLiveHandler(nil)
        AudioEngine.shared.onSpeechDrained = nil
        AudioEngine.shared.flushSpeech()
        uplink.client = nil
        client?.onEvent = nil
        client?.close()
        client = nil
        if echoCancelling { AudioEngine.shared.setEchoCancellation(false) }
        onEnd?(reason)
    }

    // MARK: - Connection

    private func connect() {
        ready = false
        uplink.client = nil
        let client = GeminiLiveClient()
        client.onEvent = { [weak self] event in self?.handle(event) }
        self.client = client
        client.connect(apiKey: apiKey, setup: setupMessage())
    }

    private func reconnect() {
        guard !ended else { return }
        reconnects += 1
        guard reconnects <= 3 else {
            end(reason: turkishFirst ? "Gemini bağlantısı koptu." : "Lost the connection to Gemini.")
            return
        }
        client?.onEvent = nil
        client?.close()
        connect()
    }

    private func setupMessage() -> [String: Any] {
        var resumption: [String: Any] = [:]
        if let resumptionHandle { resumption["handle"] = resumptionHandle }
        var setup: [String: Any] = [
            "model": "models/\(AppConfig.liveModel)",
            "generationConfig": [
                "responseModalities": ["AUDIO"],
                "speechConfig": [
                    "voiceConfig": ["prebuiltVoiceConfig": ["voiceName": AppConfig.voiceName]],
                ],
            ],
            "systemInstruction": ["parts": [["text": SystemPrompt.make(
                language: AssistantLanguage.current,
                place: LocationService.shared.placeForAssistant,
                weather: WeatherProvider.shared.snapshot
            )]]],
            "inputAudioTranscription": [String: Any](),
            "outputAudioTranscription": [String: Any](),
        ]
        if fallbackLevel < 2 {
            setup["tools"] = [["googleSearch": [String: Any]()]]
        }
        if fallbackLevel < 1 {
            setup["sessionResumption"] = resumption
            setup["contextWindowCompression"] = ["slidingWindow": [String: Any]()]
        }
        return setup
    }

    // MARK: - Events

    private func handle(_ event: GeminiLiveClient.Event) {
        guard !ended else { return }
        switch event {
        case .setupComplete:
            ready = true
            reconnects = 0
            uplink.client = client

        case .inputTranscript(let text):
            if turnFinished {
                // A new user turn starts.
                userTurn = ""
                assistantTurn = ""
                turnFinished = false
            }
            userTurn += text
            onUserText?(userTurn.trimmingCharacters(in: .whitespaces))
            resetIdleTimer()
            if phase != .speaking { scheduleThinking() }

        case .audio(let pcm):
            thinkingTask?.cancel()
            AudioEngine.shared.enqueueSpeech(pcm)
            uplink.speaking = true
            setPhase(.speaking)
            resetIdleTimer()

        case .outputTranscript(let text):
            assistantTurn += text
            onAssistantText?(assistantTurn.trimmingCharacters(in: .whitespaces))
            resetIdleTimer()

        case .interrupted:
            // The user talked over Gemini: stop playback right away and listen.
            AudioEngine.shared.flushSpeech()
            uplink.speaking = false
            finishTurn()
            setPhase(.listening)

        case .turnComplete:
            finishTurn()
            if !AudioEngine.shared.isSpeechPlaying {
                uplink.speaking = false
                setPhase(.listening)
            }
            resetIdleTimer()

        case .goAway:
            // Google is about to close this connection; resume on a new one.
            if resumptionHandle != nil { reconnect() }

        case .resumptionHandle(let handle):
            resumptionHandle = handle

        case .toolCall(let calls):
            // No app tools yet (Phase 3+). Answer honestly so Gemini can tell the user.
            let responses: [[String: Any]] = calls.map { call in
                [
                    "id": call["id"] ?? "",
                    "name": call["name"] ?? "",
                    "response": [
                        "status": "unsupported",
                        "reason": "This action is not available in Nestor yet.",
                        "alternative": "Tell the user it is coming in a later version.",
                    ],
                ]
            }
            client?.sendToolResponses(responses)

        case .closed(let reason):
            guard let reason else { return }
            Self.lastCloseReason = reason
            if ready, resumptionHandle != nil {
                reconnect()
            } else if !ready, fallbackLevel < 2, !isKeyError(reason) {
                // The server refused the setup (e.g. a field this model doesn't support):
                // retry with fewer options, keeping Google Search as long as possible.
                fallbackLevel += 1
                reconnect()
            } else {
                end(reason: friendlyError(reason))
            }
        }
    }

    private func finishTurn() {
        turnFinished = true
        thinkingTask?.cancel()
    }

    private func speechDrained() {
        if greetingPlaying {
            greetingPlaying = false
            if phase != .speaking { uplink.speaking = false }
        }
        guard !ended, phase == .speaking else { return }
        uplink.speaking = false
        setPhase(.listening)
        resetIdleTimer()
    }

    private func setPhase(_ newPhase: Phase) {
        guard newPhase != phase else { return }
        phase = newPhase
        onPhaseChange?(newPhase)
    }

    /// Shows "Thinking…" once the user has paused for a moment and Gemini hasn't spoken yet.
    private func scheduleThinking() {
        thinkingTask?.cancel()
        thinkingTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, let self, self.phase == .listening else { return }
            self.setPhase(.thinking)
        }
    }

    private func resetIdleTimer() {
        idleTask?.cancel()
        idleDeadline = Date.now.addingTimeInterval(AppConfig.conversationIdleTimeout)
        idleTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(AppConfig.conversationIdleTimeout))
            guard !Task.isCancelled, let self else { return }
            // Never cut Gemini off mid-sentence or mid-thought.
            if self.phase == .speaking || self.phase == .thinking {
                self.resetIdleTimer()
            } else {
                self.end()
            }
        }
    }

    private func isKeyError(_ reason: String) -> Bool {
        let lower = reason.lowercased()
        return lower.contains("api key") || lower.contains("api_key") || lower.contains("permission")
            || lower.contains("http 400") || lower.contains("http 401") || lower.contains("http 403")
    }

    private func friendlyError(_ reason: String) -> String {
        if isKeyError(reason) {
            return turkishFirst
                ? "Gemini API anahtarı geçersiz görünüyor. Ayarlar'dan kontrol et."
                : "The Gemini API key looks invalid. Check it in Settings."
        }
        return (turkishFirst ? "Gemini bağlantısı kapandı: " : "Gemini connection closed: ") + reason
    }
}

/// Converts 16 kHz Float32 mic frames to PCM16 and sends them in ~100 ms chunks.
/// Lives on the audio thread; all state is guarded by a lock.
private final class Uplink: @unchecked Sendable {
    private let lock = NSLock()
    private var pending = Data()
    private var _client: GeminiLiveClient?
    private var _speaking = false
    private var _muteWhileSpeaking = false

    var client: GeminiLiveClient? {
        get { lock.withLock { _client } }
        set { lock.withLock { _client = newValue; if newValue == nil { pending.removeAll() } } }
    }
    var speaking: Bool {
        get { lock.withLock { _speaking } }
        set { lock.withLock { _speaking = newValue } }
    }
    var muteWhileSpeaking: Bool {
        get { lock.withLock { _muteWhileSpeaking } }
        set { lock.withLock { _muteWhileSpeaking = newValue } }
    }

    private static let chunkBytes = 3_200 // 100 ms at 16 kHz, 16-bit

    func accept(_ samples: [Float]) {
        lock.lock()
        let muted = _muteWhileSpeaking && _speaking
        if muted {
            lock.unlock()
            return
        }
        pending.reserveCapacity(pending.count + samples.count * 2)
        for sample in samples {
            let clamped = max(-1, min(1, sample))
            var value = Int16(clamped * 32_767).littleEndian
            withUnsafeBytes(of: &value) { pending.append(contentsOf: $0) }
        }
        guard let client = _client else {
            // Not connected yet: keep the last ~2 s so the first words aren't lost.
            if pending.count > 64_000 { pending.removeFirst(pending.count - 64_000) }
            lock.unlock()
            return
        }
        guard pending.count >= Self.chunkBytes else {
            lock.unlock()
            return
        }
        let chunk = pending
        pending.removeAll(keepingCapacity: true)
        lock.unlock()
        client.sendAudio(chunk)
    }
}
