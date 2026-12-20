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
        case .notConnected: return apps.connectProblems[app] ?? app.purpose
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

/// Apple Notes has no permission to ask for, so connecting means adding Nestor's shortcut,
/// switching its automation on (iOS always imports it off), and proving it works.
struct AppleNotesConnectSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase
    @State private var awaitingReturn = false
    @State private var checking = false
    @State private var checkFailed = false
    @State private var sentKind: AppleNotesBridge.TestKind?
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
            Text("Nestor always keeps your notes itself. Connecting also copies each new note into Apple Notes, using a shortcut on this iPhone (iOS 27 or later).")
                .font(.footnote)
                .foregroundStyle(Theme.secondaryText)

            if connected {
                Label("Connected", systemImage: "checkmark.seal.fill")
                    .font(.headline)
                    .foregroundStyle(Theme.accentGreen)
            }

            step(1, "Add the shortcut") {
                Button("Add the Nestor shortcut") { openURL(RemoteConfig.shared.notesShortcutURL) }
                    .buttonStyle(GlassPillButtonStyle(prominent: true))
                Text("Shortcuts opens. Tap Add Shortcut, then come back here.")
            }

            step(2, "Turn it on") {
                Button("Open the shortcut") { openShortcut() }
                    .buttonStyle(GlassPillButtonStyle(prominent: true))
                Text("In the top box, tap the round \u{203A} button and switch Automation on. Then come back here.")
                AutomationHint()
            }

            step(3, "Check") {
                if checking {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Sending a test note to Apple Notes\u{2026}")
                    }
                } else if checkFailed {
                    Text("Not connected yet. Is Automation switched on?")
                        .foregroundStyle(Color.orange)
                    Button("Open the shortcut") { openShortcut() }
                        .buttonStyle(GlassPillButtonStyle())
                } else if connected {
                    Text("A test note was saved in Apple Notes. New notes are copied automatically, also while the iPhone is locked.")
                } else {
                    Text("Nestor checks by itself when you come back from step 2.")
                }
                Button(connected ? "Send another test note" : "Check now") { Task { await runCheck() } }
                    .buttonStyle(GlassPillButtonStyle())
                    .disabled(checking)
                if connected {
                    Button("Test adding to a note") { Task { await runCheck(.append) } }
                        .buttonStyle(GlassPillButtonStyle())
                        .disabled(checking)
                    if sentKind == .append {
                        Text("Sent. In Apple Notes, the newest \u{201C}Nestor test note\u{201D} should end with a new \u{201C}Added\u{2026}\u{201D} line.")
                    }
                }
                if let error = bridge.errorMessage {
                    Text(error).foregroundStyle(Color.orange)
                }
            }

            if connected {
                rewriteCard
                Button("Disconnect", role: .destructive) {
                    ConnectedApps.shared.markAppleNotesConnected(false)
                }
                .buttonStyle(GlassPillButtonStyle())
                Text("To stop the copying completely, also delete the shortcut in the Shortcuts app.")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
            }
        }
        .task { await RemoteConfig.shared.refresh() }
        .onChange(of: scenePhase) { _, phase in
            // Back from switching the automation on: check without being asked.
            guard phase == .active, awaitingReturn else { return }
            awaitingReturn = false
            Task { await runCheck() }
        }
        .presentationDetents([.large])
        .preferredColorScheme(.dark)
    }

    private func openShortcut() {
        awaitingReturn = true
        var components = URLComponents(string: "shortcuts://open-shortcut")!
        components.queryItems = [URLQueryItem(name: "name", value: AppConfig.notesShortcutName)]
        if let url = components.url { openURL(url) }
    }

    /// Sends a test note and waits for the shortcut to confirm it saved it.
    private func runCheck(_ kind: AppleNotesBridge.TestKind = .create) async {
        guard !checking else { return }
        checking = true
        checkFailed = false
        sentKind = nil
        let sentAt = Date.now
        // The longer wait leaves time to lock the iPhone for the locked test.
        await bridge.sendTestNote(after: kind == .create ? 2 : 8, kind: kind)
        var saved = false
        if bridge.errorMessage == nil {
            for _ in 0..<40 {
                try? await Task.sleep(for: .milliseconds(500))
                if let confirmed = bridge.test?.confirmedAt, confirmed >= sentAt {
                    saved = true
                    break
                }
            }
        }
        checking = false
        sentKind = saved ? kind : nil
        checkFailed = !saved && bridge.errorMessage == nil
    }

    /// Optional: lets Nestor change text inside a note by deleting and rebuilding it.
    private var rewriteCard: some View {
        @Bindable var bridge = AppleNotesBridge.shared
        return VStack(alignment: .leading, spacing: 10) {
            Toggle("Allow Nestor to rewrite notes", isOn: $bridge.allowRewrite)
                .font(.headline)
                .foregroundStyle(Theme.primaryText)
                .tint(Theme.accentGreen)
            Text("Off: Nestor only adds lines to the end of a note. On: Nestor can change text inside a note, by deleting it in Apple Notes and creating it again from its own copy.")
            if bridge.allowRewrite {
                Text("Photos, checklists, formatting and anything you typed into that note in Apple Notes are lost when it is rewritten.")
                    .foregroundStyle(Color.orange)
                Text("One more switch is needed: iPhone Settings \u{203A} Apps \u{203A} Shortcuts \u{203A} Advanced \u{203A} Allow Deleting Without Confirmation.")
                Button("Test rewriting a note") { Task { await runCheck(.rewrite) } }
                    .buttonStyle(GlassPillButtonStyle())
                    .disabled(checking)
                if sentKind == .rewrite {
                    Text("Sent. The newest \u{201C}Nestor test note\u{201D} should now say \u{201C}Rewritten\u{2026}\u{201D}, and the old one should be gone.")
                }
            }
        }
        .font(.footnote)
        .foregroundStyle(Theme.secondaryText)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .glassCard()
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
}

/// Small drawing of the shortcut's top box, showing where the switch is.
private struct AutomationHint: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "bell.fill").foregroundStyle(Theme.secondaryText)
                Text("When I receive a notification from Nestor AI")
                    .foregroundStyle(Theme.primaryText)
                Image(systemName: "chevron.right.circle")
                    .font(.title3)
                    .foregroundStyle(Color.cyan)
                    .padding(4)
                    .overlay(Circle().stroke(Color.orange, lineWidth: 2))
            }
            Divider().overlay(Color.white.opacity(0.15))
            HStack {
                Text("Automation").foregroundStyle(Theme.primaryText)
                Spacer()
                Capsule()
                    .fill(Theme.accentGreen)
                    .frame(width: 44, height: 26)
                    .overlay(alignment: .trailing) {
                        Circle().fill(Color.white).padding(3)
                    }
                    .padding(3)
                    .overlay(Capsule().stroke(Color.orange, lineWidth: 2))
            }
        }
        .font(.caption)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14)
                .strokeBorder(Color.white.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [5]))
        )
        .accessibilityHidden(true)
    }
}
