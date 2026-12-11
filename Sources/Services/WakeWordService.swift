import AVFoundation
import AudioToolbox
import Observation

/// Listens for "Hey Bro" through the shared `AudioEngine` and exposes the
/// assistant state the UI renders.
@Observable
@MainActor
final class WakeWordService {
    private(set) var state: AssistantState = .sleeping
    private(set) var errorMessage: String?
    private(set) var audioLevel: Float = 0
    private(set) var detectionCount = 0
    private(set) var lastDetection: Date?
    private(set) var transcript: [TranscriptLine] = []

    let threshold: Float = 0.25

    /// Phase 2 hooks Gemini Live in here.
    @ObservationIgnored var onWakeWordDetected: (() -> Void)?

    @ObservationIgnored private var detector: KeywordDetector?
    @ObservationIgnored private var commandTimeout: Task<Void, Never>?
    @ObservationIgnored private var lastLevelUpdate: TimeInterval = 0

    /// How long the placeholder "listening to command" state lasts until Gemini Live exists.
    private let placeholderCommandDuration: Duration = .seconds(5)

    init() {
        AudioEngine.shared.onUnexpectedStop = { [weak self] message in
            Task { @MainActor in self?.handleUnexpectedStop(message) }
        }
    }

    func start() async {
        guard state == .sleeping else { return }
        errorMessage = nil

        guard await AVAudioApplication.requestRecordPermission() else {
            errorMessage = "Microphone access is off. Turn it on in Settings › Nestor AI."
            return
        }

        if detector == nil {
            guard let created = KeywordDetector(threshold: threshold) else {
                errorMessage = "The wake-word model is missing from this build."
                return
            }
            created.onDetect = { [weak self] keyword in
                Task { @MainActor in self?.handleDetection(keyword) }
            }
            detector = created
        }
        guard let detector else { return }

        AudioEngine.shared.setFrameHandler { [weak self] samples, level in
            detector.accept(samples)
            Task { @MainActor in self?.updateLevel(level) }
        }

        do {
            try AudioEngine.shared.start()
            state = .listeningForWakeWord
        } catch {
            AudioEngine.shared.setFrameHandler(nil)
            errorMessage = "Could not start the microphone: \(error.localizedDescription)"
        }
    }

    func stop() {
        commandTimeout?.cancel()
        AudioEngine.shared.setFrameHandler(nil)
        AudioEngine.shared.stop()
        detector?.reset()
        audioLevel = 0
        state = .sleeping
    }

    // MARK: - Private

    private func handleDetection(_ keyword: String) {
        guard state == .listeningForWakeWord else { return }
        detectionCount += 1
        lastDetection = .now
        AudioServicesPlaySystemSound(1113) // short "begin listening" tone
        state = .listeningToCommand
        append(.system, "Wake word detected")
        onWakeWordDetected?()

        commandTimeout?.cancel()
        commandTimeout = Task { [weak self, placeholderCommandDuration] in
            try? await Task.sleep(for: placeholderCommandDuration)
            guard !Task.isCancelled, let self, self.state == .listeningToCommand else { return }
            self.state = .listeningForWakeWord
        }
    }

    private func updateLevel(_ level: Float) {
        // Throttle UI updates to ~20 per second.
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLevelUpdate > 0.05 else { return }
        lastLevelUpdate = now
        audioLevel = level
    }

    private func handleUnexpectedStop(_ message: String) {
        commandTimeout?.cancel()
        AudioEngine.shared.setFrameHandler(nil)
        audioLevel = 0
        state = .sleeping
        errorMessage = message
    }

    private func append(_ role: TranscriptLine.Role, _ text: String) {
        transcript.append(TranscriptLine(role: role, text: text))
        if transcript.count > 50 { transcript.removeFirst(transcript.count - 50) }
    }
}
