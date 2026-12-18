import Contacts
import EventKit
import Foundation
import Observation

/// Apps Nestor can work with. Each one is connected explicitly in Settings › Connected apps.
enum ConnectedApp: String, CaseIterable, Identifiable {
    case appleNotes, reminders, calendar, contacts, gmail

    var id: String { rawValue }

    var title: String {
        switch self {
        case .appleNotes: return "Apple Notes"
        case .reminders: return "Reminders"
        case .calendar: return "Calendar"
        case .contacts: return "Contacts"
        case .gmail: return "Gmail"
        }
    }

    var systemImage: String {
        switch self {
        case .appleNotes: return "note.text"
        case .reminders: return "checklist"
        case .calendar: return "calendar"
        case .contacts: return "person.crop.circle"
        case .gmail: return "envelope"
        }
    }

    var purpose: String {
        switch self {
        case .appleNotes: return "Copies the notes you dictate into Apple Notes"
        case .reminders: return "Creates and reads your reminders by voice"
        case .calendar: return "Reads and adds calendar events"
        case .contacts: return "Finds people by name"
        case .gmail: return "Reads and drafts email"
        }
    }
}

enum ConnectionStatus: Equatable {
    case connected
    case notConnected
    /// The iOS permission was refused; it can only be changed in iPhone Settings.
    case denied
    case comingSoon
}

@Observable
@MainActor
final class ConnectedApps {
    static let shared = ConnectedApps()

    private(set) var statuses: [ConnectedApp: ConnectionStatus] = [:]

    @ObservationIgnored private let eventStore = EKEventStore()
    private static let notesKey = "appleNotesConnected"

    private init() {
        refresh()
    }

    func status(_ app: ConnectedApp) -> ConnectionStatus {
        statuses[app] ?? .notConnected
    }

    /// Re-reads the iOS permissions (they can change in iPhone Settings while we're away).
    func refresh() {
        statuses = [
            .appleNotes: UserDefaults.standard.bool(forKey: Self.notesKey) ? .connected : .notConnected,
            .reminders: Self.eventStatus(.reminder),
            .calendar: Self.eventStatus(.event),
            .contacts: Self.contactsStatus(),
            .gmail: .comingSoon,
        ]
    }

    /// Shows the iOS permission prompt. Apple Notes has no permission: it is connected
    /// through the shortcut flow (`AppleNotesConnectSheet`) and verified by `AppleNotesBridge`.
    func connect(_ app: ConnectedApp) async {
        switch app {
        case .reminders: _ = try? await eventStore.requestFullAccessToReminders()
        case .calendar: _ = try? await eventStore.requestFullAccessToEvents()
        case .contacts: _ = try? await CNContactStore().requestAccess(for: .contacts)
        case .appleNotes, .gmail: break
        }
        refresh()
    }

    /// Called once the shortcut has really saved a note, so "Connected" is never a guess.
    func markAppleNotesConnected(_ connected: Bool) {
        UserDefaults.standard.set(connected, forKey: Self.notesKey)
        refresh()
    }

    /// One line per app for Gemini's instructions.
    var summaryForAssistant: String {
        ConnectedApp.allCases.map { app in
            let state: String
            switch status(app) {
            case .connected: state = "connected"
            case .notConnected: state = "not connected"
            case .denied: state = "not connected (permission refused in iPhone Settings)"
            case .comingSoon: state = "not available yet"
            }
            return "\(app.title): \(state)"
        }.joined(separator: "; ")
    }

    private static func eventStatus(_ type: EKEntityType) -> ConnectionStatus {
        switch EKEventStore.authorizationStatus(for: type) {
        case .fullAccess: return .connected
        case .denied, .restricted: return .denied
        default: return .notConnected
        }
    }

    private static func contactsStatus() -> ConnectionStatus {
        switch CNContactStore.authorizationStatus(for: .contacts) {
        case .authorized, .limited: return .connected
        case .denied, .restricted: return .denied
        default: return .notConnected
        }
    }
}
