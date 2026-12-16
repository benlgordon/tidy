import SwiftUI

/// The hourglass the notch shows while a file is going out of sight or coming back: pearl ends, clear
/// glass and Tidy-blue sand. The sand runs through, the glass turns over, and it runs again.
struct HourglassGlass: View {
    var height: CGFloat
    /// A fixed moment instead of the clock, for stills.
    var at: Double?
    @State private var start = Date()
    @Environment(\.accessibilityReduceMotion) private var still

    /// Seconds for the sand to run through, and for the glass to turn over.
    static let run = 2.3, turn = 0.6

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 60, paused: at != nil || still)) { tl in
            Canvas { ctx, size in
                Self.draw(&ctx, size: size, t: at ?? (still ? 1.1 : tl.date.timeIntervalSince(start)))
            }
        }
        .frame(width: height, height: height)
        .accessibilityHidden(true)
    }

    /// Drawn on a box 100 high, 100 wide, the glass in its middle.
    static func draw(_ ctx: inout GraphicsContext, size: CGSize, t: Double) {
        let phase = max(0, t).truncatingRemainder(dividingBy: run + turn)
        let p = min(1, phase / run)                                   // how much has run through
        let raw = max(0, phase - run) / turn
        let u = raw * raw * (3 - 2 * raw)                             // how far it has turned over
        ctx.scaleBy(x: size.height / 100, y: size.height / 100)
        ctx.translateBy(x: size.width / size.height * 50, y: 50)
        ctx.rotate(by: .degrees(180 * u))
        ctx.translateBy(x: -50, y: -50)

        let glass = bulbs
        ctx.fill(glass, with: .color(.white.opacity(0.14)))
        var sand = ctx
        sand.clip(to: glass)
        let blue = GraphicsContext.Shading.linearGradient(Gradient(colors: [Color(red: 0.35, green: 0.72, blue: 1), Color(red: 0.04, green: 0.52, blue: 1)]),
                                                          startPoint: CGPoint(x: 30, y: 20), endPoint: CGPoint(x: 70, y: 86))
        if u > 0 {
            // turning: the sand slides from the cap to the neck
            sand.fill(Path(CGRect(x: 0, y: 60 - 10 * u, width: 100, height: 27 + 1 * u)), with: blue)
        } else {
            let top = 50 - 28 * (1 - p).squareRoot()
            var upper = Path()
            upper.move(to: CGPoint(x: 0, y: top)); upper.addQuadCurve(to: CGPoint(x: 100, y: top), control: CGPoint(x: 50, y: top + 7 * min(1, p * 6)))
            upper.addLine(to: CGPoint(x: 100, y: 50)); upper.addLine(to: CGPoint(x: 0, y: 50)); upper.closeSubpath()
            if p < 1 { sand.fill(upper, with: blue) }
            let heap = 87 - 27 * pow(p, 0.7), peak = 9 * min(1, p * 5) * (1 - max(0, p - 0.85) / 0.15)
            var lower = Path()
            lower.move(to: CGPoint(x: 14, y: heap + peak * 0.5)); lower.addQuadCurve(to: CGPoint(x: 86, y: heap + peak * 0.5), control: CGPoint(x: 50, y: heap - peak))
            lower.addLine(to: CGPoint(x: 86, y: 90)); lower.addLine(to: CGPoint(x: 14, y: 90)); lower.closeSubpath()
            if p > 0 { sand.fill(lower, with: blue) }
            if p > 0, p < 0.985 { sand.fill(Path(CGRect(x: 48.6, y: 48, width: 2.8, height: max(0, heap - 48))), with: blue) }
        }
        ctx.stroke(glass, with: .color(.white.opacity(0.8)), lineWidth: 3.4)
        for y in [4.0, 86.0] {
            ctx.fill(Path(roundedRect: CGRect(x: 21, y: y, width: 58, height: 10), cornerRadius: 5, style: .continuous),
                     with: .linearGradient(Gradient(colors: [.white, Color(white: 0.82)]), startPoint: CGPoint(x: 50, y: y), endPoint: CGPoint(x: 50, y: y + 10)))
        }
    }

    private static let bulbs: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 72, y: 13))
        p.addCurve(to: CGPoint(x: 53.5, y: 50), control1: CGPoint(x: 72, y: 34), control2: CGPoint(x: 54.5, y: 40))
        p.addCurve(to: CGPoint(x: 72, y: 87), control1: CGPoint(x: 54.5, y: 60), control2: CGPoint(x: 72, y: 66))
        p.addLine(to: CGPoint(x: 28, y: 87))
        p.addCurve(to: CGPoint(x: 46.5, y: 50), control1: CGPoint(x: 28, y: 66), control2: CGPoint(x: 45.5, y: 60))
        p.addCurve(to: CGPoint(x: 28, y: 13), control1: CGPoint(x: 45.5, y: 40), control2: CGPoint(x: 28, y: 34))
        p.closeSubpath()
        return p
    }()
}
