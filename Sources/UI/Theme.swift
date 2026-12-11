import SwiftUI

/// Visual tokens taken from Design/Mockups.
enum Theme {
    static let backgroundTop = Color(hex: 0x0F1724)
    static let backgroundBottom = Color(hex: 0x122B38)
    static let glowTeal = Color(hex: 0x1FA2A6)
    static let glowViolet = Color(hex: 0x6A4FC7)
    static let accentGreen = Color(hex: 0x34C759)

    static let primaryText = Color.white
    static let secondaryText = Color.white.opacity(0.62)
    static let tertiaryText = Color.white.opacity(0.42)

    static let cardRadius: CGFloat = 18
    static let screenPadding: CGFloat = 20
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: opacity
        )
    }
}

/// Deep nocturnal gradient with soft teal/violet glows, as in the mockups.
struct AppBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(
                colors: [Theme.backgroundTop, Theme.backgroundBottom],
                startPoint: .top,
                endPoint: .bottom
            )
            Circle()
                .fill(Theme.glowTeal.opacity(0.35))
                .frame(width: 360, height: 360)
                .blur(radius: 120)
                .offset(x: -150, y: 260)
            Circle()
                .fill(Theme.glowViolet.opacity(0.35))
                .frame(width: 320, height: 320)
                .blur(radius: 120)
                .offset(x: 170, y: 120)
            Circle()
                .fill(Theme.glowTeal.opacity(0.18))
                .frame(width: 280, height: 280)
                .blur(radius: 110)
                .offset(x: 120, y: -300)
        }
        .ignoresSafeArea()
    }
}
