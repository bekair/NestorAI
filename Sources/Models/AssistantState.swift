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
    var text: String
    let date: Date

    init(role: Role, text: String, date: Date = .now) {
        self.role = role
        self.text = text
        self.date = date
    }
}

extension AssistantLanguage {
    /// Whether spoken/visible feedback should be Turkish. `Auto` follows the language the
    /// user last spoke to Nestor, or the device language before the first conversation.
    var prefersTurkish: Bool {
        switch self {
        case .turkish: return true
        case .english: return false
        case .auto:
            if let spoken = UserDefaults.standard.string(forKey: StorageKeys.lastSpokenLanguage) {
                return spoken == "tr"
            }
            return Locale.preferredLanguages.first?.hasPrefix("tr") ?? false
        }
    }

    static var current: AssistantLanguage {
        AssistantLanguage(rawValue: UserDefaults.standard.string(forKey: StorageKeys.assistantLanguage) ?? "") ?? .auto
    }
}

/// Trade-off between missed "Hey Bro"s and false triggers.
enum WakeSensitivity: String, CaseIterable, Identifiable {
    case low = "Low"
    case medium = "Medium"
    case high = "High"

    var id: String { rawValue }

    /// Lower threshold = easier to trigger.
    var threshold: Float {
        switch self {
        case .low: return 0.30
        case .medium: return 0.20
        case .high: return 0.12
        }
    }

    /// Boost given to the wake phrase during decoding.
    var score: Float {
        switch self {
        case .low: return 1.0
        case .medium: return 1.5
        case .high: return 2.0
        }
    }

    static var current: WakeSensitivity {
        WakeSensitivity(rawValue: UserDefaults.standard.string(forKey: StorageKeys.wakeSensitivity) ?? "") ?? .medium
    }
}

enum StorageKeys {
    static let assistantLanguage = "assistantLanguage"
    static let wakeWordEnabled = "wakeWordEnabled"
    static let liveActivityEnabled = "liveActivityEnabled"
    static let wakeSensitivity = "wakeSensitivity"
    static let spokenWakeReply = "spokenWakeReply"
    static let shareLocation = "shareLocation"
    static let lastSpokenLanguage = "lastSpokenLanguage"
}
