import AppKit
import simd
import TidyCore
import os

/// The shot, drawn over everything in a layer that lets every click through: copies of the files
/// lift off their icons, crumple into paper balls, and are thrown in an arc into the Dock's Trash,
/// which gives one bounce. Every number is a plain function of time, so any moment can be drawn into
/// a picture off screen (`--preview-swish`).
@MainActor
final class SwishStage: NSObject {
    /// One file: its picture and where its icon is on screen (points from the bottom left).
    struct Page {
        var image: CGImage
        /// The square Finder draws the picture in.
        var icon: CGRect
    }

    struct Setup {
        var pages: [Page]
        var trash: DockTrash
        /// The can as the Dock draws it once something is in it.
        var can: CGImage?
        /// Every screen the shot crosses, main one first.
        var screens: [(frame: CGRect, scale: CGFloat)]
        /// As high as a ball may go.
        var ceiling: CGFloat
        /// Reduce Motion: the copies just fade where they are.
        var still = false
    }

    /// In seconds, from the moment it starts.
    enum T {
        static let lift = 0.16
        static let crumple = (0.07, 0.54)
        static let release = 0.74
        /// How long after one file the next one goes.
        static let next = 0.13
        static let bounce = 0.42
        static let fade = 0.28
    }
    /// Turns a second once it is let go: backspin, like a jump shot.
    static let spin = 1.25
    /// More files than this and the rest go along with these.
    static let most = 5
    /// Where the can stands, as a share of its picture: it grows from there.
    private static let foot = 0.08
    /// How much bigger the ball looks at the top of its flight.
    nonisolated static let near = 1.3

    /// The pictures of every ball, made by many threads while the shot plays. Asked for one that isn't
    /// there yet, it gives the last one before it.
    private final class Pictures: Sendable {
        private let box: OSAllocatedUnfairLock<[[CGImage?]]>
        private let over = OSAllocatedUnfairLock(initialState: false)
        init(_ counts: [Int]) { box = .init(uncheckedState: counts.map { [CGImage?](repeating: nil, count: $0) }) }
        func put(_ b: Int, _ i: Int, _ img: CGImage?) { box.withLockUnchecked { $0[b][i] = img } }
        func get(_ b: Int, _ i: Int) -> (image: CGImage, index: Int)? {
            box.withLockUnchecked { all in
                var k = min(i, all[b].count - 1)
                while k >= 0 { if let img = all[b][k] { return (img, k) }; k -= 1 }
                return nil
            }
        }
        /// Nobody is watching any more: the pictures still to come aren't made.
        func stop() { over.withLock { $0 = true } }
        var stopped: Bool { over.withLock { $0 } }
    }

    /// One crumpling page.
    @MainActor
    final class Ball {
        let shot: Shot
        let delay: Double
        /// The sheet's longer side as Finder shows it, and held up to be crumpled.
        let small: Double, large: Double
        /// How much smaller the ball is by the time it drops in.
        let end: Double
        let painter: PaperPainter
        /// Pixels across one picture of it folding, and of it in the air.
        let foldSide: Int, spinSide: Int
        let unit: Double, scale: CGFloat
        /// Where the sheet's middle is at rest: the picture may sit off the middle of its square.
        let rest: CGPoint

        init(page: Page, painter p: PaperPainter, trash: DockTrash, ceiling: CGFloat, scale: CGFloat, index: Int) {
            painter = p
            self.scale = scale
            delay = Double(index) * T.next
            let w = p.crop.width * page.icon.width, h = p.crop.height * page.icon.height
            rest = CGPoint(x: page.icon.minX + p.crop.midX * page.icon.width, y: page.icon.maxY - p.crop.midY * page.icon.height)
            small = max(w, h)
            large = min(260, max(small * 1.55, 104))
            end = min(1, trash.ballSize / (large * Double(p.paper.ball)))
            shot = Shot(from: rest, to: trash.mouth, ceiling: ceiling, sink: trash.sink)
            unit = large * scale
            foldSide = Int((unit * 1.36).rounded(.up))
            spinSide = Int((unit * SwishStage.near * Double(p.paper.ball) * 1.3).rounded(.up))
        }

        /// How it is held: upright while it folds, then turning away from the can's side as it flies.
        func turn(_ t: Double) -> simd_quatf {
            let way: Double = shot.to.x >= shot.from.x ? 1 : -1
            let since = min(t - T.release, shot.time), wind = T.release - T.crumple.1
            // it starts to turn in the hand, and is turning at full speed when it goes
            let a: Double = since >= 0 ? since : (since > -wind ? { let u = (since + wind) / wind; return (u * u * u - u * u) * wind }() : 0)
            let z = Float(way * a * SwishStage.spin * 2 * .pi)
            return simd_quatf(angle: z, axis: SIMD3(0, 0, 1)) * simd_quatf(angle: z * 0.42, axis: simd_normalize(SIMD3(1, 0.35, 0)))
        }

        /// Pictures: first the sheet folding up, then the ball turning.
        static let foldFrames = 34, spinRate = 60.0
        var frames: Int { Ball.foldFrames + Int((shot.time + T.release - T.crumple.1) * Ball.spinRate) + 2 }

        /// The moment, on its own clock, at which picture `i` is first needed.
        func due(_ i: Int) -> Double {
            if i >= Ball.foldFrames { return T.crumple.1 + Double(i - Ball.foldFrames) / Ball.spinRate }
            var u = 0.0
            while u < 1, SwishStage.squeeze(u) * Double(Ball.foldFrames - 1) < Double(i) - 0.5 { u += 0.02 }
            return T.crumple.0 + u * (T.crumple.1 - T.crumple.0)
        }

        /// The sheet at `t`: which picture, its middle, and how big it is next to the sheet held up.
        func state(_ t: Double) -> (picture: Int, at: CGPoint, scale: Double) {
            if t < T.crumple.1 {
                let u = max(0, (t - T.crumple.0) / (T.crumple.1 - T.crumple.0))
                // quick at first as the hand closes, then the last squeeze
                return (Int((SwishStage.squeeze(u) * Double(Ball.foldFrames - 1)).rounded()), shot.from, (small + (large - small) * SwishStage.ease(t / T.lift)) / large)
            }
            let k = min(frames - 1, Ball.foldFrames + Int(((t - T.crumple.1) * Ball.spinRate).rounded()))
            if t < T.release {
                let wind = T.release - T.crumple.1
                return (k, shot.windUp((t - T.crumple.1) / wind, seconds: wind), 1)
            }
            // in the air it comes towards you, then goes away again, down to the size of the can
            let f = t - T.release, q = min(1, f / shot.time)
            return (k, shot.at(f), (1 + (end - 1) * (0.2 * q + 0.8 * q * q)) * (1 + (SwishStage.near - 1) * sin(.pi * pow(q, 0.8))))
        }

        /// When it drops through the can's open top.
        var lands: Double { delay + T.release + shot.time }
    }

    let setup: Setup
    let balls: [Ball]
    private let pictures: Pictures

    /// One screen's window and the layers in it.
    private final class Pane {
        let frame: CGRect
        let root = CALayer()
        let can = CALayer()
        var clips: [CALayer] = [], sheets: [CALayer] = []
        var window: NSWindow?
        init(frame: CGRect) { self.frame = frame }
    }
    private var panes: [Pane] = []

    /// Reads the files' pictures and folds each sheet, off the main thread.
    static func make(_ setup: Setup) async -> SwishStage {
        let pages = Array(setup.pages.prefix(most))
        let sheets = await Task.detached(priority: .userInitiated) {
            parallel(pages.count) { PaperPainter(image: pages[$0].image, side: 512, seed: UInt64(7 + $0 * 13)) }
        }.value
        return SwishStage(setup, sheets: zip(pages, sheets).compactMap { page, sheet in sheet.map { (page, $0) } })
    }

    nonisolated private static func parallel<R: Sendable>(_ n: Int, _ one: @Sendable (Int) -> R?) -> [R?] {
        var out = [R?](repeating: nil, count: n)
        out.withUnsafeMutableBufferPointer { b in
            nonisolated(unsafe) let slots = b
            DispatchQueue.concurrentPerform(iterations: n) { slots[$0] = one($0) }
        }
        return out
    }

    private init(_ setup: Setup, sheets: [(Page, PaperPainter)]) {
        self.setup = setup
        let scale = setup.screens.map(\.scale).max() ?? 2
        balls = sheets.enumerated().map { i, s in Ball(page: s.0, painter: s.1, trash: setup.trash, ceiling: setup.ceiling, scale: scale, index: i) }
        pictures = Pictures(balls.map(\.frames))
        super.init()
        for s in setup.screens {
            let pane = Pane(frame: s.frame)
            pane.root.frame = CGRect(origin: .zero, size: s.frame.size)
            // the can under the balls: it only shows for its bounce
            pane.can.contents = setup.can
            pane.can.contentsGravity = .resizeAspect
            pane.can.opacity = 0
            if let r = setup.trash.icon {
                // it grows from its foot
                pane.can.bounds = CGRect(origin: .zero, size: r.size)
                pane.can.anchorPoint = CGPoint(x: 0.5, y: Self.foot)
                pane.can.position = CGPoint(x: r.midX - s.frame.minX, y: r.minY + r.height * Self.foot - s.frame.minY)
            }
            pane.root.addSublayer(pane.can)
            for _ in balls {
                let clip = CALayer(), sheet = CALayer()
                clip.frame = pane.root.bounds
                clip.anchorPoint = .zero; clip.position = .zero
                sheet.contentsGravity = .resizeAspect
                sheet.shadowColor = NSColor.black.cgColor
                sheet.shadowOpacity = 0
                clip.addSublayer(sheet)
                pane.root.addSublayer(clip)
                pane.clips.append(clip); pane.sheets.append(sheet)
            }
            panes.append(pane)
        }
    }

    /// Makes the first pictures, then goes on making the rest in the order they are needed. `all`: waits
    /// for every one of them.
    func prepare(all: Bool = false) async {
        struct Job: Sendable { let ball: Int, picture: Int, due: Double, turn: simd_quatf }
        struct Look: Sendable { let painter: PaperPainter, unit: Double, fold: Int, spin: Int }
        let looks = balls.map { Look(painter: $0.painter, unit: $0.unit, fold: $0.foldSide, spin: $0.spinSide) }
        var jobs: [Job] = []
        for (k, b) in balls.enumerated() {
            for i in 0..<(setup.still ? 1 : b.frames) {
                let due = b.due(i)
                jobs.append(Job(ball: k, picture: i, due: i == 0 ? 0 : b.delay + due, turn: i < Ball.foldFrames ? simd_quatf(ix: 0, iy: 0, iz: 0, r: 1) : b.turn(due)))
            }
        }
        jobs.sort { $0.due < $1.due }
        let pictures = pictures, folds = Ball.foldFrames
        let work = { @Sendable (some: [Job]) in
            DispatchQueue.concurrentPerform(iterations: some.count) { n in
                guard !pictures.stopped else { return }
                let j = some[n], l = looks[j.ball]
                let fold = j.picture < folds
                pictures.put(j.ball, j.picture, l.painter.draw(fold ? Double(j.picture) / Double(folds - 1) : 1, turn: j.turn,
                                                               unit: fold ? l.unit : l.unit * SwishStage.near, side: fold ? l.fold : l.spin))
            }
        }
        let first = jobs.filter { $0.due < 0.2 }, rest = Array(jobs[first.count...])
        await Task.detached(priority: .userInitiated) { work(first) }.value
        let later = Task.detached(priority: .userInitiated) { work(rest) }
        if all { await later.value }
    }

    /// Seconds from the start until everything is over.
    var total: Double {
        if setup.still { return T.fade }
        return (balls.map(\.lands).max() ?? 0) + T.bounce + 0.12
    }
    /// When the first ball is in: the note can come.
    var firstIn: Double { setup.still ? T.fade : (balls.map(\.lands).min() ?? 0) }

    // MARK: one moment

    func apply(_ t: Double) {
        // one bounce for each ball that drops in; the can's lip goes up with it
        var k = 0.0
        if setup.trash.icon != nil, !setup.still {
            for b in balls { k = max(k, Self.bounce((t - b.lands) / T.bounce)) }
        }
        let grow = 1 + 0.17 * k
        let lipY = setup.trash.icon.map { r in r.minY + r.height * (Self.foot + (1 - DockTrash.lip - Self.foot) * grow) }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for pane in panes {
            for (i, b) in balls.enumerated() {
                let sheet = pane.sheets[i], clip = pane.clips[i]
                if setup.still {
                    place(sheet, i, 0, b, at: b.rest, scale: b.small / b.large, in: pane)
                    sheet.opacity = Float(1 - Self.ease(t / T.fade))
                    continue
                }
                let local = max(0, t - b.delay)
                let s = b.state(local)
                place(sheet, i, s.picture, b, at: s.at, scale: s.scale, in: pane)
                // lifted off the icon, then gone into the can
                let up = Self.ease(local / T.lift)
                sheet.shadowOpacity = Float(0.34 * up)
                sheet.shadowRadius = 3 + 7 * up
                sheet.shadowOffset = CGSize(width: 0, height: -(2 + 6 * up))
                let after = t - b.lands
                if let lip = lipY {
                    // from here on only what is above the near lip of the can shows
                    let near = after > -0.12
                    clip.masksToBounds = near
                    let y = near ? lip - pane.frame.minY : 0
                    clip.bounds = CGRect(x: 0, y: y, width: pane.frame.width, height: max(0, pane.frame.height - y))
                    clip.position = CGPoint(x: 0, y: y)
                    if near { sheet.shadowOpacity = 0 }
                    sheet.opacity = after > Shot.sinking ? 0 : 1
                } else {
                    sheet.opacity = after >= 0 ? 0 : 1
                }
            }
            pane.can.opacity = k > 0 ? Float(min(1, k * 9)) : 0
            pane.can.transform = CATransform3DMakeScale(1 + 0.10 * k, grow, 1)
        }
        CATransaction.commit()
    }

    /// Shows picture `n` of ball `i`, or the last one before it that is ready.
    private func place(_ l: CALayer, _ i: Int, _ n: Int, _ b: Ball, at p: CGPoint, scale: Double, in pane: Pane) {
        guard let pic = pictures.get(i, n) else { l.contents = nil; return }
        let fold = pic.index < Ball.foldFrames
        let s = Double(fold ? b.foldSide : b.spinSide) / Double(b.scale), k = fold ? scale : scale / Self.near
        l.contents = pic.image
        l.bounds = CGRect(x: 0, y: 0, width: s, height: s)
        l.position = CGPoint(x: p.x - pane.frame.minX, y: p.y - pane.frame.minY)
        l.transform = CATransform3DMakeScale(k, k, 1)
    }

    nonisolated static func ease(_ x: Double) -> Double { let u = min(1, max(0, x)); return u * u * (3 - 2 * u) }
    /// How crumpled, a share `u` of the way through: the hand closes fast, then squeezes.
    nonisolated static func squeeze(_ u: Double) -> Double { let x = min(1, max(0, u)); return 0.82 * (1 - pow(1 - x, 1.7)) + 0.18 * x }
    /// Up and back down once, with a hair of give after.
    nonisolated static func bounce(_ u: Double) -> Double {
        guard u > 0, u < 1 else { return 0 }
        return sin(.pi * pow(u, 0.72)) * pow(1 - u, 0.35)
    }

    // MARK: on screen

    private var began: CFTimeInterval?
    private var link: CADisplayLink?
    private var landed: (() -> Void)?, finished: (() -> Void)?

    /// The copies sit on their icons and wait. Nothing here takes a click.
    func show() {
        apply(0)
        for p in panes {
            let w = NSWindow(contentRect: p.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            w.isOpaque = false
            w.backgroundColor = .clear
            w.hasShadow = false
            w.ignoresMouseEvents = true
            w.isReleasedWhenClosed = false
            // just over the Dock: the ball has to be seen going into the can
            w.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.dockWindow)) + 1)
            w.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            let v = NSView(frame: NSRect(origin: .zero, size: p.frame.size))
            v.wantsLayer = true
            w.contentView = v
            w.setFrame(p.frame, display: false)
            v.layer!.addSublayer(p.root)
            p.window = w
            w.orderFrontRegardless()
        }
    }

    /// Plays from the start. `landed`: the first ball is in. `finished`: everything is gone again.
    func play(landed: @escaping () -> Void, finished: @escaping () -> Void) {
        self.landed = landed; self.finished = finished
        guard let v = panes.first?.window?.contentView else { cancel(); return }
        began = nil
        let l = v.displayLink(target: self, selector: #selector(tick))
        l.add(to: .main, forMode: .common)
        link = l
        // whatever happens to the screens, it never stays up
        DispatchQueue.main.asyncAfter(deadline: .now() + total + 1.5) { [weak self] in self?.cancel() }
    }

    @objc private func tick(_ l: CADisplayLink) {
        let now = l.targetTimestamp
        if began == nil { began = now }
        let t = now - began!
        apply(t)
        if t >= firstIn, let f = landed { landed = nil; f() }
        if t >= total { cancel() }
    }

    /// Takes everything down. Safe to call twice.
    func cancel() {
        link?.invalidate(); link = nil
        pictures.stop()
        for p in panes { p.window?.orderOut(nil); p.window = nil }
        let a = landed, b = finished
        landed = nil; finished = nil
        a?(); b?()
    }

    #if TIDY_DEV
    /// One pane's layers, for drawing off screen.
    func render(in ctx: CGContext, screen i: Int = 0) { panes[i].root.render(in: ctx) }
    #endif
}
