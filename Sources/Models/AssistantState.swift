import Foundation

/// Voice pipeline state. Drives the orb, the status pill and (later) Gemini Live.
enum AssistantState: Equatable {
    case sleeping
    case listeningForWakeWord
    case listeningToCommand
    case thinking
    case speaking

    var statusText: String {
        switch self {
        case .sleeping: return "Sleeping"
        case .listeningForWakeWord: return "Listening for \"Hey Bro\""
        case .listeningToCommand: return "Listening…"
        case .thinking: return "Thinking…"
        case .speaking: return "Speaking…"
        }
    }

    var isActive: Bool { self != .sleeping }
}

enum AssistantLanguage: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case turkish = "TR"
    case english = "EN"

    var id: String { rawValue }
}

struct TranscriptLine: Identifiable, Equatable {
    enum Role { case user, assistant, system }

    let id = UUID()
    let role: Role
    let text: String
    let date: Date

    init(role: Role, text: String, date: Date = .now) {
        self.role = role
        self.text = text
        self.date = date
    }
}

enum StorageKeys {
    static let assistantLanguage = "assistantLanguage"
    static let wakeWordEnabled = "wakeWordEnabled"
}
