import SwiftUI

/// Settings › Connected apps: one row per app with its status and a Connect button.
struct ConnectedAppsSection: View {
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var showNotesSheet = false
    private var apps: ConnectedApps { ConnectedApps.shared }

    var body: some View {
        VStack(spacing: 0) {
            ForEach(ConnectedApp.allCases) { app in
                row(app)
                if app != ConnectedApp.allCases.last {
                    Divider().overlay(Color.white.opacity(0.08)).padding(.leading, 52)
                }
            }
        }
        .glassCard()
        .sheet(isPresented: $showNotesSheet) { AppleNotesConnectSheet() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active { apps.refresh() }
        }
    }

    private func row(_ app: ConnectedApp) -> some View {
        let status = apps.status(app)
        return HStack(spacing: 12) {
            Image(systemName: app.systemImage)
                .font(.title3)
                .foregroundStyle(status == .connected ? Theme.accentGreen : Color.cyan)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(app.title).foregroundStyle(Theme.primaryText)
                Text(subtitle(app, status))
                    .font(.caption)
                    .foregroundStyle(status == .denied ? Color.orange : Theme.secondaryText)
            }
            Spacer(minLength: 8)
            trailing(app, status)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func subtitle(_ app: ConnectedApp, _ status: ConnectionStatus) -> String {
        switch status {
        case .connected: return "Connected"
        case .denied: return "Access is off in iPhone Settings"
        case .comingSoon: return "Coming soon"
        case .notConnected: return app.purpose
        }
    }

    @ViewBuilder
    private func trailing(_ app: ConnectedApp, _ status: ConnectionStatus) -> some View {
        switch status {
        case .connected:
            if app == .appleNotes {
                Button("Manage") { showNotesSheet = true }
                    .buttonStyle(GlassPillButtonStyle())
            } else {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.accentGreen)
            }
        case .notConnected:
            Button("Connect") {
                if app == .appleNotes {
                    showNotesSheet = true
                } else {
                    Task { await apps.connect(app) }
                }
            }
            .buttonStyle(GlassPillButtonStyle(prominent: true))
        case .denied:
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
            }
            .buttonStyle(GlassPillButtonStyle())
        case .comingSoon:
            EmptyView()
        }
    }
}

/// Apple Notes has no permission to ask for, so connecting means adding Nestor's shortcut
/// automation and proving it works with a test note.
struct AppleNotesConnectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    private var bridge: AppleNotesBridge { AppleNotesBridge.shared }
    private var connected: Bool { ConnectedApps.shared.status(.appleNotes) == .connected }

    var body: some View {
        ScreenScaffold {
            HStack {
                Text("Connect Apple Notes")
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Theme.primaryText)
                Spacer()
                Button("Done") { dismiss() }
                    .buttonStyle(GlassPillButtonStyle())
            }
            Text("Nestor always keeps your notes itself. Connecting also copies each new note into Apple Notes, using a Shortcuts automation on this iPhone (iOS 27 or later).")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)

            if connected {
                Label("Connected", systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.accentGreen)
            }

            step(1, "Add the automation") {
                if let link = AppConfig.notesShortcutURL {
                    Button("Add the Nestor shortcut") { openURL(link) }
                        .buttonStyle(GlassPillButtonStyle(prominent: true))
                    Text("Tap Add Shortcut, then switch the automation on if Shortcuts asks.")
                } else {
                    Text("""
                    In the Shortcuts app: Automation \u{203A} + \u{203A} Notification \u{203A} app Nestor AI, \
                    title \u{201C}\(AppleNotesBridge.notificationTitle)\u{201D}, Run Immediately. Then add these \
                    actions in order: Get New Nestor Notes \u{2192} Create Note (with that result) \
                    \u{2192} Confirm Nestor Notes Saved.
                    """)
                    Button("Open Shortcuts") {
                        if let url = URL(string: "shortcuts://") { openURL(url) }
                    }
                    .buttonStyle(GlassPillButtonStyle())
                }
            }

            step(2, "Check that it works") {
                Button("Send a test note") { Task { await bridge.sendTestNote() } }
                    .buttonStyle(GlassPillButtonStyle(prominent: true))
                Text("A test note should appear in Apple Notes within a few seconds. Lock the iPhone right after tapping to also test it while locked.")
                if let error = bridge.errorMessage {
                    Text(error).foregroundStyle(Color.orange)
                }
                if let test = bridge.test {
                    statusRow("Notification due", time(test.dueAt))
                    statusRow("Shortcut started", stepText(test.fetchedAt, test.fetchedWhileLocked))
                    statusRow("Note saved", stepText(test.confirmedAt, test.confirmedWhileLocked))
                }
            }

            if connected {
                Button("Disconnect", role: .destructive) {
                    ConnectedApps.shared.markAppleNotesConnected(false)
                }
                .buttonStyle(GlassPillButtonStyle())
                Text("To stop the copying completely, also delete the automation in the Shortcuts app.")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }

    private func step<Content: View>(_ number: Int, _ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(number). \(title)")
                .font(.headline)
                .foregroundStyle(Theme.primaryText)
            content()
        }
        .font(.footnote)
        .foregroundStyle(Theme.secondaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassCard()
    }

    private func statusRow(_ label: String, _ value: String) -> some View {
        HStack {
            Text(label)
            Spacer()
            Text(value).foregroundStyle(Theme.primaryText).monospacedDigit()
        }
    }

    private func time(_ date: Date) -> String { date.formatted(date: .omitted, time: .standard) }

    private func stepText(_ date: Date?, _ locked: Bool?) -> String {
        guard let date else { return "Not yet" }
        return time(date) + (locked == true ? " (locked)" : " (unlocked)")
    }
}
