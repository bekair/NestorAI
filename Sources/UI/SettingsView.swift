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
                caption: "A short reply in Gemini\u{2019}s voice (\u{201C}Efendim?\u{201D}, \u{201C}Buyur.\u{201D} in Turkish), right after the chime",
                isOn: $spokenWakeReply
            )

            SectionCaption(text: "Gemini")
            GeminiKeyCard()

            LocationCard()

            WeatherTestCard()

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
                    DiagnosticRow(label: "Gemini model", value: AppConfig.liveModel)
                    DiagnosticRow(label: "Voice", value: AppConfig.voiceName)
                    Text("Last Gemini close: \(ConversationSession.lastCloseReason ?? "—")")
                        .font(.caption.monospaced())
                        .foregroundStyle(Theme.secondaryText)
                        .textSelection(.enabled)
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

/// Google AI Studio API key, stored only in the Keychain. The model is fixed by the
/// developers (AppConfig) and is not user-selectable.
private struct GeminiKeyCard: View {
    @State private var draft = ""
    @State private var hasKey = KeychainHelper.read(.geminiAPIKey) != nil
    @State private var message: String?
    private var replies: WakeReplyCache { WakeReplyCache.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: hasKey ? "checkmark.seal.fill" : "key.fill")
                    .foregroundStyle(hasKey ? Theme.accentGreen : Theme.secondaryText)
                Text(hasKey ? "API key saved" : "Google AI Studio API key")
                    .foregroundStyle(Theme.primaryText)
                Spacer()
                if hasKey {
                    Button("Remove", role: .destructive) {
                        KeychainHelper.delete(.geminiAPIKey)
                        hasKey = false
                        message = nil
                    }
                    .font(.subheadline)
                }
            }

            HStack(spacing: 8) {
                SecureField(hasKey ? "Paste a new key to replace" : "Paste your key", text: $draft)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .textContentType(.password)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(RoundedRectangle(cornerRadius: 12).fill(Color.white.opacity(0.08)))
                Button("Save") { save() }
                    .buttonStyle(GlassPillButtonStyle(prominent: true))
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }

            if hasKey {
                HStack(spacing: 8) {
                    if replies.isGenerating { ProgressView().controlSize(.small) }
                    Text(replyStatus)
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                    Spacer()
                    if !replies.isGenerating {
                        Button("Regenerate") {
                            Task { await replies.generateIfNeeded(force: true) }
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
            }

            Text(message ?? "Free at aistudio.google.com \u{203A} Get API key. Stored only in this iPhone\u{2019}s Keychain.")
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
        }
        .padding(16)
        .glassCard()
    }

    private var replyStatus: String {
        if replies.isGenerating {
            return "Creating voice replies\u{2026} \(replies.readyCount)/\(replies.totalCount)"
        }
        if let error = replies.lastError {
            return "Voice replies failed: \(error)"
        }
        return "Voice replies ready: \(replies.readyCount)/\(replies.totalCount)"
    }

    private func save() {
        let key = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return }
        if KeychainHelper.save(key, for: .geminiAPIKey) {
            draft = ""
            hasKey = true
            message = "Saved. Say \u{201C}Hey Bro\u{201D} and talk."
            // A new key may belong to another account: rebuild the clips with it.
            Task { await replies.generateIfNeeded(force: true) }
        } else {
            message = "Could not save the key to the Keychain."
        }
    }
}

/// "Share my city with Gemini" toggle plus the current place.
private struct LocationCard: View {
    @AppStorage(StorageKeys.shareLocation) private var shareLocation = true
    @Environment(\.openURL) private var openURL
    private var location: LocationService { LocationService.shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: $shareLocation) {
                Text("Share my city with Gemini").foregroundStyle(Theme.primaryText)
            }
            .tint(Theme.accentGreen)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .glassCard()
            .onChange(of: shareLocation) { _, on in if on { location.requestPermissionIfNeeded() } }

            Group {
                if !shareLocation {
                    Text("Off: Gemini will ask which city when it needs one")
                } else if location.authorization == .denied || location.authorization == .restricted {
                    Button("Location is off for Nestor \u{2014} open iPhone Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                } else if let place = location.place {
                    Text("Now: \(place). Only the city is shared, for questions like \u{201C}weather here\u{201D}")
                } else {
                    Text("Finding your city\u{2026}")
                }
            }
            .font(.caption)
            .foregroundStyle(Theme.secondaryText)
            .padding(.leading, 12)
        }
    }
}

/// Temporary: checks whether WeatherKit works with Sideloadly-signed builds.
private struct WeatherTestCard: View {
    @State private var probe = WeatherProbe()
    @Environment(\.openURL) private var openURL

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "cloud.sun.fill").foregroundStyle(Color.cyan)
                Text("WeatherKit test").foregroundStyle(Theme.primaryText)
                Spacer()
                if probe.isRunning {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Test") { Task { await probe.run() } }
                        .buttonStyle(GlassPillButtonStyle(prominent: true))
                }
            }
            if let result = probe.result {
                Text(result)
                    .font(.footnote)
                    .foregroundStyle(probe.succeeded ? Theme.primaryText : Color.orange)
                    .textSelection(.enabled)
            }
            if probe.succeeded {
                // Apple requires this attribution wherever WeatherKit data is shown.
                Button {
                    if let link = probe.attributionLink { openURL(link) }
                } label: {
                    AsyncImage(url: probe.attributionLogo) { image in
                        image.resizable().scaledToFit()
                    } placeholder: {
                        Text("\u{F8FF} Weather").font(.caption)
                    }
                    .frame(height: 14)
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.secondaryText)
            }
        }
        .padding(16)
        .glassCard()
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
