import ActivityKit
import Foundation

/// Live Activity model shared by the app (which starts and updates it) and the
/// widget extension (which renders it in the Dynamic Island and on the Lock Screen).
struct NestorActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        enum Phase: String, Codable, Hashable {
            case listening   // waiting for "Hey Bro"
            case heard       // wake word detected, waiting for the command
            case thinking
            case speaking
        }

        var phase: Phase
        var detections: Int
        var lastDetection: Date?
        var turkish: Bool
        /// Window in which the command is expected after "Hey Bro"; drives the countdown bar.
        var commandStartedAt: Date?
        var commandEndsAt: Date?
    }

    var startedAt: Date
}

extension NestorActivityAttributes.ContentState {
    var statusText: String {
        switch (phase, turkish) {
        case (.listening, false): return "Listening for \u{201C}Hey Bro\u{201D}"
        case (.listening, true): return "\u{201C}Hey Bro\u{201D} bekleniyor"
        case (.heard, false): return "I\u{2019}m listening\u{2026}"
        case (.heard, true): return "Seni dinliyorum\u{2026}"
        case (.thinking, false): return "Thinking\u{2026}"
        case (.thinking, true): return "D\u{fc}\u{15f}\u{fc}n\u{fc}yorum\u{2026}"
        case (.speaking, false): return "Speaking\u{2026}"
        case (.speaking, true): return "Konu\u{15f}uyorum\u{2026}"
        }
    }

    /// Fits the narrow compact-trailing slot of the Dynamic Island.
    var shortText: String {
        switch (phase, turkish) {
        case (.listening, false): return "Ready"
        case (.listening, true): return "Haz\u{131}r"
        case (.heard, false): return "Go ahead"
        case (.heard, true): return "S\u{f6}yle"
        case (.thinking, _): return "\u{2026}"
        case (.speaking, false): return "Talking"
        case (.speaking, true): return "Konu\u{15f}uyor"
        }
    }

    var symbolName: String {
        switch phase {
        case .listening: return "ear"
        case .heard: return "waveform"
        case .thinking: return "sparkles"
        case .speaking: return "speaker.wave.2.fill"
        }
    }

    var detectionsText: String {
        turkish ? "\(detections) kez duydum" : "Heard \(detections)\u{d7}"
    }

    var stopText: String { turkish ? "Durdur" : "Stop" }

    var languageCode: String { turkish ? "TR" : "EN" }

    /// Fixed range for `ProgressView(timerInterval:)`; nil unless waiting for a command.
    var commandWindow: ClosedRange<Date>? {
        guard phase == .heard, let start = commandStartedAt, let end = commandEndsAt, start < end else { return nil }
        return start...end
    }
}
