import AppIntents
import Foundation

/// "Stop" button on the Live Activity. LiveActivityIntents run inside the app's process,
/// so `LiveActivityBridge.onStop` (set by the app) does the actual work. The widget
/// extension compiles this file too, but never sets the handler.
struct StopListeningIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Stop Hey Bro listening"

    init() {}

    func perform() async throws -> some IntentResult {
        await LiveActivityBridge.stopListening()
        return .result()
    }
}

/// Language chip on the Lock Screen card: switches between Turkish and English.
struct SwitchLanguageIntent: LiveActivityIntent {
    static let title: LocalizedStringResource = "Switch Hey Bro language"

    init() {}

    func perform() async throws -> some IntentResult {
        await LiveActivityBridge.switchLanguage()
        return .result()
    }
}

@MainActor
enum LiveActivityBridge {
    static var onStop: (() -> Void)?
    static var onSwitchLanguage: (() -> Void)?

    static func stopListening() {
        onStop?()
    }

    static func switchLanguage() {
        onSwitchLanguage?()
    }
}
