import SwiftUI

/// Iridescent "soap bubble" orb from the mockups. Its motion reflects the assistant state;
/// `level` (0...1, microphone or speaker loudness) adds extra wobble while active.
struct OrbView: View {
    var state: AssistantState
    var level: Float = 0
    var size: CGFloat = 190

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: state == .sleeping)) { context in
            let t = context.date.timeIntervalSinceReferenceDate
            let motion = Motion(state: state, level: Double(level))
            let breathing = 1 + motion.breath * sin(t * motion.breathSpeed)

            layers(time: t, motion: motion)
            .frame(width: size, height: size)
            .scaleEffect(breathing)
        }
        .frame(width: size * 1.15, height: size * 1.15)
        .accessibilityHidden(true)
    }

    private func layers(time t: Double, motion: Motion) -> some View {
        let blob = BlobShape(phase: t * motion.speed, wobble: motion.wobble)
        let core = RadialGradient(
            colors: [Color.cyan.opacity(0.10), Color.teal.opacity(0.28), Color.indigo.opacity(0.35)],
            center: .center,
            startRadius: 0,
            endRadius: size * 0.55
        )
        let film = AngularGradient(
            colors: [Color.cyan, Color.purple, Color.pink, Color.mint, Color.blue, Color.cyan],
            center: .center,
            angle: .degrees(t * motion.speed * 40)
        )
        let rim = AngularGradient(
            colors: [Color.white.opacity(0.9), Color.cyan, Color.purple.opacity(0.8), Color.pink.opacity(0.7), Color.white.opacity(0.9)],
            center: .center,
            angle: .degrees(-t * motion.speed * 25)
        )
        let glowOpacity: Double = 0.22 * motion.brightness
        let filmOpacity: Double = 0.45 * motion.brightness
        let rimOpacity: Double = 0.55 + 0.45 * motion.brightness
        let rimWidth: CGFloat = max(1, size * 0.012)

        return ZStack {
            // Soft outer glow
            Circle()
                .fill(Color.cyan.opacity(glowOpacity))
                .blur(radius: size * 0.18)
                .scaleEffect(1.15)

            // Translucent teal core
            blob.fill(core)

            // Swirling iridescent film
            blob.fill(film)
                .opacity(filmOpacity)
                .blur(radius: size * 0.06)
                .mask(blob)

            // Bright rim
            blob.stroke(rim, lineWidth: rimWidth)
                .opacity(rimOpacity)

            // Specular highlight
            Ellipse()
                .fill(Color.white.opacity(0.55))
                .frame(width: size * 0.32, height: size * 0.14)
                .blur(radius: size * 0.04)
                .rotationEffect(.degrees(-30))
                .offset(x: -size * 0.18, y: -size * 0.26)
        }
    }
}

private struct Motion {
    let speed: Double
    let wobble: Double
    let breath: Double
    let breathSpeed: Double
    let brightness: Double

    init(state: AssistantState, level: Double) {
        switch state {
        case .sleeping:
            speed = 0; wobble = 0.015; breath = 0; breathSpeed = 0; brightness = 0.45
        case .listeningForWakeWord:
            speed = 0.5; wobble = 0.03; breath = 0.025; breathSpeed = 1.6; brightness = 0.8
        case .listeningToCommand:
            speed = 1.4; wobble = 0.05 + level * 0.12; breath = 0.04; breathSpeed = 3.2; brightness = 1
        case .thinking:
            speed = 2.2; wobble = 0.035; breath = 0.02; breathSpeed = 4.5; brightness = 0.9
        case .speaking:
            speed = 1.0; wobble = 0.05 + level * 0.15; breath = 0.03; breathSpeed = 2.4; brightness = 1
        }
    }
}

/// A circle whose radius is gently perturbed by layered sine waves.
private struct BlobShape: Shape {
    var phase: Double
    var wobble: Double

    func path(in rect: CGRect) -> Path {
        let center = CGPoint(x: rect.midX, y: rect.midY)
        let radius = min(rect.width, rect.height) / 2 / (1 + wobble)
        let steps = 96
        var path = Path()
        for i in 0...steps {
            let angle = Double(i) / Double(steps) * 2 * .pi
            let distortion = 1 + wobble * (
                0.5 * sin(3 * angle + phase)
                + 0.3 * sin(5 * angle - phase * 1.3)
                + 0.2 * sin(2 * angle + phase * 0.7)
            )
            let point = CGPoint(
                x: center.x + cos(angle) * radius * distortion,
                y: center.y + sin(angle) * radius * distortion
            )
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }
}
