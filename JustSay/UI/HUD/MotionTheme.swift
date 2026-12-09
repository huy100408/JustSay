import AppKit
import SwiftUI

enum MotionTheme {
    static let spring = Animation.interpolatingSpring(stiffness: 260, damping: 22)
    static func refreshInterval(for screen: NSScreen?) -> TimeInterval {
        1 / Double(max(30, min(120, screen?.maximumFramesPerSecond ?? 60)))
    }
}

struct AuroraSurface: View {
    enum Tone: Equatable { case idle, recording, processing }
    var tone: Tone
    var interval = 1.0 / 60
    var animate = true
    @Environment(\.accessibilityReduceMotion) private var quiet

    private var colors: [Color] {
        switch tone {
        case .idle: return [Color(white: 0.23), .teal, .blue]
        case .recording: return [.green, .cyan, .mint]
        case .processing: return [.indigo, .purple, .orange]
        }
    }
    var body: some View {
        TimelineView(.animation(minimumInterval: interval, paused: quiet || !animate)) { tick in
            Canvas { ctx, size in
                let t = quiet || !animate ? 0 : tick.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 120)
                for (i, color) in colors.enumerated() {
                    let k = Double(i)
                    let center = CGPoint(x: size.width * (0.2 + k * 0.30 + sin(t * 0.32 + k) * 0.1),
                                         y: size.height * (0.52 + sin(t * 0.25 + k * 2) * 0.23))
                    let radius = max(size.width * 0.36, size.height * 0.50)
                    let field = GraphicsContext.Shading.radialGradient(
                        Gradient(colors: [color.opacity(0.30), color.opacity(0.1), .clear]),
                        center: center, startRadius: 0, endRadius: radius)
                    ctx.fill(Path(CGRect(origin: .zero, size: size)), with: field)
                }
            }
        }.allowsHitTesting(false).accessibilityHidden(true)
    }
}

private struct TactileCard: ViewModifier {
    @State private var active = false
    @Environment(\.accessibilityReduceMotion) private var quiet
    func body(content: Content) -> some View {
        content.offset(y: active && !quiet ? -1 : 0)
            .background(active ? Color.primary.opacity(0.055) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .onHover { active = $0 }
            .animation(quiet ? nil : MotionTheme.spring, value: active)
    }
}
extension View { func tactileCard() -> some View { modifier(TactileCard()) } }
