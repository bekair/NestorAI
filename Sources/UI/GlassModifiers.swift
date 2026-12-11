import SwiftUI

extension View {
    /// Liquid Glass on iOS 26 (when built with the iOS 26 SDK), frosted material otherwise.
    @ViewBuilder
    func glassSurface<S: Shape>(in shape: S, interactive: Bool = false) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            self.glassEffect(interactive ? Glass.regular.interactive() : Glass.regular, in: shape)
        } else {
            self.materialSurface(in: shape)
        }
        #else
        self.materialSurface(in: shape)
        #endif
    }

    /// Rounded glass card used for list rows, reminders and action cards.
    func glassCard(cornerRadius: CGFloat = Theme.cardRadius) -> some View {
        glassSurface(in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }

    fileprivate func materialSurface<S: Shape>(in shape: S) -> some View {
        self
            .background(.ultraThinMaterial, in: shape)
            .overlay(shape.stroke(Color.white.opacity(0.15), lineWidth: 0.5))
    }
}

/// Small capsule button ("TR · Dinle / Listen", "Open in Funda", "Play / İzle").
struct GlassPillButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.primaryText)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(
                Capsule().fill(prominent ? Color.cyan.opacity(0.28) : Color.white.opacity(0.06))
            )
            .glassSurface(in: Capsule(), interactive: true)
            .opacity(configuration.isPressed ? 0.7 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

/// The floating `Auto | TR | EN` capsule.
struct LanguageCapsulePicker: View {
    @Binding var selection: AssistantLanguage
    var compact = false
    @Namespace private var highlight

    var body: some View {
        HStack(spacing: 2) {
            ForEach(AssistantLanguage.allCases) { language in
                Button {
                    withAnimation(.snappy(duration: 0.25)) { selection = language }
                } label: {
                    Text(language.rawValue)
                        .font(compact ? .footnote.weight(.semibold) : .subheadline.weight(.semibold))
                        .foregroundStyle(selection == language ? Theme.primaryText : Theme.secondaryText)
                        .padding(.horizontal, compact ? 10 : 16)
                        .padding(.vertical, compact ? 5 : 8)
                        .background {
                            if selection == language {
                                Capsule()
                                    .fill(Color.white.opacity(0.2))
                                    .matchedGeometryEffect(id: "selected", in: highlight)
                            }
                        }
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(selection == language ? .isSelected : [])
            }
        }
        .padding(3)
        .glassSurface(in: Capsule(), interactive: true)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Assistant language")
    }
}
