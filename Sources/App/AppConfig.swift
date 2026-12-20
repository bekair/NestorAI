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

    /// Name of the shared shortcut, used to open it directly in the Shortcuts app.
    static let notesShortcutName = "Nestor To Apple Notes"

    /// Live values (see `RemoteConfig`), editable in the repo without an app release.
    static let remoteConfigURL = URL(string: "https://raw.githubusercontent.com/bekair/NestorAI/main/Config/remote.json")!

    /// iCloud link to the shared "Nestor to Apple Notes" shortcut (trigger + 3 actions),
    /// used when the remote file can't be loaded. Keep in step with Config/remote.json.
    static let notesShortcutFallbackURL = URL(string: "https://www.icloud.com/shortcuts/68401a5f933142ddb2612be5846ad188")!
}
