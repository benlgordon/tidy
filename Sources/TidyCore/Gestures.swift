import Foundation

/// A shake: the pointer going back and forth, fast. Fed the pointer's x and the time of each move
/// while a window is dragged, it answers true once, when the drag has turned around enough times
/// in a short enough while. A slow wobble, or one long sweep, is never a shake.
public struct ShakeDetector: Sendable {
    /// How far each swing must travel before turning back counts, in points.
    public var minLeg: Double
    /// All the turns must fall inside this many seconds.
    public var window: Double
    /// How many times the drag must turn around.
    public var turnsNeeded: Int

    private var anchor: Double?
    private var extreme = 0.0
    private var dir = 0
    private var turns: [Double] = []
    private var fired = false

    public init(minLeg: Double = 36, window: Double = 1.1, turnsNeeded: Int = 4) {
        self.minLeg = minLeg; self.window = window; self.turnsNeeded = turnsNeeded
    }

    /// A new drag starts.
    public mutating func reset() { anchor = nil; dir = 0; turns = []; fired = false }

    /// True exactly once per drag, on the move that completes the shake.
    public mutating func feed(x: Double, t: Double) -> Bool {
        guard !fired else { return false }
        guard let a = anchor else { anchor = x; extreme = x; return false }
        if dir == 0 {
            if abs(x - a) >= minLeg { dir = x > a ? 1 : -1; extreme = x }
            return false
        }
        if (x - extreme) * Double(dir) > 0 { extreme = x; return false }
        guard (extreme - x) * Double(dir) >= minLeg else { return false }
        // it turned around
        turns.append(t)
        anchor = extreme; dir = -dir; extreme = x
        turns.removeAll { t - $0 > window }
        if turns.count >= turnsNeeded { fired = true; return true }
        return false
    }
}

/// Leaf Blower: which files the wind may carry, putting them in their folders, and where a folder
/// made along the way sits. Points are Finder's: from the top left of the screen, y going down.
public enum Blower {
    public enum Edge: Sendable, Equatable { case left, right, top, bottom }

    /// The loose files the wind may carry: the ones Tidy has a folder for. An unfinished download
    /// is never moved, and neither is anything else the scan skipped.
    public static func carries(_ scan: ScanResult) -> [FileItem] {
        scan.items.filter {
            $0.category != nil && $0.flag?.kind != .partial
                && $0.url.deletingLastPathComponent().standardizedFileURL.path == scan.root.standardizedFileURL.path
        }
    }

    /// Puts these files in their folders. Nothing is ever trashed, whatever the scan thought of it.
    public static func putAway(_ items: [FileItem], scan: ScanResult, mover: Mover) -> CleanupResult {
        var only = scan
        only.items = items
        var plan = CleanupPlan(scan: only)
        for it in items { plan.decisions[it.id] = .keep }
        return Cleanup.apply(plan, mover: mover)
    }

    /// `count` resting places in a neat line along an edge: the first is the one nearest `near`
    /// (how far along the edge the wind hit), the rest step outward to either side. A place another
    /// icon already has is skipped; a full line starts a second one just inside it.
    public static func slots(edge: Edge, near: Double, count: Int, bounds: CGRect, pitch: CGSize, taken: [CGPoint]) -> [CGPoint] {
        guard count > 0, bounds.width >= pitch.width, bounds.height >= pitch.height else { return [] }
        let vertical = edge == .left || edge == .right      // the line runs down the screen
        let step = vertical ? pitch.height : pitch.width
        let lo = (vertical ? bounds.minY : bounds.minX) + step / 2
        let hi = (vertical ? bounds.maxY : bounds.maxX) - step / 2
        let places = max(1, Int(((hi - lo) / step).rounded(.down)) + 1)
        let depth = vertical ? pitch.width : pitch.height
        let lines = max(1, Int(((vertical ? bounds.width : bounds.height) / depth).rounded(.down)))
        var used = taken
        var out: [CGPoint] = []
        func free(_ p: CGPoint) -> Bool {
            !used.contains { abs($0.x - p.x) < pitch.width * 0.8 && abs($0.y - p.y) < pitch.height * 0.8 }
        }
        for line in 0..<lines {
            let off = depth / 2 + Double(line) * depth
            let across: Double
            switch edge {
            case .left: across = bounds.minX + off
            case .right: across = bounds.maxX - off
            case .top: across = bounds.minY + off
            case .bottom: across = bounds.maxY - off
            }
            let first = min(places - 1, max(0, Int(((near - lo) / step).rounded())))
            // nearest place first, then one further out each side
            var order = [first]
            for k in 1..<max(2, places) {
                if first + k < places { order.append(first + k) }
                if first - k >= 0 { order.append(first - k) }
            }
            for i in order {
                let along = lo + Double(i) * step
                let p = vertical ? CGPoint(x: across, y: along) : CGPoint(x: along, y: across)
                guard free(p) else { continue }
                out.append(p); used.append(p)
                if out.count == count { return out }
            }
        }
        return out
    }
}
