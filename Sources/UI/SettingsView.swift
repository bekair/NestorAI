import SwiftUI

/// Tab 4 — Phase 1B subset of mockup 1 (right screen): assistant controls only.
/// Connected Accounts and Integrations sections arrive with their phases.
struct SettingsView: View {
    @Environment(WakeWordService.self) private var wakeWord
    @AppStorage(StorageKeys.assistantLanguage) private var language: AssistantLanguage = .auto
    @AppStorage(StorageKeys.wakeWordEnabled) private var wakeWordEnabled = false
    @State private var showDiagnostics = false

    var body: some View {
        ScreenScaffold {
            ScreenHeader(title: "Settings") {
                Image(systemName: "gearshape.fill")
                    .font(.title2)
                    .foregroundStyle(Theme.secondaryText)
            }
            .onLongPressGesture { withAnimation { showDiagnostics.toggle() } }

            SectionCaption(text: "Assistant controls")

            VStack(alignment: .leading, spacing: 6) {
                Toggle(isOn: $wakeWordEnabled) {
                    Text("Background \u{201C}Hey Bro\u{201D} Listening")
                        .foregroundStyle(Theme.primaryText)
                }
                .tint(Theme.accentGreen)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .glassCard()

                Text("Always listening for the wake word, also when the screen is locked")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.leading, 12)
            }

            HStack {
                Text("Assistant Language")
                    .foregroundStyle(Theme.primaryText)
                Spacer()
                LanguageCapsulePicker(selection: $language, compact: true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .glassCard()

            if showDiagnostics {
                SectionCaption(text: "Wake word diagnostics")
                VStack(alignment: .leading, spacing: 8) {
                    DiagnosticRow(label: "State", value: wakeWord.state.statusText)
                    DiagnosticRow(label: "Detections", value: "\(wakeWord.detectionCount)")
                    DiagnosticRow(
                        label: "Last detection",
                        value: wakeWord.lastDetection?.formatted(date: .omitted, time: .standard) ?? "—"
                    )
                    DiagnosticRow(label: "Threshold", value: String(format: "%.2f", wakeWord.threshold))
                }
                .padding(16)
                .glassCard()
                .transition(.opacity)
            }
        }
    }
}

private struct DiagnosticRow: View {
    let label: String
    let value: String

    var body: some View {
        HStack {
            Text(label).foregroundStyle(Theme.secondaryText)
            Spacer()
            Text(value).foregroundStyle(Theme.primaryText).monospacedDigit()
        }
        .font(.subheadline)
    }
}
