import Foundation
import Observation

/// Values that can change without an app release, read from `Config/remote.json` in the
/// GitHub repo. Sharing an updated shortcut creates a new iCloud link, so that link lives
/// there; the copy in `AppConfig` is the fallback when the file can't be loaded.
@Observable
@MainActor
final class RemoteConfig {
    static let shared = RemoteConfig()

    private(set) var notesShortcutURL: URL

    private static let cacheKey = "remoteNotesShortcutURL"

    private init() {
        let cached = UserDefaults.standard.string(forKey: Self.cacheKey).flatMap(Self.validShortcutURL)
        notesShortcutURL = cached ?? AppConfig.notesShortcutFallbackURL
    }

    /// Never throws; keeps the cached or built-in value on any failure.
    func refresh() async {
        var request = URLRequest(url: AppConfig.remoteConfigURL)
        request.timeoutInterval = 8
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let text = json["notesShortcutURL"] as? String,
              let url = Self.validShortcutURL(text) else { return }
        notesShortcutURL = url
        UserDefaults.standard.set(text, forKey: Self.cacheKey)
    }

    /// Only Apple's own shortcut links are accepted, whatever the file says.
    private static func validShortcutURL(_ text: String) -> URL? {
        guard let url = URL(string: text),
              url.scheme == "https",
              url.host == "www.icloud.com",
              url.path.hasPrefix("/shortcuts/") else { return nil }
        return url
    }
}
