import AppIntents
import Foundation
import Observation
import UIKit
import UserNotifications

/// The automatic route into Apple Notes (which has no API for other apps).
///
/// Nestor posts a notification; an iOS 27 Shortcuts automation reacts to it, asks Nestor
/// for the waiting text ("Get New Nestor Notes") and where it goes ("Get Nestor Note To
/// Replace", "Get Nestor Note Target"), saves it in Apple Notes, and reports back
/// ("Confirm Nestor Notes Saved"). The note text itself is never in the notification.
/// Changes wait in a queue and go through one at a time.
@Observable
@MainActor
final class AppleNotesBridge: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AppleNotesBridge()

    /// Progress of the latest test note, for the connect sheet.
    struct TestNote: Codable {
        var text: String
        var dueAt: Date
        var fetchedAt: Date?
        var fetchedWhileLocked: Bool?
        var confirmedAt: Date?
        var confirmedWhileLocked: Bool?
    }

    /// One change waiting to be copied to Apple Notes.
    struct Pending: Codable {
        var id = UUID()
        var text: String
        /// Title of the Apple Note to add to, or a value no note is named (create a new one).
        var target: String
        /// Title of the Apple Note to delete first (rewrite), or a value no note is named.
        var replaceTarget: String
        var isTest = false
        var attempts = 0
        var postedAt: Date?
        var fetchedAt: Date?
    }

    enum TestKind { case create, append, rewrite }

    /// The automation filters on this title.
    nonisolated static let notificationTitle = "Nestor note"
    static let testDelay: TimeInterval = 8
    static let testNoteTitle = "Nestor test note"
    private static let rewriteKey = "appleNotesAllowRewrite"
    private static let testKey = "appleNotesTest"
    private static let queueKey = "appleNotesQueue"
    /// How long one change may take before it is sent again.
    private static let inFlightWindow: TimeInterval = 45
    private static let maxAttempts = 3

    /// Off by default: rewriting deletes the Apple Note and builds it again from Nestor's copy.
    var allowRewrite: Bool = UserDefaults.standard.bool(forKey: AppleNotesBridge.rewriteKey) {
        didSet { UserDefaults.standard.set(allowRewrite, forKey: Self.rewriteKey) }
    }

    private(set) var test: TestNote?
    private(set) var errorMessage: String?
    private(set) var queue: [Pending] = []
    /// Changes that were given up on after several tries (the automation is probably off).
    private(set) var droppedCount = 0

    private override init() {
        let defaults = UserDefaults.standard
        if let data = defaults.data(forKey: Self.testKey) {
            test = try? JSONDecoder().decode(TestNote.self, from: data)
        }
        if let data = defaults.data(forKey: Self.queueKey) {
            queue = (try? JSONDecoder().decode([Pending].self, from: data)) ?? []
        }
        super.init()
    }

    /// Call at launch, so notifications are also delivered while Nestor is open.
    func activate() {
        UNUserNotificationCenter.current().delegate = self
        pump()
    }

    // MARK: - Sending

    /// Queues a change for Apple Notes. `target` nil creates a new note; `replaceTarget`
    /// deletes that note first (only while rewriting is allowed).
    func enqueue(text: String, target: String? = nil, replaceTarget: String? = nil) {
        queue.append(Pending(
            text: text,
            target: target ?? Self.noMatch(),
            replaceTarget: (allowRewrite ? replaceTarget : nil) ?? Self.noMatch()
        ))
        store()
        pump()
    }

    /// `.append` adds a line to the existing test note; `.rewrite` deletes it and creates it again.
    func sendTestNote(after delay: TimeInterval = AppleNotesBridge.testDelay, kind: TestKind = .create) async {
        errorMessage = nil
        do {
            guard try await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) else {
                errorMessage = "Notifications are off. Turn them on in iPhone Settings \u{203A} Nestor AI."
                return
            }
        } catch {
            errorMessage = error.localizedDescription
            return
        }
        let time = Date.now.formatted(date: .abbreviated, time: .standard)
        let text: String
        switch kind {
        case .create: text = "\(Self.testNoteTitle)\nCreated \(time)"
        case .append: text = "Added \(time)"
        case .rewrite: text = "\(Self.testNoteTitle)\nRewritten \(time)"
        }
        test = TestNote(text: text, dueAt: .now.addingTimeInterval(delay))
        // A test goes first and replaces any earlier test still waiting.
        queue.removeAll { $0.isTest }
        queue.insert(Pending(
            text: text,
            target: kind == .append ? Self.testNoteTitle : Self.noMatch(),
            replaceTarget: kind == .rewrite && allowRewrite ? Self.testNoteTitle : Self.noMatch(),
            isTest: true
        ), at: 0)
        store()
        pump(delay: delay, force: true)
    }

    /// Posts the notification for the first waiting change, unless one is already on its way.
    func pump(delay: TimeInterval = 1, force: Bool = false) {
        while let head = queue.first {
            if !force, let posted = head.postedAt, Date.now.timeIntervalSince(posted) < Self.inFlightWindow {
                return
            }
            if head.attempts >= Self.maxAttempts {
                queue.removeFirst()
                droppedCount += 1
                continue
            }
            queue[0].attempts += 1
            queue[0].postedAt = .now.addingTimeInterval(delay)
            queue[0].fetchedAt = nil
            store()

            let content = UNMutableNotificationContent()
            content.title = Self.notificationTitle
            content.body = "Saving a note to Apple Notes"
            // Scheduled with iOS, so it arrives even if Nestor is suspended meanwhile.
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)
            let request = UNNotificationRequest(
                identifier: "apple-notes-\(head.id.uuidString)-\(head.attempts)",
                content: content,
                trigger: trigger
            )
            UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
            return
        }
        store()
    }

    // MARK: - Called by the Shortcuts actions

    func takePendingText() -> String? {
        guard !queue.isEmpty else { return nil }
        queue[0].fetchedAt = .now
        if queue[0].isTest {
            test?.fetchedAt = .now
            test?.fetchedWhileLocked = Self.isLocked
        }
        store()
        return queue[0].text
    }

    /// The shortcut looks for a note with this title: found means add to it, else create.
    func pendingTarget() -> String? { queue.first?.target }

    /// The shortcut deletes the note with this title before saving, when it finds one.
    func pendingReplaceTarget() -> String? {
        guard let head = queue.first else { return nil }
        return allowRewrite ? head.replaceTarget : Self.noMatch()
    }

    /// Returns false when there was nothing waiting for confirmation.
    func confirmSaved() -> Bool {
        guard let head = queue.first, head.fetchedAt != nil else { return false }
        queue.removeFirst()
        if head.isTest {
            test?.confirmedAt = .now
            test?.confirmedWhileLocked = Self.isLocked
        }
        store()
        // The whole chain worked end to end: Apple Notes counts as connected.
        ConnectedApps.shared.markAppleNotesConnected(true)
        pump()
        return true
    }

    // MARK: - Private

    /// With a passcode, protected data becomes unavailable shortly after locking.
    private static var isLocked: Bool { !UIApplication.shared.isProtectedDataAvailable }

    /// A title no Apple Note has, so the shortcut's search finds nothing.
    private static func noMatch() -> String { "nestor-none-\(UUID().uuidString)" }

    private func store() {
        let defaults = UserDefaults.standard
        defaults.set(try? JSONEncoder().encode(test), forKey: Self.testKey)
        defaults.set(try? JSONEncoder().encode(queue), forKey: Self.queueKey)
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }
}

struct GetNewNestorNotesIntent: AppIntent {
    static let title: LocalizedStringResource = "Get New Nestor Notes"
    static let description = IntentDescription("Returns the note waiting to be copied to Apple Notes.")
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let text = AppleNotesBridge.shared.takePendingText() else {
            // Stops the shortcut, so it never creates an empty note.
            throw NestorNotesError.nothingPending
        }
        return .result(value: text)
    }
}

struct GetNestorNoteTargetIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Nestor Note Target"
    static let description = IntentDescription("Returns the title of the Apple Note that the waiting text should be added to.")
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let target = AppleNotesBridge.shared.pendingTarget() else {
            throw NestorNotesError.nothingPending
        }
        return .result(value: target)
    }
}

struct GetNestorNoteToReplaceIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Nestor Note To Replace"
    static let description = IntentDescription("Returns the title of the Apple Note that should be deleted before the waiting text is saved.")
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let target = AppleNotesBridge.shared.pendingReplaceTarget() else {
            throw NestorNotesError.nothingPending
        }
        return .result(value: target)
    }
}

struct ConfirmNestorNotesSavedIntent: AppIntent {
    static let title: LocalizedStringResource = "Confirm Nestor Notes Saved"
    static let description = IntentDescription("Tells Nestor that the note is now in Apple Notes.")
    static let openAppWhenRun = false
    static let authenticationPolicy: IntentAuthenticationPolicy = .alwaysAllowed

    @MainActor
    func perform() async throws -> some IntentResult {
        guard AppleNotesBridge.shared.confirmSaved() else { throw NestorNotesError.nothingPending }
        return .result()
    }
}

enum NestorNotesError: Error, CustomLocalizedStringResourceConvertible {
    case nothingPending

    var localizedStringResource: LocalizedStringResource { "Nestor has no new notes to save." }
}
