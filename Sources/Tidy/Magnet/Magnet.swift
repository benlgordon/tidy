import AppKit
import QuickLookThumbnailing
import TidyCore
import os

/// The Magnet: a charm that hangs from the notch. Take it, touch one file, and every file like
/// it in that folder flies to it and clings in a stack; click a folder, a Finder window, the
/// Desktop or the Trash and the stack drops there. Nothing moves until that drop, and Undo puts
/// every file back. Escape, a right-click, or a click back on the notch lets go of them.
@MainActor
final class Magnet {
    static let shared = Magnet()
    private static let log = Logger(subsystem: "here.tidy.mac", category: "magnet")

    private enum Phase { case idle, held, busy, carrying, ending }
    private var phase = Phase.idle
    /// It is off its hook.
    var isOut: Bool { phase != .idle }

    private var panels: [(panel: MagnetPanel, screen: CGRect)] = []
    private var scene: MagnetScene?
    private var on: Int?
    private var timer: Timer?
    /// When it last did something: it never stays in hand, taking clicks, with nothing happening.
    private var lastAct = CACurrentMediaTime()
    private var keyMonitors: [Any] = []
    /// How long it waits, doing nothing, before it goes home by itself.
    static let patience: (empty: Double, carrying: Double, busy: Double) = (20, 60, 5)
    private var held: [URL] = []
    private var source: URL?
    private var group: MagnetMatch.Group?
    /// A check is driving it: the pointer's own clicks do nothing.
    private var scripted = false
    private(set) var lastUndo: (() -> Void)?

    // MARK: taking it and putting it back

    /// Off its hook and onto the pointer. `from`: where the charm was hanging, on screen.
    func pickUp(from start: CGPoint? = nil) {
        guard phase == .idle else { return }
        let mouse = NSEvent.mouseLocation
        let screens = NSScreen.screens
        guard let home = screens.firstIndex(where: { $0.frame.insetBy(dx: -1, dy: -1).contains(mouse) }) ?? screens.indices.first else { return }
        for s in screens {
            let p = MagnetPanel(contentRect: s.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = false
            p.isFloatingPanel = true
            p.hidesOnDeactivate = false
            p.becomesKeyOnlyIfNeeded = false
            p.isReleasedWhenClosed = false
            // over every window and the Dock, so the next click is the magnet's and never Finder's
            p.level = .statusBar
            p.collectionBehavior = [.canJoinAllSpaces, .stationary, .ignoresCycle, .fullScreenAuxiliary]
            p.ignoresMouseEvents = false
            let v = MagnetView(frame: NSRect(origin: .zero, size: s.frame.size))
            v.wantsLayer = true
            // the faintest dusk over everything while it is in hand; it also makes the whole screen take the click
            v.layer?.backgroundColor = NSColor(white: 0, alpha: 0.07).cgColor
            v.down = { [weak self] p in self?.clicked(at: p) }
            v.cancel = { [weak self] in self?.putBack() }
            p.contentView = v
            p.setFrame(s.frame, display: false)
            p.alphaValue = 0
            p.orderFrontRegardless()
            panels.append((p, s.frame))
        }
        NSAnimationContext.runAnimationGroup { c in
            c.duration = 0.22
            for p in panels { p.panel.animator().alphaValue = 1 }
        }
        let frame = screens[home].frame
        let sc = MagnetScene(frame: frame, scale: screens[home].backingScaleFactor, start: start ?? CGPoint(x: frame.midX, y: frame.maxY - 30))
        scene = sc
        attach(home)
        panels[home].panel.makeKey()
        phase = .held
        held = []; source = nil; group = nil
        lastAct = CACurrentMediaTime()
        // Escape lets go wherever the keyboard is: in Tidy, or in any other app
        let esc: (NSEvent) -> Void = { [weak self] e in
            guard e.keyCode == 53 else { return }
            MainActor.assumeIsolated { self?.putBack() }
        }
        if let g = NSEvent.addGlobalMonitorForEvents(matching: .keyDown, handler: esc) { keyMonitors.append(g) }
        if let l = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { e in esc(e); return e.keyCode == 53 ? nil : e }) { keyMonitors.append(l) }
        Notch.shared.magnetTaken()
        let t = Timer(timeInterval: 1.0 / 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    /// The scene lives on the screen the pointer is on.
    private func attach(_ i: Int) {
        guard let sc = scene, on != i, panels.indices.contains(i), let layer = panels[i].panel.contentView?.layer else { return }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        sc.root.removeFromSuperlayer()
        sc.root.frame = CGRect(origin: .zero, size: panels[i].screen.size)
        sc.root.bounds = panels[i].screen
        layer.addSublayer(sc.root)
        CATransaction.commit()
        on = i
    }

    private func tick() {
        guard let sc = scene else { return }
        let mouse = NSEvent.mouseLocation
        if phase != .ending, let i = panels.firstIndex(where: { $0.screen.insetBy(dx: -1, dy: -1).contains(mouse) }) { attach(i) }
        let now = CACurrentMediaTime()
        sc.step(now: now, mouse: mouse)
        if sc.finished { close(); return }
        // nothing has happened for a while: it goes home and gives the screen back
        let idle = now - lastAct
        if (phase == .held && idle > Self.patience.empty) || (phase == .carrying && idle > Self.patience.carrying) || (phase == .busy && idle > Self.patience.busy) {
            putBack()
        } else if phase == .ending, idle > 4 {
            // whatever went wrong on the way out, the overlay never outlives it
            close()
        }
    }

    private func close() {
        timer?.invalidate(); timer = nil
        for m in keyMonitors { NSEvent.removeMonitor(m) }
        keyMonitors = []
        for p in panels { p.panel.orderOut(nil) }
        panels = []
        scene = nil
        on = nil
        phase = .idle
        scripted = false
        Notch.shared.magnetBack()
    }

    /// Where it hangs when it is home: the top middle of the screen it is on.
    private func hookPoint() -> CGPoint {
        let f = on.flatMap { panels.indices.contains($0) ? panels[$0].screen : nil } ?? NSScreen.main?.frame ?? .zero
        return CGPoint(x: f.midX, y: f.maxY - 26)
    }

    /// Lets go of whatever it holds (nothing has moved) and goes back up.
    func putBack() {
        guard phase != .idle, phase != .ending else { return }
        guard let sc = scene else { close(); return }
        phase = .ending
        lastAct = CACurrentMediaTime()
        let now = CACurrentMediaTime()
        let had = !held.isEmpty
        if had { sc.giveBack(now: now) }
        held = []
        Task {
            if had { try? await Task.sleep(for: .milliseconds(380)) }
            self.scene?.leave(to: self.hookPoint(), now: CACurrentMediaTime())
        }
    }

    private func leaveSoon(after ms: Int) {
        phase = .ending
        lastAct = CACurrentMediaTime()
        Task {
            try? await Task.sleep(for: .milliseconds(ms))
            self.scene?.leave(to: self.hookPoint(), now: CACurrentMediaTime())
        }
    }

    // MARK: clicks

    private func clicked(at p: CGPoint) {
        guard !scripted else { return }
        // back on the notch: it goes home
        if let f = on.flatMap({ panels.indices.contains($0) ? panels[$0].screen : nil }), abs(p.x - f.midX) < 150, p.y > f.maxY - 44 {
            putBack(); return
        }
        guard phase == .held || phase == .carrying else { return }
        let was = phase
        // Shift held at the drop: one PDF of them in that folder, and the files go back
        let pdf = NSEvent.modifierFlags.contains(.shift)
        phase = .busy
        lastAct = CACurrentMediaTime()
        Task {
            let hit = await self.probe(p)
            if was == .held { await self.gather(hit) } else { await self.drop(hit, at: p, pdf: pdf) }
        }
    }

    private func probe(_ p: CGPoint) async -> MagnetProbe.Hit {
        let top = NSScreen.screens.first?.frame.maxY ?? 0, minX = NSScreen.screens.first?.frame.minX ?? 0
        let desktop = AppModel.shared.env.desktop.standardizedFileURL
        let size = DesktopFlight.finderIconSize()
        // Finder or another app may not answer; the magnet never waits on them for long
        return await withTaskGroup(of: MagnetProbe.Hit?.self) { g in
            g.addTask(priority: .userInitiated) { MagnetProbe.at(p, top: top, mainMinX: minX, desktop: desktop, iconSize: size) }
            g.addTask { try? await Task.sleep(for: .milliseconds(2500)); return nil }
            let first = await g.next() ?? nil
            g.cancelAll()
            return first ?? MagnetProbe.Hit()
        }
    }

    private func refuse(_ text: String?) {
        scene?.nope(now: CACurrentMediaTime())
        if let text { HUD.shared.show(symbol: "exclamationmark.triangle", text: text, action: "", hold: 3.5, run: nil) }
    }

    // MARK: touching a file

    private func gather(_ hit: MagnetProbe.Hit) async {
        guard phase == .busy else { return }
        guard let item = hit.item, !hit.itemIsFolder else {
            // a click on anything that isn't a file puts it back: it never holds the screen
            if hit.unreadable { HUD.shared.show(symbol: "exclamationmark.triangle", text: "Turn on Accessibility for Tidy to use the Magnet in Finder windows", action: "", hold: 4, run: nil) }
            putBack()
            return
        }
        let src = item.deletingLastPathComponent().standardizedFileURL
        guard (try? Safety.checkRoot(src)) != nil else {
            HUD.shared.show(symbol: "exclamationmark.triangle", text: "Tidy leaves that folder alone", action: "", hold: 3.5, run: nil)
            putBack()
            return
        }
        let touched = item.lastPathComponent
        let found = await Task.detached(priority: .userInitiated) { () -> MagnetMatch.Group? in
            let keys: [URLResourceKey] = [.isDirectoryKey, .isPackageKey]
            let all = ((try? FileManager.default.contentsOfDirectory(at: src, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []).map { u -> MagnetMatch.Entry in
                let rv = try? u.resourceValues(forKeys: Set(keys))
                return MagnetMatch.Entry(name: u.lastPathComponent, isDirectory: rv?.isDirectory ?? false, isPackage: rv?.isPackage ?? false)
            }
            guard let me = all.first(where: { $0.name == touched }) else { return nil }
            return MagnetMatch.group(touched: me, among: all)
        }.value
        guard let found, let sc = scene, phase == .busy else {
            if phase == .busy { putBack() }
            return
        }
        let files = found.names.map { src.appendingPathComponent($0) }
        // the ones showing fly in, nearest first; the touched one always leads
        var frames: [(URL, CGRect)] = []
        for (i, u) in files.enumerated() {
            if let f = hit.icons[u.standardizedFileURL.path] ?? (i == 0 ? hit.itemFrame : nil) { frames.append((u, f)) }
        }
        let c = frames.first.map { CGPoint(x: $0.1.midX, y: $0.1.midY) } ?? .zero
        let lead = frames.prefix(1)
        let rest = frames.dropFirst().sorted { hypot($0.1.midX - c.x, $0.1.midY - c.y) < hypot($1.1.midX - c.x, $1.1.midY - c.y) }
        let flying = Array(lead) + Array(rest.prefix(13))
        let shown = flying.isEmpty ? Array(files.prefix(1)) : flying.map(\.0)
        let images = await Self.pictures(shown, size: 64)
        guard phase == .busy, scene === sc else { return }
        var items: [MagnetScene.Item] = []
        if flying.isEmpty {
            items = [.init(image: images.first ?? nil, from: nil)]
        } else {
            for (k, f) in flying.enumerated() { items.append(.init(image: images[k], from: f.1)) }
        }
        held = files
        source = src
        group = found
        lastAct = CACurrentMediaTime()
        sc.gather(items, total: files.count, now: CACurrentMediaTime())
        Self.log.info("magnet: \(files.count) \(found.label, privacy: .public)")
        // Finder shows which ones, the way it does for a drag
        if files.count <= 150 { Task.detached { Self.select(files) } }
        // once they have all landed it can be carried off
        try? await Task.sleep(for: .milliseconds(Int(min(0.5, Double(flying.count) * 0.045) * 1000) + 620))
        if phase == .busy { phase = .carrying }
    }

    // MARK: dropping the stack

    private func drop(_ hit: MagnetProbe.Hit, at p: CGPoint, pdf: Bool = false) async {
        guard phase == .busy else { return }
        guard let src = source, !held.isEmpty, let sc = scene else { putBack(); return }
        var dest: URL?
        if !hit.trash {
            if let it = hit.item, hit.itemIsFolder { dest = it } else { dest = hit.container }
            guard let d = dest?.standardizedFileURL else {
                // not a folder, a window or the Trash: the files go back where they were and it goes home
                putBack()
                return
            }
            if pdf {
                let files = held
                putBack()
                MakePDF.make(files, into: d)
                return
            }
            // dropped where they already are: nothing to do but let go
            if d.path == src.path { putBack(); return }
            var isDir: ObjCBool = false
            guard (try? Safety.checkRoot(d)) != nil, FileManager.default.fileExists(atPath: d.path, isDirectory: &isDir), isDir.boolValue,
                  FileManager.default.isWritableFile(atPath: d.path) else {
                HUD.shared.show(symbol: "exclamationmark.triangle", text: "Tidy can't put files there", action: "", hold: 3.5, run: nil)
                putBack()
                return
            }
            dest = d
        }
        phase = .ending
        let files = held, label = group
        held = []
        let trasher = AppModel.shared.env.trasher
        let moved = await Task.detached(priority: .userInitiated) { () -> [(from: URL, to: URL)] in
            let fm = FileManager.default
            var out: [(URL, URL)] = []
            for f in files where fm.fileExists(atPath: f.path) {
                if let d = dest {
                    let to = Safety.uniqueURL(d.appendingPathComponent(f.lastPathComponent))
                    if (try? fm.moveItem(at: f, to: to)) != nil { out.append((f, to)) }
                } else if let to = try? trasher.trash(f) {
                    out.append((f, to))
                }
            }
            return out
        }.value
        guard scene === sc else { return }
        sc.drop(at: p, now: CACurrentMediaTime())
        leaveSoon(after: 420)
        let stayed = files.count - moved.count
        guard !moved.isEmpty else {
            HUD.shared.show(symbol: "exclamationmark.triangle", text: "Those couldn't be moved", action: "", hold: 4, run: nil)
            return
        }
        let place = dest.map { FileManager.default.displayName(atPath: $0.path) } ?? "Trash"
        var text = moved.count == 1 ? "\(moved[0].to.lastPathComponent) \u{2192} \(place)"
                                    : "\(moved.count) \(label?.label ?? "files") \u{2192} \(place)"
        if stayed > 0 { text += " \u{00B7} \(Fmt.count(stayed, "file")) stayed" }
        Self.log.info("magnet: moved \(moved.count) to \(dest == nil ? "the Trash" : "a folder", privacy: .public), \(stayed) stayed")
        let undo = {
            let fm = FileManager.default
            var back = 0
            for m in moved where fm.fileExists(atPath: m.to.path) {
                let home = fm.fileExists(atPath: m.from.path) ? Safety.uniqueURL(m.from) : m.from
                if (try? fm.moveItem(at: m.to, to: home)) != nil { back += 1 }
            }
            HUD.shared.show(symbol: "arrow.uturn.backward", text: back == 1 ? "Put back" : "Put back \(back) items", undo: nil)
        }
        lastUndo = undo
        // the note comes once the magnet is home
        Task {
            try? await Task.sleep(for: .milliseconds(900))
            HUD.shared.show(symbol: dest == nil ? "trash" : "folder", text: text, file: moved.count == 1 ? moved[0].to : nil, undo: undo)
        }
        AppModel.shared.refreshSummary(force: true)
    }

    // MARK: Finder

    /// What Finder shows for each: its preview if one is ready in a moment, else its icon.
    private static func pictures(_ items: [URL], size: CGFloat) async -> [CGImage?] {
        let box = DesktopFlight.PictureBox()
        for it in items {
            Task.detached(priority: .userInitiated) {
                let req = QLThumbnailGenerator.Request(fileAt: it, size: CGSize(width: size, height: size), scale: 2, representationTypes: .all)
                let img = (try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req))?.nsImage
                await MainActor.run { box.images[it.path] = img ?? NSWorkspace.shared.icon(forFile: it.path) }
            }
        }
        for _ in 0..<8 {
            if box.images.count >= items.count { break }
            try? await Task.sleep(for: .milliseconds(40))
        }
        return items.map { u in
            let img = box.images[u.path] ?? NSWorkspace.shared.icon(forFile: u.path)
            var r = CGRect(x: 0, y: 0, width: size * 2, height: size * 2)
            return img.cgImage(forProposedRect: &r, context: nil, hints: nil)
        }
    }

    nonisolated private static func select(_ files: [URL]) {
        let src = """
        on run argv
            set L to {}
            repeat with p in argv
                try
                    set end of L to ((POSIX file (contents of p)) as alias)
                end try
            end repeat
            tell application "Finder"
                try
                    set selection to L
                end try
            end tell
        end run
        """
        _ = FinderScript.run(src, args: files.map(\.path))
    }

    #if TIDY_DEV
    /// --magnet-check <file> <folder | trash> <log>: the whole thing on a file in a test folder that a
    /// Finder window is showing: what the magnet finds under the file's icon, what flies, where it
    /// all lands, and Undo. The pointer's own clicks do nothing while it runs.
    func check(file: URL, to: String, log: URL) {
        var lines: [String] = []
        func say(_ s: String) { lines.append(s); try? lines.joined(separator: "\n").write(to: log, atomically: true, encoding: .utf8) }
        let fm = FileManager.default
        let src = file.deletingLastPathComponent().standardizedFileURL
        func names(_ d: URL) -> [String] { ((try? fm.contentsOfDirectory(atPath: d.path)) ?? []).filter { !$0.hasPrefix(".") }.sorted() }
        Task {
            try? await Task.sleep(for: .seconds(2))
            say("trusted \(AXIsProcessTrusted())")
            // the file's icon, in the window that shows its folder
            let top = NSScreen.screens.first?.frame.maxY ?? 0
            var point: CGPoint?
            let list = (CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]]) ?? []
            let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier
            for w in list where (w[kCGWindowOwnerPID as String] as? pid_t) == finder && (w[kCGWindowLayer as String] as? Int) == 0 {
                guard let b = w[kCGWindowBounds as String] as? [String: CGFloat] else { continue }
                let cg = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
                let win = await Task.detached { FinderIcons.window(at: cg, top: top) }.value
                say("window \(Int(cg.minX)),\(Int(cg.minY)) \(Int(cg.width))x\(Int(cg.height)) folder \(win?.folder?.lastPathComponent ?? "-") icons \(win?.icons.count ?? -1)")
                if let f = win?.icons[file.standardizedFileURL.path], win?.folder?.path == src.path { point = CGPoint(x: f.midX, y: f.midY); break }
            }
            self.scripted = true
            self.pickUp()
            try? await Task.sleep(for: .milliseconds(700))
            var hit = MagnetProbe.Hit(item: file, container: src)
            if let p = point {
                hit = await self.probe(p)
                say("probe at \(Int(p.x)),\(Int(p.y)): item \(hit.item?.lastPathComponent ?? "-") folder \(hit.itemIsFolder) container \(hit.container?.lastPathComponent ?? "-") icons \(hit.icons.count) trash \(hit.trash) unreadable \(hit.unreadable)")
            } else { say("no window shows the file: gathering without a place on screen") }
            let dock = await Task.detached { FinderIcons.dockTargets() }.value
            say("dock trash \(dock.trash.map { "\(Int($0.minX)),\(Int($0.minY)) \(Int($0.width))x\(Int($0.height))" } ?? "-") folders \(dock.folders.count)")
            if let t = dock.trash {
                let th = await self.probe(CGPoint(x: t.midX, y: top - t.midY))
                say("probe on the Dock's Trash: trash \(th.trash)")
            }
            self.phase = .busy
            await self.gather(hit)
            say("held \(self.held.count): \(self.held.map(\.lastPathComponent).joined(separator: ", ")) | \(self.group?.label ?? "-") | phase \(self.phase)")
            try? await Task.sleep(for: .milliseconds(900))
            let before = names(src)
            var dropHit = MagnetProbe.Hit()
            if to == "trash" { dropHit.trash = true } else { dropHit.item = URL(fileURLWithPath: to); dropHit.itemIsFolder = true }
            self.phase = .busy
            await self.drop(dropHit, at: NSEvent.mouseLocation)
            try? await Task.sleep(for: .milliseconds(1600))
            say("source before \(before) after \(names(src))")
            if to != "trash" { say("destination \(names(URL(fileURLWithPath: to)))") }
            say("magnet home \(!self.isOut)")
            self.lastUndo?()
            try? await Task.sleep(for: .milliseconds(600))
            say("after Undo: source \(names(src))" + (to == "trash" ? "" : " destination \(names(URL(fileURLWithPath: to)))"))
            say("done")
        }
    }
    #endif
}

final class MagnetPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

/// Takes every click on its screen while the magnet is in hand.
final class MagnetView: NSView {
    /// Where on screen the click landed.
    var down: ((CGPoint) -> Void)?
    var cancel: (() -> Void)?
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseDown(with event: NSEvent) {
        guard let w = window else { return }
        down?(w.convertPoint(toScreen: event.locationInWindow))
    }
    override func rightMouseDown(with event: NSEvent) { cancel?() }
    override func keyDown(with event: NSEvent) { if event.keyCode == 53 { cancel?() } else { super.keyDown(with: event) } }
    override func cancelOperation(_ sender: Any?) { cancel?() }
}
