import AVFoundation
import Observation
import UIKit

/// Listens for "Hey Bro" through the shared `AudioEngine`, gives feedback when it hears it
/// (chime, haptic, spoken reply, Live Activity) and exposes the state the UI renders.
@Observable
@MainActor
final class WakeWordService {
    private(set) var state: AssistantState = .sleeping
    private(set) var errorMessage: String?
    private(set) var audioLevel: Float = 0
    private(set) var detectionCount = 0
    private(set) var lastDetection: Date?
    private(set) var transcript: [TranscriptLine] = []
    private(set) var sensitivity: WakeSensitivity = .current

    /// Refreshed after every Live Activity call so the diagnostics view updates.
    private(set) var liveActivityStatus = ""

    /// Phase 2 hooks Gemini Live in here.
    @ObservationIgnored var onWakeWordDetected: (() -> Void)?

    @ObservationIgnored private var detector: KeywordDetector?
    @ObservationIgnored private var commandTimeout: Task<Void, Never>?
    @ObservationIgnored private var lastLevelUpdate: TimeInterval = 0
    @ObservationIgnored private var commandWindow: (start: Date, end: Date)?
    @ObservationIgnored private let liveActivity = LiveActivityController()
    @ObservationIgnored private let speech = AVSpeechSynthesizer()

    /// How long the placeholder "listening to command" state lasts until Gemini Live exists.
    private let placeholderCommandDuration: Duration = .seconds(4)

    init() {
        AudioEngine.shared.onUnexpectedStop = { [weak self] message in
            Task { @MainActor in self?.handleUnexpectedStop(message) }
        }
        LiveActivityBridge.onStop = { [weak self] in
            UserDefaults.standard.set(false, forKey: StorageKeys.wakeWordEnabled)
            self?.stop()
        }
        LiveActivityBridge.onSwitchLanguage = { [weak self] in
            // Toggle between explicit TR and EN (from Auto, switch away from the current one).
            let next: AssistantLanguage = AssistantLanguage.current.prefersTurkish ? .english : .turkish
            UserDefaults.standard.set(next.rawValue, forKey: StorageKeys.assistantLanguage)
            self?.refreshLiveActivity()
        }
        liveActivity.endLeftovers()
    }

    func start() async {
        guard state == .sleeping else { return }
        errorMessage = nil

        guard await AVAudioApplication.requestRecordPermission() else {
            errorMessage = "Microphone access is off. Turn it on in Settings › Nestor AI."
            return
        }
        guard installDetector() else { return }

        do {
            try AudioEngine.shared.start()
            setState(.listeningForWakeWord)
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
        setState(.sleeping)
    }

    /// Rebuilds the spotter with the new sensitivity; takes effect immediately while listening.
    func setSensitivity(_ newValue: WakeSensitivity) {
        guard newValue != sensitivity else { return }
        sensitivity = newValue
        detector = nil
        if state.isActive { _ = installDetector() }
    }

    /// Called when the app comes to the foreground: (re)starts the Live Activity, which
    /// iOS only allows from the foreground, and re-reads the language.
    func refreshLiveActivity() {
        guard state.isActive else {
            liveActivity.end()
            liveActivityStatus = liveActivity.statusSummary
            return
        }
        liveActivity.show(activityState())
        liveActivityStatus = liveActivity.statusSummary
    }

    /// Diagnostics button: starts a Live Activity right now and records what iOS says.
    func testLiveActivity() {
        liveActivity.test(activityState())
        liveActivityStatus = liveActivity.statusSummary
        // Give the async request a moment, then refresh again.
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            guard let self else { return }
            self.liveActivityStatus = self.liveActivity.statusSummary
        }
    }

    // MARK: - Private

    @discardableResult
    private func installDetector() -> Bool {
        if detector == nil {
            guard let created = KeywordDetector(threshold: sensitivity.threshold, score: sensitivity.score) else {
                errorMessage = "The wake-word model is missing from this build."
                return false
            }
            created.onDetect = { [weak self] keyword in
                Task { @MainActor in self?.handleDetection(keyword) }
            }
            detector = created
        }
        guard let detector else { return false }

        AudioEngine.shared.setFrameHandler { [weak self] samples, level in
            detector.accept(samples)
            Task { @MainActor in self?.updateLevel(level) }
        }
        return true
    }

    private func handleDetection(_ keyword: String) {
        // Saying it again while already listening restarts the command window.
        guard state == .listeningForWakeWord || state == .listeningToCommand else { return }
        detectionCount += 1
        lastDetection = .now
        append(.system, AssistantLanguage.current.prefersTurkish ? "Seni duydum" : "Wake word detected")

        giveFeedback()

        commandTimeout?.cancel()
        let now = Date.now
        commandWindow = (now, now.addingTimeInterval(TimeInterval(placeholderCommandDuration.components.seconds)))
        commandTimeout = Task { [weak self, placeholderCommandDuration] in
            try? await Task.sleep(for: placeholderCommandDuration)
            guard !Task.isCancelled, let self, self.state == .listeningToCommand else { return }
            self.commandWindow = nil
            self.setState(.listeningForWakeWord)
        }
        setState(.listeningToCommand, alert: UIApplication.shared.applicationState != .active)
        onWakeWordDetected?()
    }

    private func giveFeedback() {
        AudioEngine.shared.playChime()

        if UIApplication.shared.applicationState == .active {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }

        let spokenReply = UserDefaults.standard.object(forKey: StorageKeys.spokenWakeReply) as? Bool ?? true
        if spokenReply {
            let turkish = AssistantLanguage.current.prefersTurkish
            let utterance = AVSpeechUtterance(string: turkish ? "Efendim?" : "Yes?")
            utterance.voice = AVSpeechSynthesisVoice(language: turkish ? "tr-TR" : "en-US")
            utterance.preUtteranceDelay = 0.3 // let the chime finish first
            speech.stopSpeaking(at: .immediate)
            speech.speak(utterance)
        }
    }

    private func setState(_ newState: AssistantState, alert: Bool = false) {
        state = newState
        if newState == .sleeping {
            liveActivity.end()
        } else {
            liveActivity.show(activityState(), alert: alert)
        }
        liveActivityStatus = liveActivity.statusSummary
    }

    private func activityState() -> NestorActivityAttributes.ContentState {
        let phase: NestorActivityAttributes.ContentState.Phase
        switch state {
        case .sleeping, .listeningForWakeWord: phase = .listening
        case .listeningToCommand: phase = .heard
        case .thinking: phase = .thinking
        case .speaking: phase = .speaking
        }
        return .init(
            phase: phase,
            detections: detectionCount,
            lastDetection: lastDetection,
            turkish: AssistantLanguage.current.prefersTurkish,
            commandStartedAt: state == .listeningToCommand ? commandWindow?.start : nil,
            commandEndsAt: state == .listeningToCommand ? commandWindow?.end : nil
        )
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
        setState(.sleeping)
        errorMessage = message
    }

    private func append(_ role: TranscriptLine.Role, _ text: String) {
        transcript.append(TranscriptLine(role: role, text: text))
        if transcript.count > 50 { transcript.removeFirst(transcript.count - 50) }
    }
}
