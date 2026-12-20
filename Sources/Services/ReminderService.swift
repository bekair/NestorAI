import AVFoundation
import EventKit
import Foundation
import NaturalLanguage
import UserNotifications

/// Apple Reminders through EventKit, plus a notification that speaks the reminder aloud.
///
/// The reminder itself lives in the Reminders app (no alarm of its own, so the user is not
/// alerted twice); Nestor schedules the alert with a spoken sound file it generates.
@MainActor
final class ReminderService {
    static let shared = ReminderService()

    struct Item: Identifiable {
        let id: String
        let title: String
        let due: Date?
        let hasTime: Bool
    }

    enum Failure: Error { case notConnected, noList, notFound, ambiguous([String]) }

    private let store = EKEventStore()
    private let speech = SpokenAlertWriter()

    private var connected: Bool { EKEventStore.authorizationStatus(for: .reminder) == .fullAccess }

    // MARK: - Reading

    /// Open reminders, soonest first (those without a date last).
    func upcoming(limit: Int = 30) async throws -> [Item] {
        guard connected else { throw Failure.notConnected }
        let predicate = store.predicateForIncompleteReminders(
            withDueDateStarting: nil, ending: nil, calendars: nil
        )
        let reminders = await Self.fetch(predicate, in: store)
        let items = reminders.map(Self.item)
        let sorted = items.sorted {
            ($0.due ?? .distantFuture, $0.title) < ($1.due ?? .distantFuture, $1.title)
        }
        return Array(sorted.prefix(limit))
    }

    // MARK: - Writing

    /// `due` nil creates a reminder without a date (and without an alert).
    func create(title: String, due: Date?, hasTime: Bool, notes: String?) async throws -> Item {
        guard connected else { throw Failure.notConnected }
        guard let list = store.defaultCalendarForNewReminders() else { throw Failure.noList }
        let reminder = EKReminder(eventStore: store)
        reminder.title = title
        reminder.notes = notes
        reminder.calendar = list
        if let due {
            let parts: Set<Calendar.Component> = hasTime
                ? [.year, .month, .day, .hour, .minute]
                : [.year, .month, .day]
            reminder.dueDateComponents = Calendar.current.dateComponents(parts, from: due)
        }
        try store.save(reminder, commit: true)
        if let due { await scheduleAlert(id: reminder.calendarItemIdentifier, title: title, at: due) }
        return Self.item(reminder)
    }

    func complete(matching title: String) async throws -> Item {
        let reminder = try await find(title)
        reminder.isCompleted = true
        try store.save(reminder, commit: true)
        cancelAlert(id: reminder.calendarItemIdentifier)
        return Self.item(reminder)
    }

    func complete(id: String) throws {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else { throw Failure.notFound }
        reminder.isCompleted = true
        try store.save(reminder, commit: true)
        cancelAlert(id: id)
    }

    func delete(matching title: String) async throws -> Item {
        let reminder = try await find(title)
        let item = Self.item(reminder)
        try store.remove(reminder, commit: true)
        cancelAlert(id: item.id)
        return item
    }

    // MARK: - Private

    private func find(_ title: String) async throws -> EKReminder {
        let wanted = Self.normalize(title)
        let open = try await upcoming(limit: 500)
        let exact = open.filter { Self.normalize($0.title) == wanted }
        let matches = exact.isEmpty
            ? open.filter { Self.normalize($0.title).contains(wanted) || wanted.contains(Self.normalize($0.title)) }
            : exact
        guard let first = matches.first else { throw Failure.notFound }
        if matches.count > 1 { throw Failure.ambiguous(matches.prefix(5).map(\.title)) }
        guard let reminder = store.calendarItem(withIdentifier: first.id) as? EKReminder else {
            throw Failure.notFound
        }
        return reminder
    }

    private func scheduleAlert(id: String, title: String, at date: Date) async {
        guard date > .now else { return }
        let center = UNUserNotificationCenter.current()
        guard (try? await center.requestAuthorization(options: [.alert, .sound])) == true else { return }

        let turkish = Self.isTurkish(title)
        let content = UNMutableNotificationContent()
        // Must never contain "Nestor note": that title triggers the Apple Notes automation.
        content.title = turkish ? "Hat\u{0131}rlatma" : "Reminder"
        content.body = title
        let spoken = (turkish ? "Hat\u{0131}rlatma: " : "Reminder: ") + title
        if let name = await speech.write(spoken, language: turkish ? "tr-TR" : "en-US", id: id) {
            content.sound = UNNotificationSound(named: UNNotificationSoundName(name))
        } else {
            content.sound = .default
        }
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        try? await center.add(UNNotificationRequest(
            identifier: Self.alertID(id), content: content, trigger: trigger
        ))
    }

    private func cancelAlert(id: String) {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.alertID(id)])
        speech.remove(id: id)
    }

    /// Outside the main actor: EventKit calls back on its own queue.
    private nonisolated static func fetch(_ predicate: NSPredicate, in store: EKEventStore) async -> [EKReminder] {
        await withCheckedContinuation { continuation in
            store.fetchReminders(matching: predicate) { continuation.resume(returning: $0 ?? []) }
        }
    }

    private static func alertID(_ id: String) -> String { "reminder-\(id)" }

    private static func item(_ reminder: EKReminder) -> Item {
        let parts = reminder.dueDateComponents
        return Item(
            id: reminder.calendarItemIdentifier,
            title: reminder.title ?? "",
            due: parts.flatMap { Calendar.current.date(from: $0) },
            hasTime: parts?.hour != nil
        )
    }

    private static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    private static func isTurkish(_ text: String) -> Bool {
        let recognizer = NLLanguageRecognizer()
        recognizer.languageConstraints = [.turkish, .english]
        recognizer.processString(text)
        if let language = recognizer.dominantLanguage { return language == .turkish }
        return AssistantLanguage.current.prefersTurkish
    }
}

/// Renders a sentence to a `.caf` file in Library/Sounds, where notification sounds must be.
@MainActor
private final class SpokenAlertWriter {
    private var synthesizers: [String: AVSpeechSynthesizer] = [:]

    private static var folder: URL? {
        guard let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else {
            return nil
        }
        let folder = library.appendingPathComponent("Sounds", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    private static func fileName(_ id: String) -> String {
        "reminder-\(id.filter { $0.isLetter || $0.isNumber }).caf"
    }

    func remove(id: String) {
        guard let folder = Self.folder else { return }
        try? FileManager.default.removeItem(at: folder.appendingPathComponent(Self.fileName(id)))
    }

    /// Returns the sound file's name, or nil when speech could not be generated.
    func write(_ text: String, language: String, id: String) async -> String? {
        guard let folder = Self.folder else { return nil }
        let name = Self.fileName(id)
        let url = folder.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = AVSpeechSynthesisVoice(language: language)
        let synthesizer = AVSpeechSynthesizer()
        synthesizers[id] = synthesizer
        defer { synthesizers[id] = nil }

        let state = WriterState(url: url)
        let finished: Bool = await withCheckedContinuation { continuation in
            state.continuation = continuation
            synthesizer.write(utterance, toBufferCallback: state.callback)
            // Never leave the caller waiting if the synthesizer stays silent.
            DispatchQueue.main.asyncAfter(deadline: .now() + 8) { state.finish(false) }
        }
        guard finished, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return name
    }
}

/// Collects the synthesizer's buffers into one file; called on the synthesizer's queue.
private final class WriterState: @unchecked Sendable {
    var continuation: CheckedContinuation<Bool, Never>?
    private let url: URL
    private let lock = NSLock()
    private var file: AVAudioFile?
    private var wroteAudio = false
    private var done = false

    init(url: URL) { self.url = url }

    /// Built here, outside the main actor: the synthesizer calls it on its own queue.
    var callback: (AVAudioBuffer) -> Void {
        { [self] buffer in handle(buffer) }
    }

    func handle(_ buffer: AVAudioBuffer) {
        guard let pcm = buffer as? AVAudioPCMBuffer else { return }
        if pcm.frameLength == 0 {
            // An empty buffer marks the end of the utterance.
            finish(wroteAudio)
            return
        }
        lock.lock()
        defer { lock.unlock() }
        guard !done else { return }
        do {
            if file == nil {
                file = try AVAudioFile(
                    forWriting: url,
                    settings: pcm.format.settings,
                    commonFormat: pcm.format.commonFormat,
                    interleaved: pcm.format.isInterleaved
                )
            }
            try file?.write(from: pcm)
            wroteAudio = true
        } catch {
            file = nil
        }
    }

    func finish(_ success: Bool) {
        lock.lock()
        guard !done else {
            lock.unlock()
            return
        }
        done = true
        file = nil // closes the file
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: success)
    }
}
