import AppKit
import QuartzCore

/// The vacuum seal, drawn over Finder: copies of the files gather in a clear bag, the air goes out
/// (the bag tightens onto them and they press together), and the packet shrinks into the zip.
///
/// Every number on screen is a plain function of time (`apply`), so any moment can be drawn into a
/// picture off screen (`--preview-seal`) and the show can wait at the tight packet for as long as
/// the real zip takes.
@MainActor
final class SealStage {
    struct Setup {
        /// The screen the show is on, in global points (origin bottom left).
        var screen: CGRect
        /// The Finder window it plays in, dimmed while it runs. nil on the Desktop.
        var area: CGRect?
        /// Where the copies start: on the Desktop, the icons themselves. nil: they appear in place.
        var starts: [CGPoint]?
        /// Middle of the bag.
        var center: CGPoint
        var iconSize: CGFloat
        var images: [NSImage]
        var zip: NSImage
        /// Where the zip's own icon turns up (Desktop). nil: it fades where it is.
        var landing: CGPoint?
        var scale: CGFloat = 2
        /// Drawn to be a file's icon: a little more body, so it reads on a light window too.
        var forIcon = false
        /// The dimmed window's corner radius. nil: this macOS's own.
        var corner: CGFloat?
        /// The whole window, when `area` is a part of it: the dim is round only at the window's own corners.
        var window: CGRect?
        /// How big the real icons at `starts` are. nil: `iconSize`.
        var startSize: CGFloat?
        /// The files sit in a tidy grid this many across (`starts` in reading order, `center` the middle of
        /// them): the bag closes around them where they are and the air pulls them together. nil: they
        /// gather first.
        var gridCols: Int?
        /// The zip's icon keeps that many across, with no places to start from.
        var gridColsForIcon: Int?
        /// The loose bag stays inside this (the part of the window that shows the files). nil: `area`.
        var keepIn: CGRect?
        /// Whether `area` is dimmed. Not when the files themselves go into the zip: nothing is left to dim.
        var dim = true
        /// The air stays in until `airReady()`: the files leave the window at that moment, so the copies
        /// moving off them leave nothing behind.
        var holdAir = false
    }

    /// When the air may go out, on the show's clock (only asked for with `holdAir`).
    private(set) var airAt: Double?
    func airReady() { if airAt == nil { airAt = window == nil ? 0 : CACurrentMediaTime() - began } }
    /// When the air starts out of a bag closed in place. nil: not yet, or not that kind of show.
    private var airStart: Double? { !inPlace ? nil : (setup.holdAir ? airAt.map { max(0.88, $0) } : 0.88) }
    /// When the packet is pulled tight.
    private var tightAt: Double { inPlace ? (airStart ?? .infinity) + 1.17 : T.tight }
    /// How long from now until the packet is tight.
    func untilTight() -> Double { max(0, tightAt - (CACurrentMediaTime() - began)) }

    /// Where the finished zip's own icon is and how big, once known: the bag flies there and becomes it.
    var landing: CGPoint?
    var landSize: CGFloat?

    // the beats, in seconds
    enum T {
        static let scrim = 0.22
        static let gather = (0.10, 0.55)
        static let bag = (0.45, 0.80)
        static let zipper = (0.72, 1.00)
        static let air = (1.00, 1.90)
        static let tight = 2.05          // the earliest the packet can turn into the zip
        static let shrink = 0.30
        static let fly = 0.62            // in a window: the shrink and the trip to the zip's place, as one move
        static let leave = 0.85          // after the shrink starts: the dim lifts
        static let tail = 1.50           // after the shrink starts: all done
    }

    let setup: Setup
    let root = CALayer()
    private let scrim = CAShapeLayer()
    private let packet = CALayer()
    private var icons: [CALayer] = []
    private let bagFill = CAShapeLayer()
    private let sheen = CAShapeLayer()
    private let creases = CAShapeLayer()
    private let bagEdge = CAShapeLayer()
    private let strip = CAShapeLayer()
    private let ridge = CAShapeLayer()
    private let zipIcon = CALayer()

    private let cols: Int, rows: Int
    private let s: CGFloat
    /// How wide or tall the tight packet is, in icon sizes (the zip strip included).
    private var tightExtent: CGFloat { Self.tightExtent(cols: cols, rows: rows) }
    static func tightExtent(cols: Int, rows: Int) -> CGFloat { max(CGFloat(cols) * 0.9 + 0.14, CGFloat(rows) * 0.9 + 0.14 + 0.12) }
    /// The share of the zip's icon that the packet fills.
    static let iconFill: CGFloat = 0.9

    /// Sealing a tidy grid where it sits, and how far apart its outer icons' middles are.
    private var inPlace = false
    private var spanX: CGFloat = 0, spanY: CGFloat = 0

    /// Whether icons with these middles (AppKit's coordinates) sit in a tidy grid: full rows, the last one
    /// filled from the left. Gives their reading order and how many are in a row.
    static func grid(of points: [CGPoint], size: CGFloat) -> (order: [Int], cols: Int)? {
        guard !points.isEmpty, points.count <= most else { return nil }
        func lines(_ v: [CGFloat]) -> [CGFloat] {
            var out: [CGFloat] = []
            for x in v.sorted() where out.last.map({ x - $0 > size * 0.5 }) ?? true { out.append(x) }
            return out
        }
        let xs = lines(points.map(\.x)), ys = Array(lines(points.map(\.y)).reversed())
        guard xs.count <= 4, ys.count <= 4 else { return nil }
        func index(_ v: CGFloat, _ l: [CGFloat]) -> Int { l.enumerated().min { abs($0.element - v) < abs($1.element - v) }!.offset }
        var cell: [Int: Int] = [:]
        for (i, p) in points.enumerated() { cell[index(p.y, ys) * xs.count + index(p.x, xs)] = i }
        // every place up to the last is taken, in order
        guard cell.count == points.count, cell.keys.max() == points.count - 1 else { return nil }
        return ((0..<points.count).map { cell[$0]! }, xs.count)
    }

    private var window: NSWindow?
    private var timer: Timer?
    private var began: CFTimeInterval = 0
    /// When the real zip was ready, on the show's clock. nil: still zipping.
    private(set) var doneAt: Double?
    private var finished: (() -> Void)?

    /// At most nine copies go in the bag; more would only be a smear.
    static let most = 9

    init(_ setup: Setup) {
        var st = setup
        st.images = Array(st.images.prefix(Self.most))
        if let p = st.starts { st.starts = Array(p.prefix(Self.most)) }
        self.setup = st
        landing = st.landing
        let n = max(1, st.images.count)
        cols = st.gridCols ?? st.gridColsForIcon ?? (n == 1 ? 1 : (n <= 4 ? 2 : 3))
        rows = Int((Double(n) / Double(cols)).rounded(.up))
        s = st.iconSize
        if st.gridCols != nil, let p = st.starts, p.count == n {
            inPlace = true
            let xs = p.map(\.x), ys = p.map(\.y)
            spanX = xs.max()! - xs.min()!; spanY = ys.max()! - ys.min()!
        }
        build()
        apply(0)
    }

    /// Icons no bigger than fit the window with room around the bag.
    static func iconSize(fitting area: CGSize, count: Int, wanted: CGFloat) -> CGFloat {
        let n = max(1, min(count, most))
        let cols = n == 1 ? 1 : (n <= 4 ? 2 : 3)
        let rows = Int((Double(n) / Double(cols)).rounded(.up))
        let w = (CGFloat(cols) * 1.5 + 0.9) * wanted, h = (CGFloat(rows) * 1.5 + 1.1) * wanted
        let k = min(1, (area.width - 40) / w, (area.height - 40) / h)
        return max(28, (wanted * k).rounded())
    }

    /// The dim over `r`, round only where a corner of `r` is a corner of the window.
    static func dimPath(_ r: CGRect, window w: CGRect, radius: CGFloat) -> CGPath {
        func at(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1.5 }
        let L = at(r.minX, w.minX), R = at(r.maxX, w.maxX), B = at(r.minY, w.minY), T = at(r.maxY, w.maxY)
        let p = CGMutablePath()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.minY), tangent2End: CGPoint(x: r.maxX, y: r.midY), radius: R && B ? radius : 0)
        p.addArc(tangent1End: CGPoint(x: r.maxX, y: r.maxY), tangent2End: CGPoint(x: r.midX, y: r.maxY), radius: R && T ? radius : 0)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.maxY), tangent2End: CGPoint(x: r.minX, y: r.midY), radius: L && T ? radius : 0)
        p.addArc(tangent1End: CGPoint(x: r.minX, y: r.minY), tangent2End: CGPoint(x: r.midX, y: r.minY), radius: L && B ? radius : 0)
        p.closeSubpath()
        return p
    }

    /// Where the bag forms and how big its copies are, for files whose icons sit at `starts` inside `area`:
    /// where the files are, kept inside the window.
    static func placement(starts: [CGPoint], area: CGRect, wanted: CGFloat) -> (center: CGPoint, size: CGFloat) {
        let n = max(1, min(starts.count, most))
        let size = iconSize(fitting: area.size, count: n, wanted: wanted)
        let cols = n == 1 ? 1 : (n <= 4 ? 2 : 3), rows = Int((Double(n) / Double(cols)).rounded(.up))
        let hw = (CGFloat(cols) * 1.5 / 2 + 0.3) * size + 10, up = (CGFloat(rows) * 1.5 / 2 + 0.3 + 0.45 + 0.1) * size + 10
        let down = (CGFloat(rows) * 1.5 / 2 + 0.3) * size + 10
        let shown = starts.prefix(most)
        let cx = shown.map(\.x).reduce(0, +) / CGFloat(n), cy = shown.map(\.y).reduce(0, +) / CGFloat(n)
        let x = area.width > hw * 2 ? min(max(cx, area.minX + hw), area.maxX - hw) : area.midX
        let y = area.height > up + down ? min(max(cy, area.minY + down), area.maxY - up) : area.midY
        return (CGPoint(x: x.rounded(), y: y.rounded()), size)
    }

    // MARK: layers

    private func local(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x - setup.screen.minX, y: p.y - setup.screen.minY) }

    private func build() {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        root.frame = CGRect(origin: .zero, size: setup.screen.size)
        if setup.dim, let a = setup.area {
            let r = CGRect(origin: local(a.origin), size: a.size)
            // the dim has the window's own corners: rounder since macOS 26
            let cr: CGFloat = setup.corner ?? (ProcessInfo.processInfo.operatingSystemVersion.majorVersion >= 26 ? 26 : 10)
            scrim.path = Self.dimPath(r, window: setup.window.map { CGRect(origin: local($0.origin), size: $0.size) } ?? r, radius: cr)
            scrim.fillColor = NSColor.black.cgColor
            scrim.opacity = 0
            root.addSublayer(scrim)
        }
        packet.position = local(setup.center)
        root.addSublayer(packet)

        bagFill.fillColor = NSColor(white: 1, alpha: 0.09).cgColor
        packet.addSublayer(bagFill)
        for img in setup.images {
            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: s, height: s)
            l.contents = img.layerContents(forContentsScale: setup.scale)
            l.contentsScale = img.recommendedLayerContentsScale(setup.scale)
            l.contentsGravity = .resizeAspect
            l.shadowColor = NSColor.black.cgColor
            l.shadowOpacity = 0.3
            l.shadowRadius = max(3, s * 0.08)
            l.shadowOffset = CGSize(width: 0, height: -max(1.5, s * 0.04))
            packet.addSublayer(l)
            icons.append(l)
        }
        sheen.fillColor = nil
        sheen.strokeColor = NSColor(white: 1, alpha: 0.38).cgColor
        sheen.lineCap = .round
        packet.addSublayer(sheen)
        creases.fillColor = nil
        creases.strokeColor = NSColor(white: 1, alpha: 0.5).cgColor
        creases.lineWidth = max(1, s * 0.012)
        creases.lineCap = .round
        packet.addSublayer(creases)
        bagEdge.fillColor = nil
        bagEdge.strokeColor = NSColor(white: 1, alpha: 0.72).cgColor
        bagEdge.lineWidth = max(1.5, s * 0.02)
        bagEdge.lineJoin = .round
        bagEdge.shadowColor = NSColor.black.cgColor
        bagEdge.shadowOpacity = setup.forIcon ? 0.6 : 0.35
        bagEdge.shadowRadius = setup.forIcon ? s * 0.035 : 6
        bagEdge.shadowOffset = CGSize(width: 0, height: setup.forIcon ? -s * 0.012 : -3)
        packet.addSublayer(bagEdge)
        strip.fillColor = NSColor(white: 1, alpha: 0.2).cgColor
        strip.strokeColor = NSColor(white: 1, alpha: 0.62).cgColor
        strip.lineWidth = max(1, s * 0.012)
        packet.addSublayer(strip)
        ridge.fillColor = nil
        ridge.strokeColor = NSColor(white: 1, alpha: 0.9).cgColor
        ridge.lineWidth = max(1.5, s * 0.02)
        ridge.lineCap = .round
        packet.addSublayer(ridge)

        zipIcon.bounds = CGRect(x: 0, y: 0, width: s, height: s)
        zipIcon.contents = setup.zip.layerContents(forContentsScale: setup.scale)
        zipIcon.contentsScale = setup.zip.recommendedLayerContentsScale(setup.scale)
        zipIcon.contentsGravity = .resizeAspect
        zipIcon.shadowColor = NSColor.black.cgColor
        zipIcon.shadowOpacity = 0.3
        zipIcon.shadowRadius = max(3, s * 0.08)
        zipIcon.shadowOffset = CGSize(width: 0, height: -max(1.5, s * 0.04))
        zipIcon.opacity = 0
        root.addSublayer(zipIcon)
        CATransaction.commit()
    }

    // MARK: the motion

    static func clamp(_ v: Double) -> Double { min(1, max(0, v)) }
    static func ease(_ v: Double) -> Double { let x = clamp(v); return x * x * (3 - 2 * x) }
    static func span(_ t: Double, _ r: (Double, Double)) -> Double { ease((t - r.0) / (r.1 - r.0)) }
    static func mix(_ a: CGFloat, _ b: CGFloat, _ p: Double) -> CGFloat { a + (b - a) * CGFloat(p) }
    /// The air going out: slow at first, then the rest snaps tight, a hair past and back.
    static func draw(_ v: Double) -> Double {
        let x = clamp(v)
        if x < 0.56 { let e = x / 0.56; return 0.4 * (e < 0.5 ? 4 * e * e * e : 1 - pow(-2 * e + 2, 3) / 2) }
        let q = (x - 0.56) / 0.44 - 1, c1 = 1.25
        return 0.4 + 0.6 * (1 + (c1 + 1) * q * q * q + c1 * q * q)
    }
    /// A spring's step response (response, damping fraction), as SwiftUI names them.
    static func spring(_ t: Double, _ resp: Double = 0.36, _ damp: Double = 0.7) -> Double {
        guard t > 0 else { return 0 }
        let w = 2 * Double.pi / resp, wd = w * (1 - damp * damp).squareRoot()
        return 1 - exp(-damp * w * t) * (cos(wd * t) + damp * w / wd * sin(wd * t))
    }

    /// Where copy `i` sits in the bag, from its middle, for a grid with cells this far apart.
    private func slot(_ i: Int, cell: CGFloat) -> CGPoint {
        let n = icons.count
        let row = i / cols, col = i % cols
        let inRow = row == rows - 1 ? n - cols * (rows - 1) : cols
        return CGPoint(x: (CGFloat(col) - CGFloat(inRow - 1) / 2) * cell,
                       y: (CGFloat(rows - 1) / 2 - CGFloat(row)) * cell)
    }

    /// When the packet starts turning into the zip.
    private var shrinkAt: Double? { doneAt.map { max(tightAt, $0) } }

    /// How long the whole show is, once the zip is ready.
    var total: Double? { shrinkAt.map { $0 + T.tail } }

    /// Sets every layer for the moment `t`.
    func apply(_ t: Double) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        // in place the bag closes first, then a slow draw that snaps tight with a hair of overshoot
        let bagR = inPlace ? (0.05, 0.62) : T.bag, zipR = inPlace ? (0.50, 0.88) : T.zipper
        let p = inPlace ? (airStart.map { Self.draw((t - $0) / 1.07) } ?? 0) : Self.span(t, T.air)   // air out: 0 loose, 1 tight
        let u = shrinkAt.map { t - $0 } ?? -1                // time into the shrink
        let gone = u >= 0 ? Self.ease(u / T.shrink) : 0

        let leave = u >= 0 ? Self.ease((u - T.leave) / 0.25) : 0
        // deep enough that the files behind stop competing with the copies in the bag
        scrim.opacity = Float(0.74 * Self.ease(t / T.scrim) * (1 - leave))

        // the copies: to their loose places, then pressed together
        let loose = s * 1.5, tight = s * 0.9
        let cell = Self.mix(loose, tight, p)
        let g = Self.span(t, T.gather)
        for (i, l) in icons.enumerated() {
            let to = slot(i, cell: cell)
            var at = to, k: CGFloat = Self.mix(1, 0.86, p), a = 1.0
            if inPlace, let starts = setup.starts {
                // each copy starts exactly on its file and is pressed in from there
                let from = CGPoint(x: starts[i].x - setup.center.x, y: starts[i].y - setup.center.y), tightAt = slot(i, cell: tight)
                at = CGPoint(x: Self.mix(from.x, tightAt.x, p), y: Self.mix(from.y, tightAt.y, p))
                k = Self.mix((setup.startSize ?? s) / s, 0.86, p)
            } else if let starts = setup.starts, i < starts.count {
                let from = CGPoint(x: starts[i].x - setup.center.x, y: starts[i].y - setup.center.y)
                at = CGPoint(x: Self.mix(from.x, to.x, g), y: Self.mix(from.y, to.y, g))
                // from the real icon's size to the copy's
                k *= Self.mix((setup.startSize ?? s) / s, 1, g) * (1 + 0.06 * CGFloat(sin(Double.pi * g)))
            } else {
                a = Self.ease((t - 0.05) / 0.2)
                k *= Self.mix(0.82, 1, Self.ease((t - 0.05) / 0.25))
            }
            l.position = at
            l.transform = CATransform3DMakeScale(k, k, 1)
            l.opacity = Float(a)
            l.shadowOpacity = Float(0.3 * (1 - min(1, p)) * (inPlace ? Self.ease(t / 0.3) : 1))
        }

        // the bag: down over them, zipped shut, then pulled tight
        let b = Self.span(t, bagR)
        var hw = CGFloat(cols) * cell / 2 + Self.mix(s * 0.30, s * 0.07, p)
        var hh = CGFloat(rows) * cell / 2 + Self.mix(s * 0.30, s * 0.07, p)
        var cellX = cell, cellY = cell
        if inPlace {
            let big = setup.startSize ?? s
            var looseW = spanX / 2 + big * 0.62, looseH = spanY / 2 + big * 0.62
            if let b = setup.keepIn ?? setup.area {
                // never over the toolbar or out of the window, down to hugging the icons
                let c = setup.center, edge = s * 0.05 + 3
                looseW = min(looseW, max(spanX / 2 + big * 0.46, min(c.x - b.minX, b.maxX - c.x) - edge))
                looseH = min(looseH, max(spanY / 2 + big * 0.46, min(b.maxY - c.y - max(6, s * 0.1), c.y - b.minY) - edge))
            }
            hw = Self.mix(looseW, CGFloat(cols) * tight / 2 + s * 0.07, p)
            hh = Self.mix(looseH, CGFloat(rows) * tight / 2 + s * 0.07, p)
            cellX = cols > 1 ? Self.mix(spanX / CGFloat(cols - 1), tight, p) : tight
            cellY = rows > 1 ? Self.mix(spanY / CGFloat(rows - 1), tight, p) : tight
        }
        let drop = inPlace ? 0 : (1 - CGFloat(b)) * s * 0.45   // in place it simply comes into being around them
        let path = bagPath(hw: hw, hh: hh, cellX: cellX, cellY: cellY, p: p).copy(using: [CGAffineTransform(translationX: 0, y: drop)])
        bagFill.path = path
        bagEdge.path = path
        bagFill.opacity = Float(b)
        bagEdge.opacity = Float(b)
        // on screen the plastic has body: what's behind it in the window doesn't read through
        bagFill.fillColor = setup.forIcon ? NSColor(white: 0.62, alpha: 0.34).cgColor : NSColor(white: 0.15 + 0.04 * p, alpha: 1).cgColor

        let sh = CGMutablePath()
        // two short glints of light on the plastic, tucked into the top left corner
        let gx = -hw + s * 0.16, gy = hh - s * 0.14 + drop
        sh.move(to: CGPoint(x: gx, y: gy - s * 0.02)); sh.addLine(to: CGPoint(x: gx + s * 0.20, y: gy - s * 0.02))
        sh.move(to: CGPoint(x: gx, y: gy - s * 0.02)); sh.addLine(to: CGPoint(x: gx, y: gy - s * 0.24))
        sheen.path = sh
        sheen.lineWidth = 2
        sheen.opacity = 0   // glints read as marks on the files at this size; left out

        creases.path = creasePath(hw: hw, hh: hh, cellY: cellY, p: p)
        creases.opacity = Float(0.55 * min(1, p))

        let sy = hh + drop, sH = max(6, s * 0.1)
        strip.path = CGPath(roundedRect: CGRect(x: -hw, y: sy, width: hw * 2, height: sH), cornerWidth: 2, cornerHeight: 2, transform: nil)
        strip.opacity = Float(b)
        let z = Self.span(t, zipR)
        let rp = CGMutablePath()
        rp.move(to: CGPoint(x: -hw + 3, y: sy + sH / 2)); rp.addLine(to: CGPoint(x: -hw + 3 + (hw * 2 - 6) * CGFloat(z), y: sy + sH / 2))
        ridge.path = rp
        ridge.opacity = Float(b * (z > 0 ? 1 : 0))

        // waiting on a big zip: the packet breathes
        var k: CGFloat = 1
        if u < 0, t > tightAt { k = 1 + 0.012 * CGFloat(sin((t - tightAt) * 2 * Double.pi * 1.1)) }
        // or on the files' way out of the window: the closed bag breathes
        if inPlace, airStart == nil, t > 0.88 { k = 1 + 0.006 * CGFloat(sin((t - 0.88) * 2 * Double.pi * 1.1)) }
        // it shrinks to exactly the size it has as the zip's icon, and that icon takes over
        let c = local(setup.center)
        if let land = landing, let size = landSize {
            // one move: the packet shrinks on its way into the zip's own place in the window, and is the zip when it lands
            let fly = u >= 0 ? Self.ease(u / T.fly) : 0, q = local(land)
            k *= Self.mix(1, Self.iconFill / tightExtent * size / s, fly)
            // a small rise on the way when the zip is somewhere else; none when it is right here
            let rise = min(s * 0.3, hypot(q.x - c.x, q.y - c.y) * 0.25)
            packet.position = CGPoint(x: Self.mix(c.x, q.x, fly), y: Self.mix(c.y, q.y, fly) + rise * CGFloat(sin(Double.pi * fly)))
            packet.transform = CATransform3DMakeScale(k, k, 1)
            packet.opacity = Float(u >= 0 ? 1 - Self.ease((u - T.fly) / 0.10) : 1)
            let zk = size / s * (1 + 0.06 * CGFloat(Self.spring(u - T.fly) - Self.spring(u - T.fly - 0.08)))
            zipIcon.position = q
            zipIcon.transform = CATransform3DMakeScale(zk, zk, 1)
            zipIcon.opacity = Float(u >= 0 ? Self.ease((u - T.fly + 0.04) / 0.08) * (1 - Self.ease((u - 1.25) / 0.20)) : 0)
            return
        }
        k *= Self.mix(1, Self.iconFill / tightExtent, gone)
        packet.position = c
        packet.transform = CATransform3DMakeScale(k, k, 1)
        packet.opacity = Float(u >= 0 ? 1 - Self.ease((u - T.shrink) / 0.10) : 1)

        // the zip comes out of it
        if u >= 0 {
            // a small settle as the packet becomes the file
            let zk = 1 + 0.06 * CGFloat(Self.spring(u - T.shrink) - Self.spring(u - T.shrink - 0.08))
            var at = c, a = Self.ease((u - T.shrink + 0.04) / 0.08)
            if let land = landing {
                let m = Self.ease((u - 0.55) / 0.40), q = local(land)
                at = CGPoint(x: Self.mix(c.x, q.x, m), y: Self.mix(c.y, q.y, m))
                a *= 1 - Self.ease((u - 1.25) / 0.20)
            } else {
                a *= 1 - Self.ease((u - 1.0) / 0.25)
            }
            zipIcon.position = at
            zipIcon.transform = CATransform3DMakeScale(zk, zk, 1)
            zipIcon.opacity = Float(a)
        } else {
            zipIcon.position = c
            zipIcon.opacity = 0
        }
    }

    /// The bag's outline: a loose pouch at p = 0; at 1 it hugs the copies, drawn in between the
    /// rows and columns where the air has gone.
    private func bagPath(hw: CGFloat, hh: CGFloat, cellX: CGFloat, cellY: CGFloat, p: Double) -> CGPath {
        let r = Self.mix(s * 0.26, s * 0.14, p)
        let pinch = CGFloat(p) * s * 0.11, sag = CGFloat(1 - min(1, p)) * s * 0.05
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -hw + r, y: hh))
        path.addLine(to: CGPoint(x: hw - r, y: hh))
        path.addQuadCurve(to: CGPoint(x: hw, y: hh - r), control: CGPoint(x: hw, y: hh))
        // right side, going down: out at each row, in between rows
        var side: [CGPoint] = [CGPoint(x: hw, y: hh - r)]
        for row in 0..<rows {
            let yc = (CGFloat(rows - 1) / 2 - CGFloat(row)) * cellY
            side.append(CGPoint(x: hw + sag, y: yc))
            if row < rows - 1 { side.append(CGPoint(x: hw - pinch, y: yc - cellY / 2)) }
        }
        side.append(CGPoint(x: hw, y: -hh + r))
        Self.smooth(path, through: side)
        path.addQuadCurve(to: CGPoint(x: hw - r, y: -hh), control: CGPoint(x: hw, y: -hh))
        // bottom, going left
        var bottom: [CGPoint] = [CGPoint(x: hw - r, y: -hh)]
        for col in stride(from: cols - 1, through: 0, by: -1) {
            let xc = (CGFloat(col) - CGFloat(cols - 1) / 2) * cellX
            bottom.append(CGPoint(x: xc, y: -hh - sag))
            if col > 0 { bottom.append(CGPoint(x: xc - cellX / 2, y: -hh + pinch * 0.8)) }
        }
        bottom.append(CGPoint(x: -hw + r, y: -hh))
        Self.smooth(path, through: bottom)
        path.addQuadCurve(to: CGPoint(x: -hw, y: -hh + r), control: CGPoint(x: -hw, y: -hh))
        // left side, going up
        var left: [CGPoint] = [CGPoint(x: -hw, y: -hh + r)]
        for row in stride(from: rows - 1, through: 0, by: -1) {
            let yc = (CGFloat(rows - 1) / 2 - CGFloat(row)) * cellY
            left.append(CGPoint(x: -hw - sag, y: yc))
            if row > 0 { left.append(CGPoint(x: -hw + pinch, y: yc + cellY / 2)) }
        }
        left.append(CGPoint(x: -hw, y: hh - r))
        Self.smooth(path, through: left)
        path.addQuadCurve(to: CGPoint(x: -hw + r, y: hh), control: CGPoint(x: -hw, y: hh))
        path.closeSubpath()
        return path
    }

    /// Continues `path` (already at the first point) through the rest, as one smooth curve.
    private static func smooth(_ path: CGMutablePath, through pts: [CGPoint]) {
        guard pts.count > 1 else { return }
        for i in 0..<(pts.count - 1) {
            let p0 = pts[max(0, i - 1)], p1 = pts[i], p2 = pts[i + 1], p3 = pts[min(pts.count - 1, i + 2)]
            let c1 = CGPoint(x: p1.x + (p2.x - p0.x) / 6, y: p1.y + (p2.y - p0.y) / 6)
            let c2 = CGPoint(x: p2.x - (p3.x - p1.x) / 6, y: p2.y - (p3.y - p1.y) / 6)
            path.addCurve(to: p2, control1: c1, control2: c2)
        }
    }

    /// Folds in the plastic where it has been pulled in: short lines from each pinch and corner.
    private func creasePath(hw: CGFloat, hh: CGFloat, cellY: CGFloat, p: Double) -> CGPath {
        let cell = cellY
        let path = CGMutablePath()
        let pinch = CGFloat(p) * s * 0.11, len = s * 0.3 * CGFloat(p)
        if rows > 1 {
            for row in 0..<(rows - 1) {
                let y = (CGFloat(rows - 1) / 2 - CGFloat(row)) * cell - cell / 2
                for sign in [CGFloat(-1), 1] {
                    let x = sign * (hw - pinch)
                    path.move(to: CGPoint(x: x - sign * 2, y: y))
                    path.addLine(to: CGPoint(x: x - sign * len, y: y + s * 0.05))
                    path.move(to: CGPoint(x: x - sign * 2, y: y))
                    path.addLine(to: CGPoint(x: x - sign * len * 0.7, y: y - s * 0.07))
                }
            }
        }
        for sx in [CGFloat(-1), 1] {
            for sy in [CGFloat(-1), 1] {
                let c = CGPoint(x: sx * (hw - s * 0.1), y: sy * (hh - s * 0.1))
                path.move(to: c)
                // short at the corners, so one big file isn't crossed out
                let cl = min(len * 0.9, s * 0.16)
                path.addLine(to: CGPoint(x: c.x - sx * cl, y: c.y - sy * cl))
            }
        }
        return path
    }

    // MARK: the zip's icon

    /// The sealed packet as a picture: the zip's own icon in Finder, and what the show ends on.
    static func bagIcon(images: [NSImage], cols across: Int? = nil, side: CGFloat = 512) -> NSImage {
        let n = max(1, min(images.count, most))
        let cols = across ?? (n == 1 ? 1 : (n <= 4 ? 2 : 3))
        let rows = Int((Double(n) / Double(cols)).rounded(.up))
        let s = side * iconFill / tightExtent(cols: cols, rows: rows)
        // the strip sits above the bag: the whole packet is centred, not the bag alone
        let setup = Setup(screen: CGRect(x: 0, y: 0, width: side, height: side), area: nil, starts: nil,
                          center: CGPoint(x: side / 2, y: side / 2 - s * 0.05), iconSize: s, images: images, zip: NSImage(size: NSSize(width: 1, height: 1)),
                          landing: nil, scale: 2, forIcon: true, gridColsForIcon: across)
        let stage = SealStage(setup)
        stage.apply(T.air.1 + 0.01)
        let px = Int(side)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: px, pixelsHigh: px, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                                   isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        if let ctx = NSGraphicsContext(bitmapImageRep: rep)?.cgContext { stage.root.render(in: ctx) }
        let img = NSImage(size: NSSize(width: side, height: side))
        img.addRepresentation(rep)
        return img
    }

    // MARK: on screen

    /// Shows it on its screen and plays. `finished` runs once it has all gone.
    func play(below: Bool, finished: @escaping () -> Void) {
        let w = NSWindow(contentRect: setup.screen, styleMask: [.borderless], backing: .buffered, defer: false)
        w.isOpaque = false
        w.backgroundColor = .clear
        w.hasShadow = false
        w.ignoresMouseEvents = true
        w.isReleasedWhenClosed = false
        // on the Desktop it sits just over the icons, under every window; in a window, over it
        w.level = below ? NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1) : .floating
        w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenNone]
        let v = NSView(frame: NSRect(origin: .zero, size: setup.screen.size))
        v.wantsLayer = true
        w.contentView = v
        w.setFrame(setup.screen, display: false)
        v.layer!.addSublayer(root)
        window = w
        self.finished = finished
        began = CACurrentMediaTime()
        w.orderFrontRegardless()
        let tm = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(tm, forMode: .common)
        timer = tm
    }

    /// The real zip is ready: the packet may turn into it.
    func zipReady() {
        if doneAt == nil { doneAt = CACurrentMediaTime() - began }
    }

    /// Stops at once (the zip failed).
    func cancel() {
        timer?.invalidate(); timer = nil
        window?.orderOut(nil); window = nil
        finished = nil
    }

    private func tick() {
        let t = CACurrentMediaTime() - began
        apply(t)
        if let end = total, t >= end {
            timer?.invalidate(); timer = nil
            window?.orderOut(nil); window = nil
            let f = finished; finished = nil
            f?()
        }
    }

    // MARK: pictures, off screen

    #if TIDY_DEV
    /// The show alone, frame by frame on a clear ground, for a film of it: TIDY_SEAL_FILM is
    /// "width,height,fps,areaX,areaY,areaW,areaH,startSize,landX,landY,landSize" (points, from the
    /// bottom left), TIDY_SEAL_STARTS the icons' middles ("x,y;x,y") and TIDY_SEAL_IMAGES the pictures to
    /// seal, comma separated. The dim is left to the film. Also writes icon.png and prints the bag's middle.
    static func film(to out: URL, spec: String, pictures: String) {
        let n = spec.split(separator: ",").compactMap { Double($0) }.map { CGFloat($0) }
        guard n.count == 11 else { print("bad TIDY_SEAL_FILM"); exit(1) }
        let images = pictures.split(separator: ",").compactMap { NSImage(contentsOfFile: String($0)) }
        let size = CGSize(width: n[0], height: n[1]), fps = Double(n[2])
        let starts = (ProcessInfo.processInfo.environment["TIDY_SEAL_STARTS"] ?? "").split(separator: ";").map { $0.split(separator: ",").compactMap { Double($0) } }
            .filter { $0.count == 2 }.map { CGPoint(x: $0[0], y: $0[1]) }
        guard let g = grid(of: starts, size: n[7]), starts.count == images.count else { print("not a grid"); exit(1) }
        let bag = bagIcon(images: images, cols: g.cols)
        if let png = (bag.representations.first as? NSBitmapImageRep)?.representation(using: .png, properties: [:]) {
            try? png.write(to: out.appendingPathComponent("icon.png"))
        }
        let xs = starts.map(\.x), ys = starts.map(\.y)
        let place = (center: CGPoint(x: (xs.min()! + xs.max()!) / 2, y: (ys.min()! + ys.max()!) / 2), size: n[7])
        let setup = Setup(screen: CGRect(origin: .zero, size: size), area: nil, starts: g.order.map { starts[$0] },
                          center: place.center, iconSize: place.size, images: g.order.map { images[$0] }, zip: bag, landing: CGPoint(x: n[8], y: n[9]),
                          startSize: n[7], gridCols: g.cols, keepIn: CGRect(x: n[3], y: n[4], width: n[5], height: n[6]), holdAir: true)
        let stage = SealStage(setup)
        stage.landSize = n[10]
        stage.airReady()
        stage.doneAt = T.tight
        print("center \(place.center) size \(place.size)")
        let total = stage.total ?? 0
        var k = 0
        while Double(k) / fps <= total + 0.001 {
            stage.apply(Double(k) / fps)
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
            ctx.scaleBy(x: 2, y: 2)
            stage.root.render(in: ctx)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(String(format: "f%04d.png", k)))
            k += 1
        }
        print("frames \(k) total \(total)")
        exit(0)
    }

    /// Draws a made-up Finder window and the seal at a run of moments, one PNG each, and quits.
    static func preview(to out: URL, count: Int) {
        let size = CGSize(width: 900, height: 640)
        let area = CGRect(x: 70, y: 60, width: 760, height: 520)
        let kinds = ["public.folder", "com.adobe.pdf", "public.png", "public.comma-separated-values-text", "public.plain-text", "public.folder",
                     "public.jpeg", "public.mp3", "public.html"]
        let images = kinds.prefix(max(1, count)).map { NSWorkspace.shared.icon(for: UTTypeBox.type($0)) }
        let zip = bagIcon(images: Array(images))
        if let png = (zip.representations.first as? NSBitmapImageRep)?.representation(using: .png, properties: [:]) {
            try? png.write(to: out.appendingPathComponent("icon.png"))
        }
        let want = iconSize(fitting: CGSize(width: area.width, height: area.height - 52), count: images.count, wanted: 88)
        let setup = Setup(screen: CGRect(origin: .zero, size: size), area: area, starts: nil,
                          center: CGPoint(x: area.midX, y: area.midY - 26), iconSize: want, images: Array(images), zip: zip, landing: nil)
        let times: [(Double, Double?)] = [(0.30, nil), (0.62, nil), (0.90, nil), (1.30, nil), (1.60, nil), (2.00, nil),
                                          (2.50, nil), (2.17, 2.05), (2.32, 2.05), (2.60, 2.05), (3.00, 2.05), (3.30, 2.05)]
        for (i, (t, done)) in times.enumerated() {
            let stage = SealStage(setup)
            stage.doneAt = done
            stage.apply(t)
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
            ctx.scaleBy(x: 2, y: 2)
            // a wallpaper and a dark Finder window with its own icons, to judge it against
            ctx.setFillColor(NSColor(red: 0.09, green: 0.15, blue: 0.33, alpha: 1).cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            ctx.addPath(CGPath(roundedRect: area, cornerWidth: 12, cornerHeight: 12, transform: nil))
            ctx.setFillColor(NSColor(white: 0.12, alpha: 1).cgColor)
            ctx.fillPath()
            for (k, img) in images.enumerated() {
                let r = CGRect(x: area.minX + 40 + CGFloat(k % 5) * 130, y: area.maxY - 150 - CGFloat(k / 5) * 130, width: 64, height: 64)
                if let cg = img.cgImage(forProposedRect: nil, context: nil, hints: nil) { ctx.draw(cg, in: r) }
            }
            stage.root.render(in: ctx)
            let name = String(format: "%02d-%.2f%@.png", i, t, done == nil ? "" : "-done")
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(name))
        }
        print("saved \(out.path)")
        exit(0)
    }
    #endif
}

import UniformTypeIdentifiers

enum UTTypeBox {
    static func type(_ id: String) -> UTType { UTType(id) ?? .data }
}
