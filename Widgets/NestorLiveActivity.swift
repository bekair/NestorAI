import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

/// Dynamic Island + Lock Screen presentation of the "Hey Bro" listener.
struct NestorLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: NestorActivityAttributes.self) { context in
            LockScreenView(state: context.state)
                .activityBackgroundTint(context.state.backgroundTint)
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    IslandOrb(state: state, size: 46)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    StopButton(state: state, size: 40)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.center) {
                    VStack(spacing: 2) {
                        Text("Hey Bro \u{2022}")
                            .font(.headline)
                            .foregroundStyle(.white)
                        Text(state.statusText)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(state.tint)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    DetectionFooter(state: state)
                        .padding(.top, 4)
                }
            } compactLeading: {
                IslandOrb(state: state, size: 22)
            } compactTrailing: {
                Text(state.shortText)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(state.tint)
                    .lineLimit(1)
            } minimal: {
                IslandOrb(state: state, size: 20)
            }
            .keylineTint(.cyan)
        }
    }
}

// MARK: - Lock Screen (also StandBy and the alert banner on iPhones without an island)

private struct LockScreenView: View {
    let state: NestorActivityAttributes.ContentState

    private var heard: Bool { state.phase == .heard }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 14) {
                IslandOrb(state: state, size: heard ? 60 : 50)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Hey Bro \u{2022}")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Color.white.opacity(0.8))
                    Text(state.statusText)
                        .font(heard ? .title2.weight(.bold) : .title3.weight(.semibold))
                        .foregroundStyle(state.tint)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    DetectionFooter(state: state)
                }
                Spacer(minLength: 0)
            }

            // Countdown for the command window; animates on its own without updates.
            if let window = state.commandWindow {
                ProgressView(timerInterval: window, countsDown: true) {
                    EmptyView()
                } currentValueLabel: {
                    EmptyView()
                }
                .tint(Color.cyan)
            }

            HStack(spacing: 10) {
                LanguageChip(state: state)
                Spacer(minLength: 0)
                StopChip(state: state)
            }
        }
        .padding(16)
    }
}

private struct LanguageChip: View {
    let state: NestorActivityAttributes.ContentState

    var body: some View {
        Button(intent: SwitchLanguageIntent()) {
            HStack(spacing: 6) {
                Image(systemName: "globe")
                Text(state.languageCode)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.white.opacity(0.14)))
        }
        .buttonStyle(.plain)
    }
}

private struct StopChip: View {
    let state: NestorActivityAttributes.ContentState

    var body: some View {
        Button(intent: StopListeningIntent()) {
            HStack(spacing: 6) {
                Image(systemName: "stop.fill")
                Text(state.stopText)
            }
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(Capsule().fill(Color.red.opacity(0.35)))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Pieces

/// Static version of the app's iridescent orb with a state symbol inside.
private struct IslandOrb: View {
    let state: NestorActivityAttributes.ContentState
    let size: CGFloat

    var body: some View {
        ZStack {
            Circle()
                .fill(
                    AngularGradient(
                        colors: [Color.cyan, Color.purple, Color.pink, Color.mint, Color.cyan],
                        center: .center
                    )
                )
                .opacity(state.phase == .listening ? 0.55 : 0.95)
            Circle()
                .fill(
                    RadialGradient(
                        colors: [Color.black.opacity(0.15), Color.black.opacity(0.55)],
                        center: .center,
                        startRadius: 0,
                        endRadius: size * 0.6
                    )
                )
            Circle()
                .strokeBorder(Color.white.opacity(0.55), lineWidth: max(1, size * 0.04))
            Image(systemName: state.symbolName)
                .font(.system(size: size * 0.42, weight: .semibold))
                .foregroundStyle(.white)
        }
        .frame(width: size, height: size)
    }
}

private struct StopButton: View {
    let state: NestorActivityAttributes.ContentState
    let size: CGFloat

    var body: some View {
        Button(intent: StopListeningIntent()) {
            Image(systemName: "stop.fill")
                .font(.system(size: size * 0.38, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: size, height: size)
                .background(Circle().fill(Color.white.opacity(0.16)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(state.stopText)
    }
}

private struct DetectionFooter: View {
    let state: NestorActivityAttributes.ContentState

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color.cyan)
            Text(state.detectionsText)
            if let last = state.lastDetection {
                Text("\u{b7}")
                Text(last, style: .relative)
            }
        }
        .font(.caption)
        .foregroundStyle(Color.white.opacity(0.65))
        .lineLimit(1)
    }
}

private extension NestorActivityAttributes.ContentState {
    /// Card background: deep navy while waiting, teal glow while listening to a command.
    var backgroundTint: Color {
        switch phase {
        case .heard: return Color(red: 0.02, green: 0.24, blue: 0.30).opacity(0.92)
        default: return Color(red: 0.06, green: 0.09, blue: 0.14).opacity(0.88)
        }
    }

    var tint: Color {
        switch phase {
        case .listening: return Color.white.opacity(0.75)
        case .heard: return Color.cyan
        case .thinking: return Color.purple
        case .speaking: return Color.mint
        }
    }
}
