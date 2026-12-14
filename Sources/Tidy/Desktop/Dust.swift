import AppKit
import TidyCore
import os

/// Dust: files nothing has happened to for three months show it. On the Desktop a film of dust
/// settles on each of their icons; the notch says how many there are (Downloads counted too) and
/// offers to sweep them into the Trash. Say no, or say nothing, and the dust lifts and every file
/// stays. Sweep, and the dust blows off, the files go to the Trash, and the note has Undo.
@MainActor
enum Dust {
    private static let log = Logger(subsystem: "here.tidy.mac", category: "dust")
    private static var panel: NSPanel?
    private static var motes: [CALayer] = []
    private static var busy = false
    private(set) static var lastUndo: (() -> Void)?

    struct Found: Sendable { var desktop: [URL] = []; var downloads: [URL] = []; var bytes: Int64 = 0; var oldest: Date?
        var all: [URL] { desktop + downloads } }

    /// Loose files at the top of a folder that have gathered dust. Folders and apps are never dusty.
    nonisolated static func dusty(in root: URL, now: Date = Date()) -> (files: [URL], bytes: Int64, oldest: Date?) {
        let keys: Set<URLResourceKey> = [.isDirectoryKey, .isPackageKey, .isSymbolicLinkKey, .contentAccessDateKey, .addedToDirectoryDateKey,
                                         .contentModificationDateKey, .creationDateKey, .fileSizeKey]
        var out: [URL] = [], bytes: Int64 = 0, oldest: Date?
        for u in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])) ?? [] {
            guard let rv = try? u.resourceValues(forKeys: keys), rv.isDirectory != true, rv.isPackage != true, rv.isSymbolicLink != true else { continue }
            let used = (MDItemCreateWithURL(nil, u as CFURL).flatMap { MDItemCopyAttribute($0, kMDItemLastUsedDate) }) as? Date
            let opened = [used, rv.contentAccessDate].compactMap { $0 }.max()
            guard Dusty.isDusty(opened: opened, added: rv.addedToDirectoryDate, modified: rv.contentModificationDate, created: rv.creationDate, now: now) else { continue }
            out.append(u)
            bytes += Int64(rv.fileSize ?? 0)
            if let latest = [opened, rv.addedToDirectoryDate, rv.contentModificationDate, rv.creationDate].compactMap({ $0 }).max() {
                oldest = oldest.map { min($0, latest) } ?? latest
            }
        }
        return (out.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }, bytes, oldest)
    }

    /// From the menu.
    static func run() {
        guard !busy else { return }
        busy = true
        let env = AppModel.shared.env
        Task {
            let found = await Task.detached(priority: .userInitiated) { () -> Found in
                let a = dusty(in: env.desktop)
                let b: (files: [URL], bytes: Int64, oldest: Date?) = env.downloads.standardizedFileURL == env.desktop.standardizedFileURL ? ([], 0, nil) : dusty(in: env.downloads)
                return Found(desktop: a.files, downloads: b.files, bytes: a.bytes + b.bytes, oldest: [a.oldest, b.oldest].compactMap { $0 }.min())
            }.value
            guard !found.all.isEmpty else {
                busy = false
                HUD.shared.show(symbol: "checkmark.circle", text: "No dust: everything here was used in the last 3 months", action: "", hold: 3.5, run: nil)
                return
            }
            await settle(on: found.desktop)
            let n = found.all.count
            let text = "\(Fmt.count(n, "file")) untouched for over \(Dusty.age(of: Date().addingTimeInterval(-Double(Dusty.days) * 86_400)))"
            var parts: [String] = []
            if !found.desktop.isEmpty { parts.append("\(found.desktop.count) on the Desktop") }
            if !found.downloads.isEmpty { parts.append("\(found.downloads.count) in Downloads") }
            parts.append(ByteCountFormatter.string(fromByteCount: found.bytes, countStyle: .file))
            var swept = false
            let sweepNow: () async -> String? = { swept = true; await sweep(found.all); return nil }
            if Notch.shared.ask(text: text, detail: parts.joined(separator: " \u{00B7} "), primary: "Sweep to Trash", action: sweepNow) {
                // the dust stays while the question does
                try? await Task.sleep(for: .milliseconds(600))
                while Notch.shared.isAsking { try? await Task.sleep(for: .milliseconds(200)) }
            } else {
                HUD.shared.show(symbol: "wind", text: text, action: "Sweep", hold: 12, run: { swept = true; Task { await sweep(found.all) } })
                try? await Task.sleep(for: .seconds(12.5))
            }
            if !swept { lift(blown: false) }
            busy = false
        }
    }

    /// The files go to the Trash as the dust blows off.
    static func sweep(_ files: [URL]) async {
        lift(blown: true)
        let trasher = AppModel.shared.env.trasher
        let moved = await Task.detached(priority: .userInitiated) { () -> [(from: URL, to: URL)] in
            var out: [(URL, URL)] = []
            for f in files where FileManager.default.fileExists(atPath: f.path) {
                if let to = try? trasher.trash(f) { out.append((f, to)) }
            }
            return out
        }.value
        log.info("dust: swept \(moved.count) of \(files.count)")
        guard !moved.isEmpty else {
            HUD.shared.show(symbol: "exclamationmark.triangle", text: "Those couldn't be moved to the Trash", action: "", hold: 4, run: nil)
            return
        }
        let undo = {
            let fm = FileManager.default
            var back = 0
            for m in moved where fm.fileExists(atPath: m.to.path) && !fm.fileExists(atPath: m.from.path) {
                if (try? fm.moveItem(at: m.to, to: m.from)) != nil { back += 1 }
            }
            HUD.shared.show(symbol: "arrow.uturn.backward", text: back == 1 ? "Put back" : "Put back \(back) items", undo: nil)
            AppModel.shared.refreshSummary(force: true)
        }
        lastUndo = undo
        var text = "\(Fmt.count(moved.count, "dusty file")) \u{2192} Trash"
        if moved.count < files.count { text += " \u{00B7} \(Fmt.count(files.count - moved.count, "file")) stayed" }
        try? await Task.sleep(for: .milliseconds(700))
        HUD.shared.show(symbol: "wind", text: text, file: nil, undo: undo)
        AppModel.shared.refreshSummary(force: true)
    }

    // MARK: the dust itself

    /// A film of dust comes down on each of these Desktop icons. Drawn just over the Desktop, under every window.
    private static func settle(on files: [URL]) async {
        guard !files.isEmpty, let screen = NSScreen.screens.first else { return }
        let names = Set(files.map(\.lastPathComponent))
        let icons = await Task.detached { (try? DesktopLayout.icons().get()) ?? [] }.value.filter { names.contains($0.name) }
        guard !icons.isEmpty else { return }
        let size = DesktopFlight.finderIconSize()
        let p = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = false
        p.ignoresMouseEvents = true
        p.isReleasedWhenClosed = false
        p.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopIconWindow)) + 1)
        p.collectionBehavior = [.stationary, .ignoresCycle]
        let v = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        v.wantsLayer = true
        p.contentView = v
        motes = []
        let side = size * 1.12
        for (k, ic) in icons.enumerated() {
            let l = CALayer()
            l.bounds = CGRect(x: 0, y: 0, width: side, height: side)
            // Finder's place for an icon is its middle, measured from the top left of the main screen
            l.position = CGPoint(x: ic.point.x, y: screen.frame.height - ic.point.y)
            l.contents = film(side: side, seed: UInt64(k) &* 7919 &+ 13)
            l.contentsScale = 2
            l.opacity = 0
            v.layer?.addSublayer(l)
            motes.append(l)
            let fall = CABasicAnimation(keyPath: "transform.translation.y"); fall.fromValue = 10; fall.toValue = 0
            let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 0; fade.toValue = 1
            let g = CAAnimationGroup(); g.animations = [fall, fade]; g.duration = 0.9
            g.beginTime = CACurrentMediaTime() + Double(k % 12) * 0.05
            g.timingFunction = CAMediaTimingFunction(name: .easeOut); g.fillMode = .backwards
            l.opacity = 1
            l.add(g, forKey: "settle")
        }
        p.orderFrontRegardless()
        panel = p
        try? await Task.sleep(for: .milliseconds(1100))
    }

    /// The dust goes: blown off to the side in a gust, or simply lifting away.
    private static func lift(blown: Bool) {
        guard let p = panel else { return }
        panel = nil
        for (k, l) in motes.enumerated() {
            let fade = CABasicAnimation(keyPath: "opacity"); fade.fromValue = 1; fade.toValue = 0
            var all: [CAAnimation] = [fade]
            if blown {
                let x = CABasicAnimation(keyPath: "transform.translation.x"); x.fromValue = 0; x.toValue = 150
                let y = CABasicAnimation(keyPath: "transform.translation.y"); y.fromValue = 0; y.toValue = 26
                let s = CABasicAnimation(keyPath: "transform.scale"); s.fromValue = 1; s.toValue = 1.7
                all += [x, y, s]
            }
            let g = CAAnimationGroup(); g.animations = all; g.duration = blown ? 0.6 : 0.5
            g.beginTime = CACurrentMediaTime() + (blown ? Double(k % 12) * 0.03 : 0)
            g.timingFunction = CAMediaTimingFunction(name: blown ? .easeIn : .easeOut); g.fillMode = .both; g.isRemovedOnCompletion = false
            l.add(g, forKey: "lift")
        }
        motes = []
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1) { p.orderOut(nil) }
    }

    /// One icon's dust: a soft grey haze, thickest along the top where it settles, and a scatter of specks.
    static func film(side: CGFloat, seed: UInt64) -> CGImage? {
        let px = Int(side * 2)
        guard let ctx = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: 2, y: 2)
        var s = seed | 1
        func r() -> CGFloat { s = s &* 6364136223846793005 &+ 1442695040888963407; return CGFloat((s >> 33) % 10_000) / 10_000 }
        let c = side / 2
        let haze = CGGradient(colorsSpace: nil, colors: [NSColor(red: 0.47, green: 0.43, blue: 0.37, alpha: 0.24).cgColor,
                                                         NSColor(red: 0.47, green: 0.43, blue: 0.37, alpha: 0).cgColor] as CFArray, locations: [0, 1])!
        ctx.saveGState()
        ctx.translateBy(x: c, y: c + side * 0.04); ctx.scaleBy(x: 0.86, y: 1)
        ctx.drawRadialGradient(haze, startCenter: .zero, startRadius: 0, endCenter: .zero, endRadius: side * 0.47, options: [])
        ctx.restoreGState()
        for k in 0..<150 {
            // lying on the icon itself, thinning toward its edges
            let a = r() * 2 * .pi, d = pow(r(), 0.62) * side * 0.40
            let x = c + cos(a) * d * 0.84, y = c + side * 0.03 + sin(a) * d
            let rad = 0.3 + pow(r(), 4) * 0.95
            // mostly grey-brown, which shows on paper; some pale, which shows on dark icons
            let pale = k % 4 == 0
            ctx.setFillColor((pale ? NSColor(red: 0.93, green: 0.91, blue: 0.85, alpha: 0.35 + r() * 0.4)
                                   : NSColor(red: 0.40, green: 0.36, blue: 0.31, alpha: 0.22 + r() * 0.36)).cgColor)
            ctx.fillEllipse(in: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2))
        }
        // a few fibres
        ctx.setLineCap(.round)
        for _ in 0..<4 {
            let x = c + (r() - 0.5) * side * 0.5, y = c + side * 0.03 + (r() - 0.5) * side * 0.6, a = r() * .pi
            ctx.setStrokeColor(NSColor(red: 0.36, green: 0.33, blue: 0.29, alpha: 0.55).cgColor)
            ctx.setLineWidth(0.5)
            ctx.move(to: CGPoint(x: x, y: y))
            ctx.addQuadCurve(to: CGPoint(x: x + cos(a) * 6, y: y + sin(a) * 6), control: CGPoint(x: x + cos(a + 0.9) * 4, y: y + sin(a + 0.9) * 4))
            ctx.strokePath()
        }
        return ctx.makeImage()
    }

    #if TIDY_DEV
    /// --preview-dust <png>: the film over a few icons, on a dark and a light ground.
    static func preview(to out: URL) {
        let size = CGSize(width: 640, height: 240)
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2), bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        let ctx = NSGraphicsContext(bitmapImageRep: rep)!.cgContext
        ctx.scaleBy(x: 2, y: 2)
        ctx.setFillColor(NSColor(red: 0.10, green: 0.17, blue: 0.36, alpha: 1).cgColor); ctx.fill(CGRect(x: 0, y: 0, width: 320, height: 240))
        ctx.setFillColor(NSColor(red: 0.86, green: 0.80, blue: 0.74, alpha: 1).cgColor); ctx.fill(CGRect(x: 320, y: 0, width: 320, height: 240))
        let kinds = ["public.png", "com.adobe.pdf", "public.folder", "public.png", "com.adobe.pdf", "public.folder"]
        for (k, kind) in kinds.enumerated() {
            var r = CGRect(x: 0, y: 0, width: 128, height: 128)
            guard let img = NSWorkspace.shared.icon(for: UTTypeBox.type(kind)).cgImage(forProposedRect: &r, context: nil, hints: nil) else { continue }
            let c = CGPoint(x: 60 + CGFloat(k) * 104, y: 120)
            ctx.draw(img, in: CGRect(x: c.x - 32, y: c.y - 32, width: 64, height: 64))
            if k % 3 != 2, let f = film(side: 72, seed: UInt64(k) &* 7919 &+ 13) { ctx.draw(f, in: CGRect(x: c.x - 36, y: c.y - 36, width: 72, height: 72)) }
        }
        try? rep.representation(using: .png, properties: [:])?.write(to: out)
        print("saved \(out.path)")
    }

    /// --features-check <folder> <log>: dust, the weekly look and unseal on a test folder, never the real Desktop.
    static func check(folder: URL, log: URL) {
        var lines: [String] = []
        func say(_ s: String) { lines.append(s); try? lines.joined(separator: "\n").write(to: log, atomically: true, encoding: .utf8) }
        func names() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted() }
        Task {
            try? await Task.sleep(for: .seconds(2))
            say("start \(names())")
            let d = dusty(in: folder)
            say("dusty \(d.files.map(\.lastPathComponent)) bytes \(d.bytes)")
            // a file just made can't be dusty (it only now arrived), so the test's own old-* files stand in
            await sweep(d.files.isEmpty ? names().filter { $0.hasPrefix("old-") }.map { folder.appendingPathComponent($0) } : d.files)
            say("after sweep \(names())")
            lastUndo?()
            try? await Task.sleep(for: .milliseconds(500))
            say("after undo \(names())")
            let zips = names().filter { $0.hasSuffix(".zip") }.map { folder.appendingPathComponent($0) }
            Unseal.open(zips)
            try? await Task.sleep(for: .seconds(2))
            say("after unseal \(names())")
            Unseal.lastUndo?()
            try? await Task.sleep(for: .milliseconds(800))
            say("after unseal undo \(names())")
            let real = dusty(in: AppModel.shared.env.desktop), dl = dusty(in: AppModel.shared.env.downloads)
            say("real (read only): desktop \(real.files.count) downloads \(dl.files.count)")
            let w = await WeeklyNote.look()
            say("weekly look (read only): \(w.map { "\($0.count) files, \($0.duplicates) duplicates, \($0.bytes) bytes" } ?? "nothing to clear")")
            say("done")
        }
    }
    #endif
}
