import Foundation

/// Developer-controlled configuration. Not exposed in Settings: when Google changes
/// models or voices, update these values and ship a new release.
enum AppConfig {
    /// Gemini Live model used for conversations and for the wake-reply clips.
    static let liveModel = "gemini-4-live"

    /// Prebuilt Gemini voice. Changing it regenerates the wake-reply clips automatically.
    static let voiceName = "Puck"

    static let liveEndpoint =
        "wss://generativelanguage.googleapis.com/ws/google.ai.generativelanguage.v1beta.GenerativeService.BidiGenerateContent"

    /// Conversation ends after this long without speech from either side.
    static let conversationIdleTimeout: TimeInterval = 15

    /// Short replies played right after "Hey Bro", generated once in Gemini's voice.
    static let wakeReplies: [String: [String]] = [
        "tr": ["Efendim?", "Buyur.", "Dinliyorum."],
        "en": ["Yes?", "Go ahead.", "I'm listening."],
    ]

    /// Bump to force regeneration of the cached wake-reply clips.
    static let wakeReplyVersion = 2
}
