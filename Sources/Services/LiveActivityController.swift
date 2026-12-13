import ActivityKit
import Foundation

/// Starts, updates and ends the "Hey Bro" Live Activity (Dynamic Island + Lock Screen).
///
/// iOS limits: an activity can only be *started* while the app is in the foreground, and
/// the system ends it after ~8 hours. Updates work from the background because the audio
/// background mode keeps the app running while it listens.
@MainActor
final class LiveActivityController {
    typealias State = NestorActivityAttributes.ContentState

    private var activity: Activity<NestorActivityAttributes>?
    private var startedAt: Date?
    private(set) var lastError: String?

    /// Restart a bit before the system's 8-hour cut-off.
    private let maxAge: TimeInterval = 7.5 * 3600

    var isEnabled: Bool {
        UserDefaults.standard.object(forKey: StorageKeys.liveActivityEnabled) as? Bool ?? true
    }

    /// Ends activities left over from a previous run (e.g. after the app was force-quit).
    func endLeftovers() {
        let leftovers = Activity<NestorActivityAttributes>.activities.filter { $0.id != activity?.id }
        guard !leftovers.isEmpty else { return }
        Task {
            for leftover in leftovers {
                await leftover.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    /// Shows `state`, starting a new activity if needed. `alert` lights up the Lock Screen
    /// and expands the Dynamic Island.
    func show(_ state: State, alert: Bool = false) {
        guard isEnabled else {
            end()
            return
        }
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            lastError = "iOS reports Live Activities are not allowed for this app"
            end()
            return
        }

        if let activity, activity.activityState == .active,
           let startedAt, Date.now.timeIntervalSince(startedAt) < maxAge {
            let content = ActivityContent(state: state, staleDate: nil, relevanceScore: 100)
            let alertConfiguration = alert ? AlertConfiguration(
                title: "Hey Bro",
                body: LocalizedStringResource(String.LocalizationValue(state.statusText)),
                sound: .default
            ) : nil
            Task { await activity.update(content, alertConfiguration: alertConfiguration) }
            return
        }

        // No running activity (first start, ended by the system, or too old): start a new one.
        let previous = activity
        activity = nil
        if let previous {
            Task { await previous.end(nil, dismissalPolicy: .immediate) }
        }
        do {
            activity = try Activity.request(
                attributes: NestorActivityAttributes(startedAt: .now),
                content: ActivityContent(state: state, staleDate: nil, relevanceScore: 100),
                pushType: nil
            )
            startedAt = .now
            lastError = nil
        } catch {
            // Expected when called from the background; retried when the app is opened.
            lastError = "\(error)"
        }
    }

    /// One-line status for the Settings diagnostics.
    var statusSummary: String {
        let allowed = ActivityAuthorizationInfo().areActivitiesEnabled
        let running = Activity<NestorActivityAttributes>.activities
        let mine = activity.map { "\($0.activityState)" } ?? "none"
        var parts = [
            "allowed: \(allowed ? "yes" : "no")",
            "setting: \(isEnabled ? "on" : "off")",
            "activity: \(mine)",
            "system count: \(running.count)",
        ]
        if let lastError { parts.append("error: \(lastError)") }
        return parts.joined(separator: "\n")
    }

    /// Starts a test activity with an alert, regardless of the listening state.
    func test(_ state: State) {
        lastError = nil
        let previous = activity
        activity = nil
        if let previous {
            Task { await previous.end(nil, dismissalPolicy: .immediate) }
        }
        do {
            activity = try Activity.request(
                attributes: NestorActivityAttributes(startedAt: .now),
                content: ActivityContent(state: state, staleDate: nil, relevanceScore: 100),
                pushType: nil
            )
            startedAt = .now
        } catch {
            lastError = "\(error)"
        }
    }

    func end() {
        let current = activity
        activity = nil
        startedAt = nil
        guard let current else { return }
        Task { await current.end(nil, dismissalPolicy: .immediate) }
    }
}
