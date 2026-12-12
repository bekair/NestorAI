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

@MainActor
enum LiveActivityBridge {
    static var onStop: (() -> Void)?

    static func stopListening() {
        onStop?()
    }
}
