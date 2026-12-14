import AppKit

/// Everything the magnet draws: the charm hanging from the pointer and swinging with it, files
/// trembling and flying in along a trail of sparks, the stack clinging under its poles, and the
/// ways it all leaves. Nothing here knows about Finder or files; it is moved by `step`, a moment
/// at a time, so the same show can be drawn off screen (`--preview-magnet`).
@MainActor
final class MagnetScene {
    /// Add this to a layer the size of a screen. Its own coordinates are the screen's (global points).
    let root = CALayer()

    static let charmHeight: CGFloat = 56
    static let thumb: CGFloat = 46
    /// The ring sits just under the arrow's tip, so the tip still shows what you point at.
    static let hang = CGPoint(x: 7, y: -12)

    struct Item {
        var image: CGImage?
        /// Where its icon is on screen; nil: it isn't showing, and only joins the count.
        var from: CGRect?
    }

    private let rig = CALayer(), swing = CALayer()
    private let charm = CALayer(), lit = CALayer(), stack = CALayer()
    private let badge = CALayer(), badgeText = CATextLayer()
    private let scale: CGFloat

    private(set) var pos = CGPoint.zero
    private var angle: CGFloat = 0, spin: CGFloat = 0
    private var pulse: CGFloat = 1, pulseV: CGFloat = 0
    private var size: CGFloat = 1, sizeV: CGFloat = 0
    private var glow: CGFloat = 0, glowTo: CGFloat = 0
    private var vx: CGFloat = 0
    private var last: Double?
    private var seed: UInt64 = 0x2545F4914F6CDD1D

    private enum Way { case into, out(to: CGPoint), back }
    private final class Flier {
        let layer = CALayer()
        var image: CGImage?
        var home: CGPoint, homeSize: CGFloat
        var from: CGPoint, fromSize: CGFloat
        var start: Double
        var bend: CGFloat
        var way: Way
        var sparked = 0.0
        init(image: CGImage?, home: CGPoint, homeSize: CGFloat, start: Double, bend: CGFloat, way: Way) {
            self.image = image; self.home = home; self.homeSize = homeSize
            self.from = home; self.fromSize = homeSize
            self.start = start; self.bend = bend; self.way = way
        }
    }
    private var fliers: [Flier] = []
    /// What clings to the magnet now, the touched file first.
    private var clinging: [(layer: CALayer, image: CGImage?, home: CGPoint?, homeSize: CGFloat)] = []
    private var count = 0, total = 0

    private struct Spark { let layer: CALayer; let born: Double; let life: Double; var p: CGPoint; let v: CGPoint; let big: CGFloat }
    private var sparks: [Spark] = []
    private static var sparkImage: CGImage?

    private var leaving: (from: CGPoint, to: CGPoint, start: Double)?
    private var shake: Double?
    /// It has gone back up: nothing left to draw.
    private(set) var finished = false
    /// Nothing is in the air: every file has arrived, or gone where it was sent.
    var settled: Bool { fliers.isEmpty }

    init(frame: CGRect, scale: CGFloat, start: CGPoint) {
        self.scale = scale
        root.frame = CGRect(origin: .zero, size: frame.size)
        root.bounds = frame
        let h = Self.charmHeight, pad = MagnetArt.pad(height: h)
        let box = CGSize(width: h * MagnetArt.aspect + 2 * pad, height: h + 2 * pad)
        let hook = CGPoint(x: (pad + MagnetArt.hook.x * h) / box.width, y: (pad + MagnetArt.hook.y * h) / box.height)
        for (l, on) in [(charm, false), (lit, true)] {
            l.bounds = CGRect(origin: .zero, size: box)
            l.anchorPoint = hook
            l.contents = MagnetArt.image(height: h, scale: max(2, scale), lit: on)
            l.contentsScale = max(2, scale)
        }
        lit.opacity = 0
        charm.shadowColor = NSColor.black.cgColor
        charm.shadowOpacity = 0.38
        charm.shadowRadius = 5
        charm.shadowOffset = CGSize(width: 0, height: -3)
        // the files hang under the poles, tucked a little behind them
        stack.position = CGPoint(x: 0, y: -(MagnetArt.hook.y - 0.035) * h - Self.thumb / 2 + 7)
        badge.backgroundColor = MagnetArt.stone.cgColor
        badge.cornerRadius = 10
        badge.borderColor = NSColor(white: 1, alpha: 0.9).cgColor
        badge.borderWidth = 1.5
        badge.shadowColor = NSColor.black.cgColor
        badge.shadowOpacity = 0.3
        badge.shadowRadius = 2
        badge.shadowOffset = CGSize(width: 0, height: -1)
        badge.isHidden = true
        badgeText.font = NSFont.systemFont(ofSize: 11.5, weight: .bold)
        badgeText.fontSize = 11.5
        badgeText.alignmentMode = .center
        badgeText.foregroundColor = NSColor.white.cgColor
        badgeText.contentsScale = max(2, scale)
        badge.addSublayer(badgeText)
        swing.addSublayer(stack)
        swing.addSublayer(charm)
        swing.addSublayer(lit)
        swing.addSublayer(badge)
        rig.addSublayer(swing)
        root.addSublayer(rig)
        pos = start
        size = 0.55
        rig.position = pos
    }

    // MARK: what happens to it

    /// The files fly in, the nearest first. `total` counts the ones that aren't showing too.
    func gather(_ items: [Item], total: Int, now: Double) {
        self.total = total
        glowTo = 1
        var k = 0
        for it in items {
            guard let f = it.from else { continue }
            let fl = Flier(image: it.image, home: CGPoint(x: f.midX, y: f.midY), homeSize: max(f.width, f.height),
                           start: now + min(0.5, Double(k) * 0.045), bend: (k % 2 == 0 ? 1 : -1) * (18 + CGFloat(k % 3) * 9), way: .into)
            setUp(fl)
            fliers.append(fl)
            k += 1
        }
        // one that isn't on screen (the list is scrolled, or it's a list at all) is simply there
        if k == 0, let first = items.first { cling(image: first.image, home: nil, homeSize: Self.thumb) }
    }

    /// The stack lets go and drops into what was clicked.
    func drop(at point: CGPoint, now: Double) {
        release(.out(to: point), now: now)
    }

    /// Every file goes back to where it was lifted from.
    func giveBack(now: Double) {
        release(.back, now: now)
    }

    private func release(_ way: Way, now: Double) {
        glowTo = 0
        let at = stackPoint()
        for (i, c) in clinging.enumerated() {
            let fl = Flier(image: c.image, home: c.home ?? at, homeSize: c.homeSize, start: now + Double(i) * 0.04,
                           bend: (i % 2 == 0 ? 1 : -1) * 14, way: way)
            fl.from = at
            fl.fromSize = Self.thumb
            if case .back = way, c.home == nil { fl.way = .out(to: at) }
            setUp(fl)
            fl.layer.position = at
            fl.layer.bounds = CGRect(x: 0, y: 0, width: Self.thumb, height: Self.thumb)
            fliers.append(fl)
            c.layer.removeFromSuperlayer()
        }
        clinging = []
        count = 0; total = 0
        badge.isHidden = true
    }

    /// Back up to the notch.
    func leave(to point: CGPoint, now: Double) {
        guard leaving == nil else { return }
        glowTo = 0
        leaving = (pos, point, now)
    }

    /// That can't be picked up, or dropped there.
    func nope(now: Double) { shake = now }

    // MARK: a moment

    func step(now: Double, mouse: CGPoint) {
        let dt = CGFloat(min(1.0 / 30, max(1.0 / 240, now - (last ?? now - 1.0 / 60))))
        last = now
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }

        let before = pos
        var fade: CGFloat = 1
        if let l = leaving {
            let u = CGFloat(min(1, (now - l.start) / 0.46)), e = u * u * (3 - 2 * u)
            pos = CGPoint(x: l.from.x + (l.to.x - l.from.x) * e, y: l.from.y + (l.to.y - l.from.y) * e)
            size = 1 - 0.45 * e
            fade = u < 0.72 ? 1 : max(0, 1 - (u - 0.72) / 0.28)
            if u >= 1, fliers.isEmpty { finished = true }
        } else {
            let want = CGPoint(x: mouse.x + Self.hang.x, y: mouse.y + Self.hang.y)
            let k = 1 - exp(-dt * 26)
            pos = CGPoint(x: pos.x + (want.x - pos.x) * k, y: pos.y + (want.y - pos.y) * k)
            sizeV += ((1 - size) * 260 - sizeV * 22) * dt
            size += sizeV * dt
        }
        // it hangs by its ring: moving it swings the body the other way, and it settles like a weight
        vx += ((pos.x - before.x) / dt - vx) * min(1, dt * 14)
        var lean = max(-0.75, min(0.75, -vx / 1500))
        if let s = shake {
            let u = now - s
            if u < 0.42 { lean += CGFloat(sin(u * 46)) * 0.24 * CGFloat(1 - u / 0.42) } else { shake = nil }
        }
        spin += ((lean - angle) * 150 - spin * 11) * dt
        angle += spin * dt
        pulseV += ((1 - pulse) * 340 - pulseV * 17) * dt
        pulse += pulseV * dt
        glow += (glowTo - glow) * min(1, dt * 9)

        rig.position = pos
        rig.opacity = Float(fade)
        swing.transform = CATransform3DScale(CATransform3DMakeRotation(angle, 0, 0, 1), size * pulse, size * pulse, 1)
        lit.opacity = Float(glow)

        fly(now)
        twinkle(now, dt)
    }

    /// Where the stack's middle is on screen right now.
    private func stackPoint() -> CGPoint {
        let s = stack.position, k = size * pulse
        let c = cos(angle), n = sin(angle)
        return CGPoint(x: pos.x + (s.x * c - s.y * n) * k, y: pos.y + (s.x * n + s.y * c) * k)
    }

    private func setUp(_ fl: Flier) {
        let l = fl.layer
        l.bounds = CGRect(x: 0, y: 0, width: fl.homeSize, height: fl.homeSize)
        l.position = fl.home
        l.contents = fl.image
        l.contentsGravity = .resizeAspect
        l.contentsScale = max(2, scale)
        l.shadowColor = NSColor.black.cgColor
        l.shadowOpacity = 0.32
        l.shadowRadius = 5
        l.shadowOffset = CGSize(width: 0, height: -3)
        l.zPosition = -1
        root.addSublayer(l)
    }

    private func fly(_ now: Double) {
        let tremble = 0.20, flight = 0.36
        var kept: [Flier] = []
        for fl in fliers {
            let t = now - fl.start
            var done = false
            switch fl.way {
            case .into:
                if t < 0 { kept.append(fl); continue }
                if t < tremble {
                    // it feels the pull before it gives way
                    let a = CGFloat(t / tremble) * 2.2
                    fl.layer.position = CGPoint(x: fl.home.x + CGFloat(sin(t * 95)) * a, y: fl.home.y + CGFloat(cos(t * 71)) * a)
                    fl.layer.transform = CATransform3DMakeRotation(CGFloat(sin(t * 60)) * 0.04, 0, 0, 1)
                } else {
                    let u = CGFloat(min(1, (t - tremble) / flight)), e = pow(u, 2.3)
                    let to = stackPoint()
                    let d = CGPoint(x: to.x - fl.home.x, y: to.y - fl.home.y), len = max(1, hypot(d.x, d.y))
                    let arc = sin(.pi * u) * fl.bend * min(1, len / 260)
                    fl.layer.position = CGPoint(x: fl.home.x + d.x * e - d.y / len * arc, y: fl.home.y + d.y * e + d.x / len * arc)
                    let s = fl.homeSize + (Self.thumb - fl.homeSize) * e
                    fl.layer.bounds = CGRect(x: 0, y: 0, width: s, height: s)
                    fl.layer.transform = CATransform3DMakeRotation(e * (fl.bend > 0 ? 0.3 : -0.3), 0, 0, 1)
                    fl.layer.zPosition = 2
                    if now - fl.sparked > 0.024, u > 0.04 {
                        fl.sparked = now
                        spark(at: fl.layer.position, now: now, spread: 10, big: 0.8 + rand() * 0.5)
                    }
                    if u >= 1 {
                        done = true
                        fl.layer.removeFromSuperlayer()
                        cling(image: fl.image, home: fl.home, homeSize: fl.homeSize)
                        // the click of it landing
                        pulseV += 2.6
                        spin += fl.bend > 0 ? 1.3 : -1.3
                        for _ in 0..<5 { spark(at: to, now: now, spread: 60, big: 1 + rand() * 0.6) }
                    }
                }
            case .out(let to):
                if t < 0 { kept.append(fl); continue }
                let u = CGFloat(min(1, t / 0.30)), e = u * u
                fl.layer.position = CGPoint(x: fl.from.x + (to.x - fl.from.x) * e, y: fl.from.y + (to.y - fl.from.y) * e)
                let s = fl.fromSize * (1 - 0.62 * e)
                fl.layer.bounds = CGRect(x: 0, y: 0, width: s, height: s)
                fl.layer.opacity = Float(u < 0.6 ? 1 : 1 - (u - 0.6) / 0.4)
                if u >= 1 { done = true; fl.layer.removeFromSuperlayer() }
            case .back:
                if t < 0 { kept.append(fl); continue }
                let u = CGFloat(min(1, t / 0.34)), e = 1 - pow(1 - u, 3)
                fl.layer.position = CGPoint(x: fl.from.x + (fl.home.x - fl.from.x) * e, y: fl.from.y + (fl.home.y - fl.from.y) * e)
                let s = fl.fromSize + (fl.homeSize - fl.fromSize) * e
                fl.layer.bounds = CGRect(x: 0, y: 0, width: s, height: s)
                fl.layer.opacity = Float(u < 0.7 ? 1 : 1 - (u - 0.7) / 0.3)
                if u >= 1 { done = true; fl.layer.removeFromSuperlayer() }
            }
            if !done { kept.append(fl) }
        }
        let was = fliers.count
        fliers = kept
        // the last one in: the count is whole, the ones off screen included
        if was > 0, fliers.isEmpty, total > count, !clinging.isEmpty { count = total; showCount() }
    }

    /// A file takes its place under the poles. Five show; the rest are in the number.
    private func cling(image: CGImage?, home: CGPoint?, homeSize: CGFloat) {
        let i = clinging.count
        let l = CALayer()
        l.bounds = CGRect(x: 0, y: 0, width: Self.thumb, height: Self.thumb)
        l.contents = image
        l.contentsGravity = .resizeAspect
        l.contentsScale = max(2, scale)
        l.shadowColor = NSColor.black.cgColor
        l.shadowOpacity = 0.3
        l.shadowRadius = 3
        l.shadowOffset = CGSize(width: 0, height: -1.5)
        let turn: [CGFloat] = [0, -8, 7, -14, 13], dx: [CGFloat] = [0, -6, 6, -11, 11], dy: [CGFloat] = [0, -2, -2, -5, -5]
        let k = min(i, 4)
        l.position = CGPoint(x: dx[k], y: dy[k])
        l.transform = CATransform3DMakeRotation(turn[k] * .pi / 180, 0, 0, 1)
        l.zPosition = CGFloat(-i)
        l.isHidden = i > 4
        stack.addSublayer(l)
        clinging.append((l, image, home, homeSize))
        count += 1
        showCount()
    }

    private func showCount() {
        guard count > 1 else { badge.isHidden = true; return }
        let text = "\(count)"
        let w = max(20, ceil((text as NSString).size(withAttributes: [.font: NSFont.systemFont(ofSize: 11.5, weight: .bold)]).width) + 12)
        badge.bounds = CGRect(x: 0, y: 0, width: w, height: 20)
        badge.position = CGPoint(x: stack.position.x + Self.thumb / 2 + 3, y: stack.position.y + Self.thumb / 2 - 5)
        badgeText.string = text
        badgeText.frame = CGRect(x: 0, y: 2.5, width: w, height: 15)
        badge.isHidden = false
    }

    // MARK: sparks

    private func rand() -> CGFloat {
        seed = seed &* 6364136223846793005 &+ 1442695040888963407
        return CGFloat((seed >> 33) % 10_000) / 10_000
    }

    private func spark(at p: CGPoint, now: Double, spread: CGFloat, big: CGFloat) {
        guard sparks.count < 160 else { return }
        if Self.sparkImage == nil { Self.sparkImage = Self.drawSpark() }
        let l = CALayer()
        l.bounds = CGRect(x: 0, y: 0, width: 12, height: 12)
        l.contents = Self.sparkImage
        l.contentsScale = 3
        l.zPosition = 3
        let a = rand() * 2 * .pi, r = rand() * spread
        let at = CGPoint(x: p.x + (rand() - 0.5) * 8, y: p.y + (rand() - 0.5) * 8)
        l.position = at
        root.addSublayer(l)
        sparks.append(Spark(layer: l, born: now, life: 0.34 + Double(rand()) * 0.26, p: at, v: CGPoint(x: cos(a) * r, y: sin(a) * r + 6), big: big))
    }

    private func twinkle(_ now: Double, _ dt: CGFloat) {
        var kept: [Spark] = []
        for var s in sparks {
            let u = CGFloat((now - s.born) / s.life)
            if u >= 1 { s.layer.removeFromSuperlayer(); continue }
            s.p = CGPoint(x: s.p.x + s.v.x * dt, y: s.p.y + s.v.y * dt)
            s.layer.position = s.p
            s.layer.opacity = Float(1 - u * u)
            let k = s.big * (0.45 + 0.75 * sin(.pi * min(1, u * 1.4)))
            s.layer.transform = CATransform3DScale(CATransform3DMakeRotation(u * 1.2, 0, 0, 1), k, k, 1)
            kept.append(s)
        }
        sparks = kept
    }

    /// A four-pointed glint: white at its heart, the stone's blue at its tips.
    private static func drawSpark() -> CGImage? {
        let n = 36
        guard let ctx = CGContext(data: nil, width: n, height: n, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let c = CGFloat(n) / 2
        func star(_ reach: CGFloat, _ waist: CGFloat) -> CGPath {
            let p = CGMutablePath()
            for i in 0..<8 {
                let a = CGFloat(i) * .pi / 4 + .pi / 2, r = i % 2 == 0 ? reach : waist
                let q = CGPoint(x: c + cos(a) * r, y: c + sin(a) * r)
                if i == 0 { p.move(to: q) } else { p.addLine(to: q) }
            }
            p.closeSubpath()
            return p
        }
        ctx.setShadow(offset: .zero, blur: 5, color: MagnetArt.stone.withAlphaComponent(0.9).cgColor)
        ctx.setFillColor(NSColor(red: 0.72, green: 0.88, blue: 1, alpha: 1).cgColor)
        ctx.addPath(star(c - 5, 2.6)); ctx.fillPath()
        ctx.setShadow(offset: .zero, blur: 0, color: nil)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.addPath(star(c - 8, 2.0)); ctx.fillPath()
        return ctx.makeImage()
    }

    #if TIDY_DEV
    /// --preview-magnet <folder>: the whole show at a run of moments over a made-up Finder window.
    static func preview(to out: URL) {
        let size = CGSize(width: 900, height: 640)
        let area = CGRect(x: 70, y: 60, width: 760, height: 520)
        let kinds = ["public.png", "public.jpeg", "public.png", "com.adobe.pdf", "public.jpeg", "public.folder", "public.png", "public.jpeg",
                     "public.plain-text", "public.png"]
        let icons = kinds.map { NSWorkspace.shared.icon(for: UTTypeBox.type($0)) }
        func cg(_ i: NSImage) -> CGImage? { var r = CGRect(x: 0, y: 0, width: 128, height: 128); return i.cgImage(forProposedRect: &r, context: nil, hints: nil) }
        func slot(_ k: Int) -> CGRect { CGRect(x: area.minX + 40 + CGFloat(k % 5) * 140, y: area.maxY - 170 - CGFloat(k / 5) * 150, width: 64, height: 64) }
        let pictures = [0, 1, 2, 4, 6, 7, 9]      // the images among them
        let scene = MagnetScene(frame: CGRect(origin: .zero, size: size), scale: 2, start: CGPoint(x: 450, y: 632))
        // the pointer comes down from the notch to the first picture, waits while they fly in, then carries them off
        func mouse(_ t: Double) -> CGPoint {
            let a = CGPoint(x: 450, y: 620), b = CGPoint(x: slot(0).midX + 6, y: slot(0).midY - 4), c = CGPoint(x: 640, y: 230)
            if t < 0.7 { let u = CGFloat(t / 0.7), e = u * u * (3 - 2 * u); return CGPoint(x: a.x + (b.x - a.x) * e, y: a.y + (b.y - a.y) * e) }
            if t < 1.9 { return b }
            let u = CGFloat(min(1, (t - 1.9) / 0.8)), e = u * u * (3 - 2 * u)
            return CGPoint(x: b.x + (c.x - b.x) * e, y: b.y + (c.y - b.y) * e)
        }
        let shots: Set<Int> = [6, 30, 45, 58, 66, 74, 82, 92, 108, 135, 165, 190, 202, 215, 232]
        var gathered = false, dropped = false, left = false
        for f in 0...240 {
            let t = Double(f) / 60
            if t >= 0.9, !gathered {
                gathered = true
                scene.gather(pictures.map { Item(image: cg(icons[$0]), from: slot($0)) } + (0..<5).map { _ in Item(image: nil, from: nil) }, total: 12, now: t)
            }
            if t >= 3.1, !dropped { dropped = true; scene.drop(at: CGPoint(x: slot(5).midX, y: slot(5).midY), now: t) }
            if t >= 3.5, !left { left = true; scene.leave(to: CGPoint(x: 450, y: 636), now: t) }
            scene.step(now: t, mouse: mouse(t))
            guard shots.contains(f) else { continue }
            let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                       samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
            let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
            ctx.scaleBy(x: 2, y: 2)
            ctx.setFillColor(NSColor(red: 0.09, green: 0.15, blue: 0.33, alpha: 1).cgColor)
            ctx.fill(CGRect(origin: .zero, size: size))
            ctx.addPath(CGPath(roundedRect: area, cornerWidth: 12, cornerHeight: 12, transform: nil))
            ctx.setFillColor(NSColor(white: 0.12, alpha: 1).cgColor)
            ctx.fillPath()
            for (k, img) in icons.enumerated() { if let c = cg(img) { ctx.draw(c, in: slot(k)) } }
            // the notch it came from
            ctx.setFillColor(NSColor.black.cgColor)
            ctx.addPath(CGPath(roundedRect: CGRect(x: 357, y: 608, width: 186, height: 40), cornerWidth: 9, cornerHeight: 9, transform: nil)); ctx.fillPath()
            scene.root.render(in: ctx)
            // the pointer, where it is
            let m = mouse(t)
            ctx.setFillColor(NSColor.white.cgColor); ctx.setStrokeColor(NSColor.black.cgColor); ctx.setLineWidth(1)
            ctx.move(to: m); ctx.addLine(to: CGPoint(x: m.x, y: m.y - 16)); ctx.addLine(to: CGPoint(x: m.x + 4, y: m.y - 12.5)); ctx.addLine(to: CGPoint(x: m.x + 11, y: m.y - 11.5)); ctx.closePath()
            ctx.drawPath(using: .fillStroke)
            try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent(String(format: "scene-%03d.png", f)))
        }
        print("saved the scene to \(out.path)")
    }
    #endif
}
