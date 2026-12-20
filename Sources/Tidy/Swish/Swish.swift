import AppKit
import TidyCore
import os

/// Shoots the files selected in Finder into the Trash: each crumples into a paper ball and is thrown
/// in an arc into the Dock's Trash. It is a real move to the Trash, with Undo. Started from Tidy's
/// menus, Finder's right-click menu, or with Control-Command-Delete in Finder; it never watches or takes
/// the pointer.
@MainActor
enum Swish {
    /// What it is called everywhere in Tidy.
    static let name = "Swish"
    static let keys = "\u{2303}\u{2318}\u{232B}"

    private static var busy = false
    private static let log = Logger(subsystem: "here.tidy.mac", category: "swish")

    /// From the menus or the keys: whatever is selected in Finder now.
    static func shootSelection() {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            guard let state = await VacuumSeal.finderState() else {
                HUD.shared.show(symbol: "exclamationmark.triangle", text: "Tidy couldn't ask Finder what's selected", action: "", hold: 4, run: nil)
                return
            }
            await shoot(state.selection, state: state)
        }
    }

    /// From Finder's right-click menu: these files.
    static func shoot(_ urls: [URL]) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            await shoot(urls, state: await VacuumSeal.finderState() ?? VacuumSeal.FinderState())
        }
    }

    private static func shoot(_ urls: [URL], state: VacuumSeal.FinderState) async {
        let fm = FileManager.default, model = AppModel.shared
        let found = urls.map(\.standardizedFileURL).filter { fm.fileExists(atPath: $0.path) }
        guard !found.isEmpty else {
            HUD.shared.show(symbol: "trash", text: "Select a file in Finder first", action: "", hold: 3, run: nil)
            return
        }
        let items = found.filter { (try? Safety.checkRoot($0.deletingLastPathComponent())) != nil }
        guard !items.isEmpty else {
            HUD.shared.show(symbol: "hand.raised", text: "Tidy leaves this folder alone", action: "", hold: 3, run: nil)
            return
        }
        if asksFirst(model) { return }
        // the copies are ready before anything moves
        let shown = Array(items.prefix(SwishStage.most))
        let spots = await places(of: shown, state: state)
        let stage = await makeStage(shown, spots: spots.frames)
        await stage?.prepare()
        stage?.show()

        // the files really go now, under their copies
        let trasher = model.env.trasher
        let result = await Task.detached(priority: .userInitiated) { trash(items, with: trasher) }.value
        guard !result.ops.isEmpty else {
            stage?.cancel()
            HUD.shared.show(symbol: "exclamationmark.triangle", text: items.count == 1 ? "macOS wouldn\u{2019}t let Tidy move that file" : "macOS wouldn\u{2019}t let Tidy move those files",
                            action: "", hold: 4, run: nil)
            return
        }
        let runs = runs(for: result.ops)
        for r in runs { model.record(r) }
        model.refreshSummary(force: true)
        let say = { note(runs, ops: result.ops, stayed: items.count - result.ops.count, desktop: spots.desktop) }
        guard let stage else { say(); return }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            stage.play(landed: say) { c.resume() }
        }
    }

    /// Only Accessibility says where the Dock keeps its Trash. Asked for once, the first time, and nothing
    /// moves; without it, later shots leave through the bottom of the screen and the files still go.
    private static func asksFirst(_ model: AppModel) -> Bool {
        guard !AXIsProcessTrusted(), !model.env.defaults.bool(forKey: "swishAsked") else { return false }
        model.env.defaults.set(true, forKey: "swishAsked")
        HUD.shared.show(symbol: "basketball", text: "Allow Accessibility so Tidy can aim at the Trash", action: "Allow", hold: 10) {
            model.finderWindows.askForAccessibility()
        }
        return true
    }

    // MARK: the files

    /// Each file into the Trash through Tidy's own way there. One that can't go stays where it is.
    nonisolated static func trash(_ items: [URL], with trasher: Trasher) -> (ops: [TidyCore.Operation], problems: [String]) {
        var ops: [TidyCore.Operation] = [], problems: [String] = []
        for u in items {
            let bytes = Int64((try? u.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
            do { ops.append(try Mover(root: u.deletingLastPathComponent(), trasher: trasher).trash(u, bytes: bytes)) }
            catch { problems.append("\(u.lastPathComponent): \(FileProblem.describe(error))") }
        }
        return (ops, problems)
    }

    /// One line of history for each folder they came from, so Undo always stays inside it.
    nonisolated static func runs(for ops: [TidyCore.Operation]) -> [Run] {
        var order: [String] = [], by: [String: [TidyCore.Operation]] = [:]
        for op in ops {
            let dir = URL(fileURLWithPath: op.from).deletingLastPathComponent().path
            if by[dir] == nil { order.append(dir) }
            by[dir, default: []].append(op)
        }
        return order.map { dir in
            let o = by[dir]!
            let what = o.count == 1 ? URL(fileURLWithPath: o[0].from).lastPathComponent : Fmt.count(o.count, "file")
            return Run(kind: .cleanup, title: "Trashed \(what)", root: dir, ops: o)
        }
    }

    /// Says what went, with Undo. `desktop`: where Finder had each Desktop icon, so it goes back there.
    private static func note(_ runs: [Run], ops: [TidyCore.Operation], stayed: Int, desktop: [DesktopLayout.Icon]) {
        var text = ops.count == 1 ? "\(URL(fileURLWithPath: ops[0].from).lastPathComponent) moved to the Trash" : "\(Fmt.count(ops.count, "file")) moved to the Trash"
        if stayed > 0 { text += " \u{00B7} \(stayed) stayed" }
        HUD.shared.show(symbol: "trash", text: text, action: "Undo", hold: 8) {
            for r in runs { AppModel.shared.undo(r) }
            guard !desktop.isEmpty else { return }
            Task.detached(priority: .userInitiated) {
                // Finder hears about the files a moment later
                try? await Task.sleep(for: .milliseconds(700))
                _ = DesktopLayout.setPositions(desktop)
            }
        }
    }

    // MARK: where things are

    /// Where each file's icon is on screen. In a list, or when Finder won't say: the middle of its window.
    private static func places(of shown: [URL], state: VacuumSeal.FinderState) async -> (frames: [CGRect], desktop: [DesktopLayout.Icon]) {
        let parent = shown[0].deletingLastPathComponent(), top = NSScreen.screens.first?.frame.maxY ?? 0
        if parent.path == AppModel.shared.env.desktop.standardizedFileURL.path, let main = NSScreen.screens.first,
           case .success(let all) = await Task.detached(operation: { DesktopLayout.icons() }).value {
            let by = Dictionary(all.map { ($0.name, $0.point) }, uniquingKeysWith: { a, _ in a })
            let size = DesktopFlight.finderIconSize()
            let frames = shown.compactMap { u in by[u.lastPathComponent].map { CGRect(x: main.frame.minX + $0.x - size / 2, y: main.frame.maxY - $0.y - size / 2, width: size, height: size) } }
            if frames.count == shown.count {
                return (frames, shown.compactMap { u in by[u.lastPathComponent].map { DesktopLayout.Icon(name: u.lastPathComponent, point: $0) } })
            }
        }
        if let f = await Task.detached(operation: { FinderIcons.selection(holding: shown[0], top: top) }).value {
            let frames = shown.compactMap { f.frames[$0.path] }
            if frames.count == shown.count, frames.allSatisfy({ f.area.contains(CGPoint(x: $0.midX, y: $0.midY)) }) { return (frames, []) }
        }
        // in the middle of the window that shows it, or of the screen the pointer is on
        let window = state.windows.first { $0.folder.standardizedFileURL.path == parent.path } ?? state.windows.first
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let area = window?.frame ?? screen?.visibleFrame ?? CGRect(x: 0, y: 0, width: 800, height: 600)
        let size: CGFloat = 96, gap: CGFloat = 112
        let left = area.midX - gap * CGFloat(shown.count - 1) / 2
        return (shown.indices.map { CGRect(x: left + gap * CGFloat($0) - size / 2, y: area.midY - size / 2, width: size, height: size) }, [])
    }

    /// The Dock's Trash, and the screen it is on.
    static func dockTrash() async -> (trash: DockTrash, screen: NSScreen)? {
        guard let first = NSScreen.screens.first else { return nil }
        CFPreferencesAppSynchronize("com.apple.dock" as CFString)
        let read = { (k: String) in CFPreferencesCopyAppValue(k as CFString, "com.apple.dock" as CFString) }
        let side = DockTrash.Side(rawValue: read("orientation") as? String ?? "bottom") ?? .bottom
        let tile = (read("tilesize") as? NSNumber)?.doubleValue ?? 64
        let found = await Task.detached { FinderIcons.dockTargets().trash }.value
        let item = found.map { CGRect(x: $0.minX, y: first.frame.maxY - $0.maxY, width: $0.width, height: $0.height) }
        // tucked away, it is just past the edge of its screen
        let screen = item.flatMap { r in NSScreen.screens.first { $0.frame.insetBy(dx: -90, dy: -90).contains(CGPoint(x: r.midX, y: r.midY)) } } ?? first
        return (DockTrash(item: item, tile: tile, side: side, screen: screen.frame), screen)
    }

    private static func makeStage(_ shown: [URL], spots: [CGRect]) async -> SwishStage? {
        guard let dock = await dockTrash() else { return nil }
        let size = max(128, spots.map(\.width).max() ?? 128)
        let images = await VacuumSeal.pictures(shown, size: size)
        var pages: [SwishStage.Page] = []
        for (img, icon) in zip(images, spots) {
            var r = CGRect(x: 0, y: 0, width: size * 2, height: size * 2)
            guard let cg = img.cgImage(forProposedRect: &r, context: nil, hints: nil) else { continue }
            pages.append(.init(image: cg, icon: fit(cg, in: icon)))
        }
        guard !pages.isEmpty else { return nil }
        let start = CGPoint(x: spots[0].midX, y: spots[0].midY)
        let home = NSScreen.screens.first { $0.frame.contains(start) } ?? dock.screen
        var screens = [(home.frame, home.backingScaleFactor)]
        if dock.screen != home { screens.append((dock.screen.frame, dock.screen.backingScaleFactor)) }
        let still = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
        var r = CGRect(x: 0, y: 0, width: 256, height: 256)
        let can = NSImage(named: NSImage.trashFullName)?.cgImage(forProposedRect: &r, context: nil, hints: nil)
        return await SwishStage.make(.init(pages: pages, trash: dock.trash, can: can, screens: screens.map { (frame: $0.0, scale: $0.1) },
                                ceiling: home.visibleFrame.maxY - 26, still: still))
    }

    /// A picture keeps its shape inside the square Finder gives it.
    nonisolated static func fit(_ img: CGImage, in r: CGRect) -> CGRect {
        let k = min(r.width / CGFloat(img.width), r.height / CGFloat(img.height))
        let w = CGFloat(img.width) * k, h = CGFloat(img.height) * k
        return CGRect(x: r.midX - w / 2, y: r.midY - h / 2, width: w, height: h)
    }

    // MARK: the keys

    private static var shortcut: GlobalShortcut?
    private static var watch: NSObjectProtocol?

    /// Control-Command-Delete, one key more than Finder's own Move to Trash. Held only while Finder is
    /// the app in front, so no other app ever loses it.
    static func keys(on: Bool) {
        if on, watch == nil {
            let update = { (front: NSRunningApplication?) in
                let finder = front?.bundleIdentifier == "com.apple.finder"
                if finder, shortcut == nil {
                    shortcut = GlobalShortcut(keyCode: 51, control: true, command: true) {
                        MainActor.assumeIsolated { if !FinderIcons.isTyping() { shootSelection() } }
                    }
                } else if !finder { shortcut = nil }
            }
            watch = NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { n in
                let app = n.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                MainActor.assumeIsolated { update(app) }
            }
            update(NSWorkspace.shared.frontmostApplication)
        } else if !on {
            if let w = watch { NSWorkspace.shared.notificationCenter.removeObserver(w) }
            watch = nil; shortcut = nil
        }
    }
}
