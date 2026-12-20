#if TIDY_DEV
import AppKit
import simd
import TidyCore

/// Pictures of the shot made off screen, and a check of its file work. Nothing here shows a window.
@MainActor
enum SwishPreview {
    private static let size = CGSize(width: 1100, height: 700)

    private static func cg(_ img: NSImage, _ px: CGFloat) -> CGImage? {
        var r = CGRect(x: 0, y: 0, width: px, height: px)
        return img.cgImage(forProposedRect: &r, context: nil, hints: nil)
    }

    private static func save(_ rep: NSBitmapImageRep, _ url: URL) { try? rep.representation(using: .png, properties: [:])?.write(to: url) }

    private static func canvas(_ s: CGSize, _ draw: (CGContext) -> Void) -> NSBitmapImageRep {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(s.width * 2), pixelsHigh: Int(s.height * 2), bitsPerSample: 8, samplesPerPixel: 4,
                                   hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let c = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
        c.scaleBy(x: 2, y: 2)
        draw(c)
        return rep
    }

    /// `--preview-swish <folder> [image...]`: a made-up Desktop and Dock with the shot over it, at a run of
    /// moments, for each place the Dock can be, several files, and Reduce Motion.
    static func run(to out: URL, images: [URL]) {
        Task {
            try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
            let pics: [NSImage] = images.compactMap { NSImage(contentsOf: $0) }
            let kinds = ["com.adobe.pdf", "public.folder", "public.comma-separated-values-text"].map { NSWorkspace.shared.icon(for: UTTypeBox.type($0)) }
            let all = pics + kinds
            let screen = CGRect(origin: .zero, size: size)
            let bottom = CGRect(x: 760, y: 8, width: 52, height: 52), left = CGRect(x: 8, y: 90, width: 52, height: 52), right = CGRect(x: 1040, y: 90, width: 52, height: 52)
            let hidden = CGRect(x: 760, y: -56, width: 52, height: 52)
            func at(_ x: CGFloat, _ y: CGFloat, _ s: CGFloat = 72) -> CGRect { CGRect(x: x - s / 2, y: y - s / 2, width: s, height: s) }
            let full: [Double] = [0, 0.10, 0.18, 0.26, 0.34, 0.44, 0.56, 0.66, 0.74, 0.86, 1.0, 1.15, 1.3, 1.45, 1.6, 1.7, 1.76, 1.82, 1.88, 1.94, 2.0, 2.1, 2.2, 2.35]
            let few: [Double] = [0, 0.3, 0.6, 0.9, 1.2, 1.5, 1.65, 1.75, 1.85, 1.95, 2.1, 2.3]
            let scenes: [(String, [Int], [CGRect], CGRect?, DockTrash.Side, Bool, [Double])] = [
                ("bottom", [0], [at(250, 470)], bottom, .bottom, false, full),
                ("over", [1 % all.count], [at(790, 420)], bottom, .bottom, false, few),
                ("left", [0], [at(700, 470)], left, .left, false, few),
                ("right", [1 % all.count], [at(300, 300)], right, .right, false, few),
                ("hidden", [0], [at(250, 470)], hidden, .bottom, false, few),
                ("several", Array(0..<min(5, all.count)), (0..<5).map { at(170 + CGFloat($0) * 120, 470) }, bottom, .bottom, false, few + [2.5, 2.7, 2.9]),
                ("still", [0], [at(250, 470)], bottom, .bottom, true, [0, 0.1, 0.2, 0.28]),
            ]
            let canImage = cg(NSImage(named: NSImage.trashFullName)!, 256)
            let only = Dev.env("TIDY_SWISH_ONLY")?.split(separator: ",").map(String.init)
            for (name, which, icons, item, side, still, times) in scenes where only == nil || only!.contains(name) {
                let trash = DockTrash(item: item, tile: 45, side: side, screen: screen)
                var pages: [SwishStage.Page] = []
                for (k, i) in which.enumerated() { if let c = cg(all[i], 256) { pages.append(.init(image: c, icon: Swish.fit(c, in: icons[k]))) } }
                let began = CACurrentMediaTime()
                let stage = await SwishStage.make(.init(pages: pages, trash: trash, can: canImage, screens: [(screen, 2)], ceiling: size.height - 50, still: still))
                await stage.prepare()
                let ready = Int((CACurrentMediaTime() - began) * 1000)
                await stage.prepare(all: true)
                let b = stage.balls[0]
                print("\(name): ready in \(ready) ms, \(stage.balls.count) ball(s), air \(String(format: "%.2f", b.shot.time)) s, entry \(Int(b.shot.entry)) deg, lands \(String(format: "%.2f", b.lands)), over \(String(format: "%.2f", stage.total))")
                // and frame by frame as it goes in
                let close = still ? [] : stride(from: -4.0, through: 14, by: 1).map { b.lands + $0 / 60 }
                for t in times + close {
                    stage.apply(t)
                    let rep = canvas(size) { c in
                        ground(c, item: item.flatMap { $0.minY < 0 ? nil : $0 }, side: side, full: t > stage.firstIn)
                        // the files that are left on the Desktop: at the very start the copy covers its own
                        stage.render(in: c)
                    }
                    save(rep, out.appendingPathComponent(String(format: "%@-%.3f.png", name, t)))
                }
            }
            print("saved \(out.path)")
            exit(0)
        }
    }

    /// A wallpaper, and a Dock with the real can in it.
    private static func ground(_ c: CGContext, item: CGRect?, side: DockTrash.Side, full: Bool) {
        let g = CGGradient(colorsSpace: nil, colors: [NSColor(red: 0.16, green: 0.36, blue: 0.72, alpha: 1).cgColor, NSColor(red: 0.45, green: 0.66, blue: 0.90, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: size.height), end: .zero, options: [])
        guard let item else { return }
        let bar = side == .bottom ? CGRect(x: item.minX - 470, y: item.minY - 4, width: 528, height: 60) : CGRect(x: item.minX - 4, y: item.minY - 6, width: 60, height: 470)
        c.addPath(CGPath(roundedRect: bar, cornerWidth: 18, cornerHeight: 18, transform: nil))
        c.setFillColor(NSColor(white: 1, alpha: 0.28).cgColor); c.fillPath()
        let icon = DockTrash(item: item, tile: 45, side: side, screen: CGRect(origin: .zero, size: size)).icon!
        for k in 1..<9 {
            let r = side == .bottom ? icon.offsetBy(dx: -CGFloat(k) * 56, dy: 0) : icon.offsetBy(dx: 0, dy: CGFloat(k) * 56)
            guard bar.contains(r) else { continue }
            c.addPath(CGPath(roundedRect: r.insetBy(dx: 4, dy: 4), cornerWidth: 10, cornerHeight: 10, transform: nil))
            c.setFillColor(NSColor(white: 1, alpha: 0.35).cgColor); c.fillPath()
        }
        if let can = cg(NSImage(named: full ? NSImage.trashFullName : NSImage.trashEmptyName)!, 256) { c.draw(can, in: icon) }
    }

    /// `--film-swish <folder> <image> <unit px> <frames a second>`: the paper alone on a clear ground, for a
    /// film of it: fold-000.png... from flat to a ball, then spin-000.png... a ball going round.
    static func film(to out: URL, image: URL, unit: Double, seconds: Double) {
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        guard let img = NSImage(contentsOf: image).flatMap({ cg($0, 2048) }), let p = PaperPainter(image: img, side: 1400, seed: UInt64(Dev.env("TIDY_SWISH_SEED") ?? "7") ?? 7) else { print("can't read \(image.path)"); exit(1) }
        let folds = Int(Dev.env("TIDY_SWISH_FOLDS") ?? "") ?? 44, side = Int(unit * 1.36), near = Double(Dev.env("TIDY_SWISH_SPIN_UNIT") ?? "") ?? unit, small = Int(near * Double(p.paper.ball) * 1.3)
        let write = { (c: CGImage?, n: String) in if let c { save(NSBitmapImageRep(cgImage: c), out.appendingPathComponent(n)) } }
        for k in 0..<folds { write(p.draw(Double(k) / Double(folds - 1), unit: unit, side: side, fine: true), String(format: "fold-%03d.png", k)) }
        // one whole turn, so a film can spin it as fast as it likes
        let turn = Int(Dev.env("TIDY_SWISH_SPINS") ?? "") ?? 72
        for k in 0..<turn {
            let a = Float(k) / Float(turn) * 2 * .pi
            write(p.draw(1, turn: .init(angle: a, axis: SIMD3(0, 0, 1)) * .init(angle: a, axis: simd_normalize(SIMD3(1, 0.35, 0))), unit: near, side: small, fine: true), String(format: "spin-%03d.png", k))
        }
        print("folds \(folds) at \(side) px, spins \(turn) at \(small) px, ball \(p.paper.ball), crop \(p.crop)")
        exit(0)
    }

    /// `--swish-check <folder> <log>`: the files in a test folder into a stand-in Trash and back, and what
    /// the real Dock says about its own. Shows nothing.
    static func check(folder: URL, log: URL) {
        var lines: [String] = []
        func say(_ s: String) { lines.append(s); try? lines.joined(separator: "\n").write(to: log, atomically: true, encoding: .utf8) }
        func names() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted() }
        Task {
            say("trusted \(AXIsProcessTrusted())")
            for s in NSScreen.screens { say("screen \(s.frame) visible \(s.visibleFrame) x\(s.backingScaleFactor)") }
            let raw = await Task.detached { FinderIcons.dockTargets() }.value
            say("dock item \(raw.trash.map { "\($0)" } ?? "-")")
            if let d = await Swish.dockTrash() { say("icon \(d.trash.icon.map { "\($0)" } ?? "-") mouth \(d.trash.mouth) ball \(d.trash.ballSize)") }
            let bin = FolderTrasher(dir: folder.appendingPathComponent(".bin"))
            let before = names()
            say("before \(before)")
            let r = Swish.trash(before.map { folder.appendingPathComponent($0) }, with: bin)
            let runs = Swish.runs(for: r.ops)
            say("trashed \(r.ops.count) problems \(r.problems) history \(runs.map(\.title))")
            say("left \(names())")
            for run in runs { say("undo \(Undo.reverse(run.ops, root: run.root, trasher: bin))") }
            say("back \(names() == before)")
            say("done")
            exit(0)
        }
    }
}
#endif
