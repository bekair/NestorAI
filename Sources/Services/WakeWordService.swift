import AVFoundation
import NaturalLanguage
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

    @ObservationIgnored private var detector: KeywordDetector?
    @ObservationIgnored private var commandTimeout: Task<Void, Never>?
    @ObservationIgnored private var lastLevelUpdate: TimeInterval = 0
    @ObservationIgnored private var commandWindow: (start: Date, end: Date)?
    @ObservationIgnored private let liveActivity = LiveActivityController()
    @ObservationIgnored private var conversation: ConversationSession?

    /// Without an API key, how long "Hey Bro" keeps the heard state before going back.
    private let noKeyCommandDuration: Duration = .seconds(4)

    var isInConversation: Bool { conversation != nil }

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
            Task { await WakeReplyCache.shared.generateIfNeeded() }
        } catch {
            AudioEngine.shared.setFrameHandler(nil)
            errorMessage = "Could not start the microphone: \(error.localizedDescription)"
        }
    }

    func stop() {
        endConversation()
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
        // During a conversation Gemini is listening already (and may say "bro" itself).
        guard state == .listeningForWakeWord || (state == .listeningToCommand && conversation == nil) else { return }
        detectionCount += 1
        lastDetection = .now
        let turkish = AssistantLanguage.current.prefersTurkish
        append(.system, turkish ? "Seni duydum" : "Wake word detected")
        commandTimeout?.cancel()

        guard let apiKey = KeychainHelper.read(.geminiAPIKey) else {
            giveFeedback(session: nil)
            append(.system, turkish
                ? "Konuşabilmem için Ayarlar'a Gemini API anahtarını ekle."
                : "Add your Gemini API key in Settings so I can talk.")
            startCommandWindow(until: Date.now.addingTimeInterval(TimeInterval(noKeyCommandDuration.components.seconds)))
            commandTimeout = Task { [weak self, noKeyCommandDuration] in
                try? await Task.sleep(for: noKeyCommandDuration)
                guard !Task.isCancelled, let self, self.state == .listeningToCommand else { return }
                self.commandWindow = nil
                self.setState(.listeningForWakeWord)
            }
            setState(.listeningToCommand, alert: UIApplication.shared.applicationState != .active)
            return
        }

        let session = ConversationSession(apiKey: apiKey, turkishFirst: turkish)
        conversation = session
        session.onPhaseChange = { [weak self] phase in self?.conversationPhaseChanged(phase) }
        session.onUserText = { [weak self] text in self?.updateLastLine(.user, text) }
        session.onAssistantText = { [weak self] text in self?.updateLastLine(.assistant, text) }
        session.onEnd = { [weak self] reason in self?.conversationEnded(reason) }
        // Starts echo cancellation (restarts the engine), so feedback is played afterwards.
        session.start()
        giveFeedback(session: session)

        startCommandWindow(until: session.idleDeadline ?? Date.now.addingTimeInterval(AppConfig.conversationIdleTimeout))
        setState(.listeningToCommand, alert: UIApplication.shared.applicationState != .active)
    }

    private func giveFeedback(session: ConversationSession?) {
        AudioEngine.shared.playChime()

        if UIApplication.shared.applicationState == .active {
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        }

        let spokenReply = UserDefaults.standard.object(forKey: StorageKeys.spokenWakeReply) as? Bool ?? true
        guard spokenReply, let session,
              let clip = WakeReplyCache.shared.randomClip(turkish: AssistantLanguage.current.prefersTurkish)
        else { return }
        Task { [weak session] in
            try? await Task.sleep(for: .milliseconds(220)) // let the chime ring first
            session?.playGreeting(clip)
        }
    }

    // MARK: - Conversation

    private func conversationPhaseChanged(_ phase: ConversationSession.Phase) {
        switch phase {
        case .listening:
            startCommandWindow(until: conversation?.idleDeadline ?? Date.now.addingTimeInterval(AppConfig.conversationIdleTimeout))
            setState(.listeningToCommand)
        case .thinking:
            setState(.thinking)
        case .speaking:
            setState(.speaking)
        }
    }

    private func conversationEnded(_ reason: String?) {
        conversation = nil
        commandWindow = nil
        if let reason {
            errorMessage = reason
            append(.system, reason)
        }
        if state != .sleeping { setState(.listeningForWakeWord) }
    }

    private func endConversation() {
        guard let session = conversation else { return }
        session.onEnd = nil
        session.end()
        conversation = nil
        commandWindow = nil
    }

    private func startCommandWindow(until end: Date) {
        let now = Date.now
        commandWindow = (now, max(end, now.addingTimeInterval(1)))
    }

    /// Streams a growing transcript into the last bubble of that role (or starts a new one).
    private func updateLastLine(_ role: TranscriptLine.Role, _ text: String) {
        guard !text.isEmpty else { return }
        if role == .user { rememberSpokenLanguage(text) }
        if let last = transcript.indices.last, transcript[last].role == role {
            transcript[last].text = text
        } else {
            append(role, text)
        }
    }

    /// Detects Turkish vs English on-device, so the next "Efendim?"/"Yes?" matches.
    private func rememberSpokenLanguage(_ text: String) {
        guard text.count >= 6 else { return }
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.turkish, .english]
        recognizer.processString(text)
        guard let best = recognizer.languageHypotheses(withMaximum: 1).first,
              best.value > 0.7 else { return }
        let code = best.key == .turkish ? "tr" : "en"
        guard UserDefaults.standard.string(forKey: StorageKeys.lastSpokenLanguage) != code else { return }
        UserDefaults.standard.set(code, forKey: StorageKeys.lastSpokenLanguage)
        refreshLiveActivity()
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
        endConversation()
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
