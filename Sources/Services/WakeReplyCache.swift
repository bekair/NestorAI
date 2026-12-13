import Foundation
import Observation

/// Short replies ("Efendim?", "Yes?", ...) generated once in Gemini's voice and stored on
/// the device, so they play instantly after "Hey Bro" with no network round trip.
@Observable
@MainActor
final class WakeReplyCache {
    static let shared = WakeReplyCache()

    private(set) var isGenerating = false
    private(set) var readyCount = 0
    private(set) var lastError: String?

    var totalCount: Int { AppConfig.wakeReplies.values.reduce(0) { $0 + $1.count } }

    /// Folder name changes with the voice / version, so old clips are never reused.
    private var folder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent(
            "WakeReplies/v\(AppConfig.wakeReplyVersion)-\(AppConfig.voiceName)",
            isDirectory: true
        )
    }

    private init() {
        readyCount = countReady()
    }

    /// A random clip (24 kHz PCM16) for the language, or nil if none has been generated yet.
    func randomClip(turkish: Bool) -> Data? {
        let lang = turkish ? "tr" : "en"
        let count = AppConfig.wakeReplies[lang]?.count ?? 0
        let candidates = (0..<count).map { fileURL(lang: lang, index: $0) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
        guard let url = candidates.randomElement() else { return nil }
        return try? Data(contentsOf: url)
    }

    /// Generates every missing clip. Safe to call often; does nothing when all exist.
    func generateIfNeeded(force: Bool = false) async {
        guard !isGenerating, let apiKey = KeychainHelper.read(.geminiAPIKey) else { return }
        if force { try? FileManager.default.removeItem(at: folder) }
        guard countReady() < totalCount else { return }

        isGenerating = true
        lastError = nil
        defer {
            isGenerating = false
            readyCount = countReady()
        }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        removeStaleFolders()

        for (lang, phrases) in AppConfig.wakeReplies.sorted(by: { $0.key < $1.key }) {
            for (index, phrase) in phrases.enumerated() {
                let url = fileURL(lang: lang, index: index)
                guard !FileManager.default.fileExists(atPath: url.path) else { continue }
                do {
                    let audio = try await GeminiLiveClient.speakOnce(
                        apiKey: apiKey, text: phrase, turkish: lang == "tr"
                    )
                    try Self.trimSilence(audio).write(to: url, options: .atomic)
                    readyCount = countReady()
                } catch {
                    lastError = error.localizedDescription
                    return // likely a bad key or no network: stop, retry later
                }
            }
        }
    }

    // MARK: - Private

    private func fileURL(lang: String, index: Int) -> URL {
        folder.appendingPathComponent("\(lang)-\(index).pcm")
    }

    private func countReady() -> Int {
        AppConfig.wakeReplies.reduce(0) { total, entry in
            total + (0..<entry.value.count).filter {
                FileManager.default.fileExists(atPath: fileURL(lang: entry.key, index: $0).path)
            }.count
        }
    }

    private func removeStaleFolders() {
        let parent = folder.deletingLastPathComponent()
        let items = (try? FileManager.default.contentsOfDirectory(at: parent, includingPropertiesForKeys: nil)) ?? []
        for item in items where item.lastPathComponent != folder.lastPathComponent {
            try? FileManager.default.removeItem(at: item)
        }
    }

    /// Cuts leading/trailing near-silence (keeping a little padding) so the reply starts at once.
    nonisolated static func trimSilence(_ pcm: Data, threshold: Int16 = 500, padding: Int = 1_200) -> Data {
        let samples = pcm.count / 2
        guard samples > 0 else { return pcm }
        let values: [Int16] = pcm.withUnsafeBytes { raw in
            (0..<samples).map { Int16(littleEndian: raw.loadUnaligned(fromByteOffset: $0 * 2, as: Int16.self)) }
        }
        guard let first = values.firstIndex(where: { abs(Int($0)) > Int(threshold) }),
              let last = values.lastIndex(where: { abs(Int($0)) > Int(threshold) }) else { return pcm }
        let start = max(0, first - padding)
        let end = min(samples, last + padding * 2)
        return pcm.subdata(in: (start * 2)..<(end * 2))
    }
}
