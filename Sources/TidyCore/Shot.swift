import Foundation

/// A file shot into the Trash: the way the paper ball flies. A plain throw under gravity, so it looks
/// like one: across at a steady pace, up and over a top, and down into the can from above.
/// Points count up from the bottom left, as AppKit does.
public struct Shot: Sendable, Equatable {
    public let from: CGPoint
    public let to: CGPoint
    /// The highest it goes.
    public let top: Double
    /// Seconds in the air.
    public let time: Double
    /// Points a second, every second.
    public let gravity: Double
    /// How far it sinks once it is in, the way a net slows a ball and lets it through. 0: nothing is
    /// there to catch it, and it just keeps falling.
    public let sink: Double
    /// Seconds it takes to sink out of sight.
    public static let sinking = 0.15

    /// `ceiling`: as high as the ball may go and still be seen.
    public init(from: CGPoint, to: CGPoint, ceiling: Double, sink: Double = 0) {
        self.from = from; self.to = to; self.sink = sink
        let across = abs(to.x - from.x), high = max(from.y, to.y)
        // up over the higher end, more for a longer throw; near the top of the screen there is less room
        let lift = 70 + across * 0.26
        top = max(high + 18, min(high + lift, ceiling))
        let rise = top - from.y, fall = top - to.y
        let far = hypot(to.x - from.x, rise + fall)
        time = min(1.15, max(0.72, 0.56 + far / 2600))
        let s = (2 * rise).squareRoot() + (2 * fall).squareRoot()
        gravity = s * s / (time * time)
    }

    /// How fast it leaves the hand.
    public var start: CGVector {
        CGVector(dx: (to.x - from.x) / time, dy: (2 * gravity * (top - from.y)).squareRoot())
    }

    /// Where it is `t` seconds after it was let go.
    public func at(_ t: Double) -> CGPoint {
        if sink > 0, t > time {
            // a thrown ball is past the rim within one frame: caught, it can be seen going in
            let u = min(1, (t - time) / Self.sinking)
            return CGPoint(x: to.x, y: to.y - sink * (0.35 * u + 0.65 * u * u))
        }
        let v = start
        return CGPoint(x: from.x + v.dx * t, y: from.y + v.dy * t - gravity * t * t / 2)
    }

    /// How steeply it comes down on the can, in degrees: 90 is straight down.
    public var entry: Double {
        let v = start
        return atan2(gravity * time - v.dy, abs(v.dx)) * 180 / .pi
    }

    /// The wind-up before it is let go, `u` 0 to 1 over `seconds`: a lean back and down, away from the
    /// can, that comes back through the same spot at exactly the speed the throw starts with.
    public func windUp(_ u: Double, seconds: Double) -> CGPoint {
        let x = min(1, max(0, u)), k = (x * x * x - x * x) * seconds, v = start
        return CGPoint(x: from.x + v.dx * k, y: from.y + v.dy * k)
    }
}

/// Where the Trash is, for something thrown at it.
public struct DockTrash: Sendable, Equatable {
    public enum Side: String, Sendable { case bottom, left, right }

    /// The picture of the can on screen. Nil when it can't be seen (the Dock is hidden, or won't say).
    public let icon: CGRect?
    /// Where the ball goes in. With no can in sight, a spot past the edge of the screen the Dock lives on.
    public let mouth: CGPoint

    /// How far down the can's picture its open top is, the near lip of it, and how wide the opening is,
    /// as shares of the picture. The same on every macOS Tidy runs on.
    public static let open = 0.17, lip = 0.228, width = 0.66

    /// The lip nearest you: the ball is out of sight below this.
    public var lipY: Double? { icon.map { $0.maxY - $0.height * Self.lip } }
    /// How big the ball should be as it drops in, at most.
    public var ballSize: Double { icon.map { $0.width * Self.width * 0.70 } ?? 24 }
    /// How far down the ball goes before the near lip hides all of it.
    public var sink: Double { icon.map { $0.height * (Self.lip - Self.open) + ballSize * 0.56 } ?? 0 }

    /// `item`: the Trash's place in the Dock as the Dock reports it, turned to count from the bottom left.
    /// `tile`: the Dock's icon size. `screen`: the screen the Dock is on.
    public init(item: CGRect?, tile: Double, side: Side, screen: CGRect) {
        let seen = item.map { $0.intersection(screen) } ?? .null
        if let r = item, !seen.isNull, seen.width * seen.height > r.width * r.height * 0.8 {
            // the picture is a square in the middle of the item; a magnified Dock reports a bigger item
            let s = min(min(r.width, r.height), max(tile, min(r.width, r.height) * 0.8))
            let c = CGRect(x: r.midX - s / 2, y: r.midY - s / 2, width: s, height: s)
            icon = c
            mouth = CGPoint(x: c.midX, y: c.maxY - s * Self.open)
            return
        }
        icon = nil
        // out of sight: the ball leaves the screen where the Dock is tucked away
        let out = 40.0
        switch side {
        case .bottom:
            // the Trash is the Dock's last item: right of the middle
            let x = item.map(\.midX) ?? screen.midX + screen.width * 0.3
            mouth = CGPoint(x: min(max(x, screen.minX + 60), screen.maxX - 60), y: screen.minY - out)
        case .left, .right:
            let y = item.map(\.midY) ?? screen.minY + screen.height * 0.2
            mouth = CGPoint(x: side == .left ? screen.minX - out : screen.maxX + out, y: min(max(y, screen.minY + 60), screen.maxY - 120))
        }
    }
}
