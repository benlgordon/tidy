import AppKit
import TidyCore

/// Leaf Blower: start it, sweep the pointer across the Desktop, and the loose files in its way are
/// blown into their folders: pictures into Images, PDFs into Documents. Only what the wind touches
/// moves. Nothing goes to the Trash, and the note at the end has Undo.
///
/// It only watches the pointer. Its layer draws the wind and the icons in flight just above the
/// Desktop and lets every click through; any click, Escape, or a few seconds of stillness ends it.
@MainActor
final class LeafBlower {
    static let shared = LeafBlower()

    private var stage: FlightStage?
    private var monitors: [Any] = []
    private var timer: Timer?
    private var desk = URL(fileURLWithPath: "/")
    /// Where Finder had every Desktop icon when the blower started, and the folders' places since.
    private var icons: [String: CGPoint] = [:]
    /// The files the wind may carry, by name, and the look they have in Finder.
    private var loose: [String: FileItem] = [:]
    private var pictures: [String: NSImage] = [:]
    private var scan: ScanResult?
    /// Caught by the wind, waiting to be put away: the copy sitting over each icon, and the way it was blown.
    private var caught: [(item: FileItem, layer: CALayer, wind: CGVector)] = []
    /// Folders made during this sweep: a picture of each stands in until Finder shows the real one there.
    private var standIns: [String: CALayer] = [:]
    private var sending = false, ending = false
    private var ops: [TidyCore.Operation] = []
    private var moved = 0
    /// In the history from the first gust on, so a quit in the middle never loses the way back.
    private var run: Run?
    private var last: (p: CGPoint, t: TimeInterval)?
    private var velocity = CGVector.zero
    private var lastMove = Date(), began = Date(), lastStreak = 0.0
    private var covered: (at: TimeInterval, yes: Bool) = (0, false)

    var isOn: Bool { stage != nil }
    /// Stillness, and the longest it ever stays on, in seconds.
    static let patience: (still: Double, whole: Double) = (8, 90)
    /// Slower than this (points a second) is the pointer being moved, not wind.
    static let gust: CGFloat = 260

    func toggle() { isOn ? stop() : start() }

    func start() {
        guard !isOn, !sending else { return }
        let model = AppModel.shared
        desk = model.env.desktop
        guard model.isRealDesktop(desk), let screen = NSScreen.screens.first else {
            HUD.shared.show(symbol: "wind", text: "Leaf Blower works on the Desktop", action: "", hold: 3, run: nil)
            return
        }
        guard DesktopFlight.wanted else {
            HUD.shared.show(symbol: "wind", text: "Leaf Blower is off while Reduce Motion is on", action: "", hold: 3, run: nil)
            return
        }
        let s = FlightStage(screen: screen, iconSize: DesktopFlight.finderIconSize())
        stage = s
        let folder = desk
        Task {
            let got = await Task.detached(priority: .userInitiated) { DesktopLayout.icons() }.value
            guard self.stage === s else { return }
            guard case .success(let list) = got else {
                self.close()
                let denied: Bool = { if case .failure(let e) = got { return e.denied }; return false }()
                HUD.shared.show(symbol: "exclamationmark.triangle",
                                text: denied ? "Tidy needs to control Finder to move icons" : "Finder didn\u{2019}t say where the icons are",
                                action: "", hold: 4, run: nil)
                return
            }
            let apps = model.env.appDirs
            let found = await Task.detached(priority: .userInitiated) { () -> ScanResult? in
                var sc = Scanner(appDirs: apps)
                sc.hashDuplicates = false            // only where each file belongs: no reading files through
                return try? sc.scan(folder)
            }.value
            guard self.stage === s else { return }
            guard let found else {
                self.close()
                HUD.shared.show(symbol: "exclamationmark.triangle", text: "Tidy couldn\u{2019}t read the Desktop", action: "", hold: 4, run: nil)
                return
            }
            let frame = CGRect(origin: .zero, size: screen.frame.size)
            self.scan = found
            for ic in list { self.icons[ic.name] = ic.point }
            let items = Blower.carries(found).filter { it in self.icons[it.name].map { frame.contains($0) } ?? false }
            let looks = await DesktopFlight.pictures(for: items, size: s.iconSize)
            guard self.stage === s else { return }
            for it in items {
                self.loose[it.name] = it
                self.pictures[it.name] = looks[it.id] ?? DesktopFlight.icon(it.url)
            }
            guard !self.loose.isEmpty else {
                self.close()
                HUD.shared.show(symbol: "wind", text: "Nothing loose on the Desktop", action: "", hold: 2.5, run: nil)
                return
            }
            self.listen()
            s.show()
            HUD.shared.show(symbol: "wind", text: "Sweep across the Desktop", action: "", hold: 2.5, run: nil)
        }
    }

    private func listen() {
        began = Date(); lastMove = Date(); last = nil; velocity = .zero
        let add = { (mask: NSEvent.EventTypeMask, run: @escaping @MainActor (NSEvent) -> Void) in
            if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { e in MainActor.assumeIsolated { run(e) } }) { self.monitors.append(m) }
            if let m = NSEvent.addLocalMonitorForEvents(matching: mask, handler: { e in MainActor.assumeIsolated { run(e) }; return e }) { self.monitors.append(m) }
        }
        add(.mouseMoved) { [weak self] e in self?.moved(e.timestamp) }
        add([.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in self?.stop() }
        add(.keyDown) { [weak self] e in if e.keyCode == 53 { self?.stop() } }
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if Date().timeIntervalSince(self.lastMove) > Self.patience.still || Date().timeIntervalSince(self.began) > Self.patience.whole { self.stop() }
            }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: the wind

    private func moved(_ t: TimeInterval) {
        guard let s = stage, !ending else { return }
        lastMove = Date()
        let m = NSEvent.mouseLocation
        let p = CGPoint(x: m.x, y: s.height - m.y)           // Finder's: from the top left
        defer { last = (p, t) }
        guard let l = last, t > l.t else { return }
        let dt = CGFloat(t - l.t)
        guard dt < 0.2 else { velocity = .zero; return }
        let k: CGFloat = 0.35
        velocity = CGVector(dx: velocity.dx + ((p.x - l.p.x) / dt - velocity.dx) * k, dy: velocity.dy + ((p.y - l.p.y) / dt - velocity.dy) * k)
        let speed = hypot(velocity.dx, velocity.dy)
        guard speed >= Self.gust else { return }
        // only over the Desktop itself: under a window there's nothing to blow
        if t - covered.at > 0.1 { covered = (t, DesktopFlight.coveredFraction([p]) > 0) }
        guard !covered.yes else { return }
        if t - lastStreak > 0.03 { lastStreak = t; streak(from: p, speed: speed) }
        let reach = s.iconSize * 0.75 + 26
        let wind = CGVector(dx: velocity.dx / speed, dy: velocity.dy / speed)
        for (name, item) in loose {
            guard let at = icons[name], hypot(at.x - p.x, at.y - p.y) <= reach, let img = pictures[name] else { continue }
            // a copy sits exactly over the icon and rises a hair: caught by the wind
            let layer = s.copy(of: img, at: at)
            layer.zPosition = 10
            layer.shadowOpacity = 0.3
            layer.setAffineTransform(CGAffineTransform(scaleX: 1.06, y: 1.06))
            loose[name] = nil
            caught.append((item, layer, wind))
        }
        send()
    }

    /// The caught files really go into their folders, then their copies fly there.
    private func send() {
        guard !sending, !ending, !caught.isEmpty, let s = stage, let scan else { return }
        let batch = caught
        caught = []
        sending = true
        let mover = Mover(root: desk, trasher: AppModel.shared.env.trasher)
        let items = batch.map(\.item)
        Task {
            let r = await Task.detached(priority: .userInitiated) { Blower.putAway(items, scan: scan, mover: mover) }.value
            self.sending = false
            self.ops += r.ops
            self.moved += r.moved
            self.note()
            // stopped while these were on their way: they're in the note all the same
            guard self.stage === s else { self.finish(); return }
            NSWorkspace.shared.noteFileSystemChanged(self.desk.path)
            var into: [String: String] = [:]
            for op in r.ops where op.op == .move {
                if let to = op.to { into[op.from] = URL(fileURLWithPath: to).deletingLastPathComponent().lastPathComponent }
            }
            var k = 0
            for b in batch {
                guard let folder = into[b.item.url.path], let from = self.icons[b.item.name] else {
                    b.layer.removeFromSuperlayer()      // changed since the start: it stays where it was
                    continue
                }
                let to = self.place(of: folder, on: s)
                self.fly(b.layer, from: from, to: to, wind: b.wind, delay: Double(k) * 0.035, folder: folder)
                k += 1
            }
            self.send()
        }
    }

    /// Where a folder is on the Desktop. One that was only just made gets the first free place down the
    /// right side, and its picture stands there until Finder has put the real one in the same spot.
    private func place(of folder: String, on s: FlightStage) -> CGPoint {
        if let p = icons[folder] { return p }
        let screen = NSScreen.screens.first ?? NSScreen.main!
        let f = screen.frame, v = screen.visibleFrame
        // room for the label under the last row, and clear of the menu bar and the Dock
        let bounds = CGRect(x: v.minX - f.minX + 6, y: f.maxY - v.maxY + 6, width: v.width - 12, height: v.height - 12 - 34)
        let pitch = CGSize(width: s.iconSize + 44, height: s.iconSize + 48)
        let p = Blower.slots(edge: .right, near: 0, count: 1, bounds: bounds, pitch: pitch, taken: Array(icons.values)).first
            ?? CGPoint(x: bounds.maxX - pitch.width / 2, y: bounds.minY + pitch.height / 2)
        icons[folder] = p
        let icon = DesktopLayout.Icon(name: folder, point: p)
        let layer = s.copy(of: DesktopFlight.icon(desk.appendingPathComponent(folder, isDirectory: true)), at: p)
        let grow = CASpringAnimation(keyPath: "transform.scale")
        grow.fromValue = 0.4; grow.toValue = 1; grow.damping = 14; grow.stiffness = 260; grow.duration = grow.settlingDuration
        layer.add(grow, forKey: "grow")
        standIns[folder] = layer
        Task {
            // Finder hears about a new folder a moment later
            for wait in [350, 600, 1000] {
                try? await Task.sleep(for: .milliseconds(wait))
                let there = await Task.detached(priority: .userInitiated) { () -> Bool in
                    _ = DesktopLayout.setPositions([icon])
                    guard case .success(let now) = DesktopLayout.icons() else { return false }
                    return now.contains { $0.name == icon.name && abs($0.point.x - icon.point.x) < 4 && abs($0.point.y - icon.point.y) < 4 }
                }.value
                if there { break }
            }
            layer.removeFromSuperlayer()
            if self.standIns[folder] === layer { self.standIns[folder] = nil }
        }
        return p
    }

    /// A caught copy is pushed along by the wind, curls round and drops into its folder.
    private func fly(_ l: CALayer, from: CGPoint, to: CGPoint, wind: CGVector, delay: Double, folder: String) {
        guard let s = stage else { return }
        let d = 0.5 + min(0.25, Double(hypot(to.x - from.x, to.y - from.y)) / 5000)
        let a = s.p(from), b = s.p(to)
        let push = s.iconSize * 2.4
        let path = CGMutablePath()
        path.move(to: a)
        path.addQuadCurve(to: b, control: CGPoint(x: a.x + (b.x - a.x) * 0.25 + wind.dx * push, y: a.y + (b.y - a.y) * 0.25 - wind.dy * push + s.iconSize * 0.7))
        let move = CAKeyframeAnimation(keyPath: "position"); move.path = path; move.calculationMode = .paced
        let turn = CAKeyframeAnimation(keyPath: "transform.rotation.z"); turn.values = [0, 0.45, -0.3, 0]; turn.keyTimes = [0, 0.35, 0.75, 1]
        let shrink = CAKeyframeAnimation(keyPath: "transform.scale"); shrink.values = [1.06, 1, 0.35]; shrink.keyTimes = [0, 0.6, 1]
        let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [1, 1, 0]; fade.keyTimes = [0, 0.88, 1]
        let g = CAAnimationGroup(); g.animations = [move, turn, shrink, fade]; g.duration = d
        g.timingFunction = CAMediaTimingFunction(controlPoints: 0.35, 0.1, 0.6, 1)
        g.beginTime = CACurrentMediaTime() + delay; g.fillMode = .both; g.isRemovedOnCompletion = false
        CATransaction.begin(); CATransaction.setDisableActions(true)
        l.position = b; l.opacity = 0
        CATransaction.commit()
        l.add(g, forKey: "blown")
        DispatchQueue.main.asyncAfter(deadline: .now() + delay + d + 0.05) { l.removeFromSuperlayer() }
    }

    /// One streak of wind leaving the pointer the way it's going.
    private func streak(from p: CGPoint, speed: CGFloat) {
        guard let s = stage else { return }
        let ux = velocity.dx / speed, uy = velocity.dy / speed
        let side = CGFloat.random(in: -22...22), len = CGFloat.random(in: 26...58)
        let start = s.p(CGPoint(x: p.x + ux * 18 - uy * side, y: p.y + uy * 18 + ux * side))
        let reach = CGFloat.random(in: 90...170)
        let end = CGPoint(x: start.x + ux * reach, y: start.y - uy * reach)
        let l = CALayer()
        l.bounds = CGRect(x: 0, y: 0, width: len, height: 2.5)
        l.cornerRadius = 1.25
        l.backgroundColor = NSColor.white.withAlphaComponent(0.75).cgColor
        l.position = end
        l.opacity = 0
        l.setAffineTransform(CGAffineTransform(rotationAngle: atan2(-uy, ux)))
        s.root.addSublayer(l)
        let move = CABasicAnimation(keyPath: "position"); move.fromValue = start; move.toValue = end
        let fade = CAKeyframeAnimation(keyPath: "opacity"); fade.values = [0, 0.8, 0]; fade.keyTimes = [0, 0.25, 1]
        let g = CAAnimationGroup(); g.animations = [move, fade]; g.duration = 0.32
        g.timingFunction = CAMediaTimingFunction(name: .easeOut)
        l.add(g, forKey: "wind")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.36) { l.removeFromSuperlayer() }
    }

    // MARK: the end

    func stop() {
        guard let s = stage, !ending else { return }
        ending = true
        for c in caught { c.layer.removeFromSuperlayer() }
        caught = []
        unlisten()
        // the last copies finish landing before the layer goes
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.85) {
            guard self.stage === s else { return }
            let finished = !self.sending
            self.stage?.close(); self.stage = nil
            // files still on their way finish on their own and call this then
            if finished { self.finish() }
        }
    }

    /// Writes what has been put away so far into the history.
    private func note() {
        guard !ops.isEmpty else { return }
        let title = "Tidied Desktop \u{00B7} \(moved) sorted"
        if var r = run {
            r.ops = ops; r.title = title
            run = r
            AppModel.shared.amend(r)
        } else {
            let r = Run(kind: .cleanup, title: title, root: desk.path, ops: ops)
            run = r
            AppModel.shared.record(r)
        }
    }

    /// Says what was put away, with Undo.
    private func finish() {
        let ops = self.ops, n = moved, was = icons, run = self.run
        close()
        guard n > 0, let run else { return }
        let model = AppModel.shared
        model.refreshSummary(force: true)
        HUD.shared.show(symbol: "wind", text: "\(Fmt.count(n, "file")) into folders", action: "Undo", hold: 8) {
            model.undo(run)
            // and the icons back where they were, once Finder has seen the files return
            let back = ops.compactMap { op -> DesktopLayout.Icon? in
                guard op.op == .move else { return nil }
                let name = URL(fileURLWithPath: op.from).lastPathComponent
                return was[name].map { DesktopLayout.Icon(name: name, point: $0) }
            }
            Task.detached(priority: .userInitiated) {
                try? await Task.sleep(for: .milliseconds(700))
                _ = DesktopLayout.setPositions(back)
            }
        }
    }

    private func unlisten() {
        for m in monitors { NSEvent.removeMonitor(m) }
        monitors = []
        timer?.invalidate(); timer = nil
    }

    /// Everything off and forgotten. Safe to call at any moment.
    private func close() {
        unlisten()
        stage?.close(); stage = nil
        caught = []; icons = [:]; loose = [:]; pictures = [:]; scan = nil; standIns = [:]
        ops = []; moved = 0; run = nil
        last = nil; velocity = .zero; sending = false; ending = false
    }
}
