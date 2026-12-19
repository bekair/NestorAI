import AppIntents
import Foundation
import Observation
import UIKit
import UserNotifications

/// Test of the automatic route into Apple Notes (which has no API for other apps).
///
/// Nestor posts a notification; an iOS 27 Shortcuts automation reacts to it, asks Nestor
/// for the note ("Get New Nestor Notes"), creates it in Apple Notes, and reports back
/// ("Confirm Nestor Notes Saved"). The note text itself is never in the notification.
@Observable
@MainActor
final class AppleNotesBridge: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AppleNotesBridge()

    struct TestNote: Codable {
        var text: String
        /// Title of the Apple Note to add to. For a new note: a value no note is named.
        var target: String?
        var dueAt: Date
        var fetchedAt: Date?
        var fetchedWhileLocked: Bool?
        var confirmedAt: Date?
        var confirmedWhileLocked: Bool?
    }

    /// The automation filters on this title.
    nonisolated static let notificationTitle = "Nestor note"
    static let testDelay: TimeInterval = 8
    static let testNoteTitle = "Nestor test note"

    private(set) var test: TestNote?
    private(set) var errorMessage: String?

    private static let storageKey = "appleNotesTest"

    private override init() {
        if let data = UserDefaults.standard.data(forKey: Self.storageKey) {
            test = try? JSONDecoder().decode(TestNote.self, from: data)
        }
        super.init()
    }

    /// Call at launch, so notifications are also delivered while Nestor is open.
    func activate() {
        UNUserNotificationCenter.current().delegate = self
    }

    /// `append` adds a line to the existing test note instead of creating a new one.
    func sendTestNote(after delay: TimeInterval = AppleNotesBridge.testDelay, append: Bool = false) async {
        errorMessage = nil
        let center = UNUserNotificationCenter.current()
        do {
            guard try await center.requestAuthorization(options: [.alert, .sound]) else {
                errorMessage = "Notifications are off. Turn them on in iPhone Settings \u{203A} Nestor AI."
                return
            }
            let time = Date.now.formatted(date: .abbreviated, time: .standard)
            test = TestNote(
                text: append ? "Added \(time)" : "\(Self.testNoteTitle)\nCreated \(time)",
                target: append ? Self.testNoteTitle : "nestor-new-\(UUID().uuidString)",
                dueAt: .now.addingTimeInterval(delay)
            )
            store()

            let content = UNMutableNotificationContent()
            content.title = Self.notificationTitle
            content.body = "Saving a note to Apple Notes"
            // Scheduled with iOS, so it arrives even if Nestor is suspended meanwhile.
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, delay), repeats: false)
            try await center.add(UNNotificationRequest(
                identifier: "apple-notes-test", content: content, trigger: trigger
            ))
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - Called by the Shortcuts actions

    func takePendingText() -> String? {
        guard var note = test, note.confirmedAt == nil else { return nil }
        note.fetchedAt = .now
        note.fetchedWhileLocked = Self.isLocked
        test = note
        store()
        return note.text
    }

    /// The shortcut looks for a note with this title: found means add to it, else create.
    func pendingTarget() -> String? {
        guard let note = test, note.confirmedAt == nil else { return nil }
        return note.target ?? "nestor-new-\(UUID().uuidString)"
    }

    /// Returns false when there was nothing waiting for confirmation.
    func confirmSaved() -> Bool {
        guard var note = test, note.fetchedAt != nil, note.confirmedAt == nil else { return false }
        note.confirmedAt = .now
        note.confirmedWhileLocked = Self.isLocked
        test = note
        store()
        // The whole chain worked end to end: Apple Notes counts as connected.
        ConnectedApps.shared.markAppleNotesConnected(true)
        return true
    }

    // MARK: - Private

    /// With a passcode, protected data becomes unavailable shortly after locking.
    private static var isLocked: Bool { !UIApplication.shared.isProtectedDataAvailable }

    private func store() {
        UserDefaults.standard.set(try? JSONEncoder().encode(test), forKey: Self.storageKey)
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
