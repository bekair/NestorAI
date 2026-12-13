import SwiftUI

/// Tab 4 — Phase 1B subset of mockup 1 (right screen): assistant controls only.
/// Connected Accounts and Integrations sections arrive with their phases.
struct SettingsView: View {
    @Environment(WakeWordService.self) private var wakeWord
    @AppStorage(StorageKeys.assistantLanguage) private var language: AssistantLanguage = .auto
    @AppStorage(StorageKeys.wakeWordEnabled) private var wakeWordEnabled = false
    @AppStorage(StorageKeys.liveActivityEnabled) private var liveActivityEnabled = true
    @AppStorage(StorageKeys.spokenWakeReply) private var spokenWakeReply = true
    @AppStorage(StorageKeys.wakeSensitivity) private var sensitivity: WakeSensitivity = .medium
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

            SectionCaption(text: "Wake word")

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Sensitivity")
                        .foregroundStyle(Theme.primaryText)
                    Spacer()
                    SensitivityPicker(selection: $sensitivity)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .glassCard()

                Text("Raise it if \u{201C}Hey Bro\u{201D} is missed, lower it if it triggers by itself")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .padding(.leading, 12)
            }

            SettingsToggle(
                title: "Show on Lock Screen",
                caption: "A live card shows Hey Bro is listening, with Stop and TR/EN buttons. When it hears you, a banner pops up with a countdown. Also uses the Dynamic Island on iPhones that have one.",
                isOn: $liveActivityEnabled
            )

            SettingsToggle(
                title: "Answer \u{201C}Yes?\u{201D} when it hears me",
                caption: "Says \u{201C}Efendim?\u{201D} in Turkish mode, after the chime",
                isOn: $spokenWakeReply
            )

            SectionCaption(text: "Lock Screen card status")
            VStack(alignment: .leading, spacing: 10) {
                Text(wakeWord.liveActivityStatus.isEmpty ? "Not started yet" : wakeWord.liveActivityStatus)
                    .font(.footnote.monospaced())
                    .foregroundStyle(Theme.primaryText)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Show Lock Screen card now") { wakeWord.testLiveActivity() }
                    .buttonStyle(GlassPillButtonStyle(prominent: true))
            }
            .padding(16)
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
                    DiagnosticRow(
                        label: "Threshold / boost",
                        value: String(format: "%.2f / %.1f", wakeWord.sensitivity.threshold, wakeWord.sensitivity.score)
                    )
                }
                .padding(16)
                .glassCard()
                .transition(.opacity)
            }
        }
        .onChange(of: sensitivity) { _, newValue in wakeWord.setSensitivity(newValue) }
        .onChange(of: liveActivityEnabled) { _, _ in wakeWord.refreshLiveActivity() }
    }
}

private struct SettingsToggle: View {
    let title: String
    let caption: String
    @Binding var isOn: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $isOn) {
                Text(title).foregroundStyle(Theme.primaryText)
            }
            .tint(Theme.accentGreen)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .glassCard()

            Text(caption)
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .padding(.leading, 12)
        }
    }
}

private struct SensitivityPicker: View {
    @Binding var selection: WakeSensitivity

    var body: some View {
        HStack(spacing: 2) {
            ForEach(WakeSensitivity.allCases) { level in
                Button {
                    withAnimation(.snappy(duration: 0.25)) { selection = level }
                } label: {
                    Text(level.rawValue)
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(selection == level ? Theme.primaryText : Theme.secondaryText)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background {
                            if selection == level {
                                Capsule().fill(Color.white.opacity(0.2))
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(3)
        .glassSurface(in: Capsule(), interactive: true)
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
