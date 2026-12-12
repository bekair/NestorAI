import SwiftUI

/// Tab 1 — orb, language capsule, status pill and transcript (mockup 2, left screen).
struct AssistantView: View {
    @Environment(WakeWordService.self) private var wakeWord
    @AppStorage(StorageKeys.assistantLanguage) private var language: AssistantLanguage = .auto
    @AppStorage(StorageKeys.wakeWordEnabled) private var wakeWordEnabled = false

    var body: some View {
        ZStack {
            AppBackground()

            VStack(spacing: 18) {
                IslandPill(state: wakeWord.state, level: wakeWord.audioLevel, turkish: language.prefersTurkish)
                    .padding(.top, 4)

                LanguageCapsulePicker(selection: $language)

                Spacer(minLength: 8)

                Button {
                    wakeWordEnabled.toggle()
                } label: {
                    OrbView(state: wakeWord.state, level: wakeWord.audioLevel)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(wakeWord.state.isActive ? "Stop listening" : "Start listening")

                Text(hint)
                    .font(.headline)
                    .foregroundStyle(Theme.primaryText.opacity(0.85))
                    .multilineTextAlignment(.center)

                if let error = wakeWord.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.footnote)
                        .foregroundStyle(Color.orange)
                        .padding(12)
                        .glassCard(cornerRadius: 14)
                }

                Spacer(minLength: 8)

                TranscriptList(lines: wakeWord.transcript)
                    .frame(maxHeight: 200)
            }
            .padding(.horizontal, Theme.screenPadding)
            .padding(.bottom, 8)
        }
    }

    private var hint: String {
        switch wakeWord.state {
        case .sleeping: return "Tap the orb or turn on \"Hey Bro\" listening"
        case .listeningForWakeWord: return "Say \"Hey Bro\""
        default: return wakeWord.state.statusText
        }
    }
}

/// In-app twin of the Dynamic Island. iOS hides an app's own Live Activity while the app
/// is open, so this black pill sits right under the island and grows when "Hey Bro" is heard.
private struct IslandPill: View {
    let state: AssistantState
    let level: Float
    let turkish: Bool

    private var heard: Bool { state == .listeningToCommand }

    var body: some View {
        HStack(spacing: 12) {
            WaveformBars(level: state.isActive ? level : 0, active: state.isActive)
            VStack(alignment: .leading, spacing: 1) {
                Text("Hey Bro \u{2022}")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Theme.primaryText)
                Text(statusText)
                    .font(heard ? .subheadline.weight(.semibold) : .caption)
                    .foregroundStyle(heard ? Color.cyan : Theme.secondaryText)
                    .contentTransition(.opacity)
            }
            Spacer(minLength: 0)
            WaveformBars(level: state.isActive ? level : 0, active: state.isActive)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, heard ? 16 : 10)
        .frame(maxWidth: heard ? 340 : 280)
        .background(
            Capsule()
                .fill(Color.black)
                .shadow(color: heard ? Color.cyan.opacity(0.45) : .clear, radius: 18)
        )
        .overlay(Capsule().strokeBorder(Color.white.opacity(heard ? 0.25 : 0.08), lineWidth: 1))
        .animation(.spring(response: 0.4, dampingFraction: 0.7), value: heard)
        .animation(.easeOut(duration: 0.2), value: state)
        .accessibilityElement(children: .combine)
    }

    private var statusText: String {
        switch (state, turkish) {
        case (.sleeping, false): return "Paused"
        case (.sleeping, true): return "Duraklat\u{131}ld\u{131}"
        case (.listeningForWakeWord, false): return "Listening for \u{201C}Hey Bro\u{201D}"
        case (.listeningForWakeWord, true): return "\u{201C}Hey Bro\u{201D} bekleniyor"
        case (.listeningToCommand, false): return "I\u{2019}m listening\u{2026}"
        case (.listeningToCommand, true): return "Seni dinliyorum\u{2026}"
        case (.thinking, false): return "Thinking\u{2026}"
        case (.thinking, true): return "D\u{fc}\u{15f}\u{fc}n\u{fc}yorum\u{2026}"
        case (.speaking, false): return "Speaking\u{2026}"
        case (.speaking, true): return "Konu\u{15f}uyorum\u{2026}"
        }
    }
}

private struct WaveformBars: View {
    let level: Float
    let active: Bool

    private let weights: [Double] = [0.35, 0.7, 1.0, 0.6, 0.85, 0.45]

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !active)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            HStack(spacing: 2.5) {
                ForEach(weights.indices, id: \.self) { index in
                    Capsule()
                        .fill(LinearGradient(colors: [Color.cyan, Color.purple], startPoint: .top, endPoint: .bottom))
                        .frame(width: 3, height: barHeight(index: index, time: t))
                }
            }
            .frame(height: 26)
        }
    }

    private func barHeight(index: Int, time: Double) -> CGFloat {
        guard active else { return 4 }
        let idle = 0.25 + 0.15 * sin(time * 3 + Double(index))
        let energy = max(idle, Double(level) * weights[index])
        return CGFloat(4 + 22 * min(1, energy))
    }
}

private struct TranscriptList: View {
    let lines: [TranscriptLine]

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(lines) { line in
                        TranscriptBubble(line: line).id(line.id)
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            .onChange(of: lines.last?.id) { _, newID in
                guard let newID else { return }
                withAnimation { proxy.scrollTo(newID, anchor: .bottom) }
            }
        }
    }
}

private struct TranscriptBubble: View {
    let line: TranscriptLine

    var body: some View {
        switch line.role {
        case .system:
            Text("\(line.text) · \(line.date.formatted(date: .omitted, time: .shortened))")
                .font(.caption)
                .foregroundStyle(Theme.tertiaryText)
                .frame(maxWidth: .infinity)
        case .user, .assistant:
            let isUser = line.role == .user
            HStack {
                if isUser { Spacer(minLength: 48) }
                Text(isUser ? line.text : "Hey Bro • \(line.text)")
                    .font(.subheadline)
                    .foregroundStyle(Theme.primaryText)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.white.opacity(isUser ? 0.10 : 0.04))
                    )
                if !isUser { Spacer(minLength: 48) }
            }
        }
    }
}
