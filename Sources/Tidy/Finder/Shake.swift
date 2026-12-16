import AppKit
import TidyCore

/// Shake to tidy: take a Finder window by its title bar and shake it, and the loose files in the
/// folder it shows fall into Tidy's folders, like shaking a sieve. Nothing goes to the Trash, and
/// the note has Undo.
///
/// Tidy only watches the pointer here: it puts nothing on screen and takes no click. A shake counts
/// only while a Finder window is being moved by its title bar (the window has to be travelling with
/// the pointer), so dragging a file about never sets it off.
@MainActor
enum Shake {
    private static var monitors: [Any] = []
    private static var detector = ShakeDetector()
    /// The Finder window under the press, and where in it the pointer took hold.
    private static var grab: (id: CGWindowID, dx: CGFloat, dy: CGFloat)?
    private static var busy = false
    /// The strip along a window's top that moves it.
    private static let titleBar: CGFloat = 56

    static func apply(on: Bool) {
        if on, monitors.isEmpty {
            let add = { (mask: NSEvent.EventTypeMask, run: @escaping @MainActor (NSEvent) -> Void) in
                if let m = NSEvent.addGlobalMonitorForEvents(matching: mask, handler: { e in MainActor.assumeIsolated { run(e) } }) { monitors.append(m) }
            }
            add(.leftMouseDown) { _ in pressed() }
            add(.leftMouseDragged) { e in dragged(e) }
            add(.leftMouseUp) { _ in grab = nil }
        } else if !on {
            for m in monitors { NSEvent.removeMonitor(m) }
            monitors = []; grab = nil
        }
    }

    /// The pointer, counted from the top left of the main screen like the window list counts.
    private static func pointer() -> CGPoint {
        let p = NSEvent.mouseLocation
        return CGPoint(x: p.x, y: (NSScreen.screens.first?.frame.maxY ?? 0) - p.y)
    }

    private static func pressed() {
        grab = nil
        detector.reset()
        guard !busy, let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] else { return }
        let p = pointer()
        // front to back: the first ordinary window under the pointer is the one being pressed
        for w in list {
            guard (w[kCGWindowLayer as String] as? Int) == 0,
                  let b = (w[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }), b.contains(p) else { continue }
            guard (w[kCGWindowOwnerPID as String] as? pid_t) == finder, p.y - b.minY <= titleBar,
                  let id = w[kCGWindowNumber as String] as? CGWindowID else { return }
            grab = (id, p.x - b.minX, p.y - b.minY)
            return
        }
    }

    private static func dragged(_ e: NSEvent) {
        guard let g = grab, !busy else { return }
        let p = pointer()
        guard detector.feed(x: p.x, t: e.timestamp) else { return }
        grab = nil
        // the window must be travelling with the pointer: that's a window being moved, not a file
        guard let w = (CGWindowListCopyWindowInfo([.optionIncludingWindow], g.id) as? [[String: Any]])?.first,
              let b = (w[kCGWindowBounds as String] as? NSDictionary).flatMap({ CGRect(dictionaryRepresentation: $0) }),
              abs((p.x - b.minX) - g.dx) < 14, abs((p.y - b.minY) - g.dy) < 14 else { return }
        busy = true
        Task {
            defer { busy = false }
            guard let state = await VacuumSeal.finderState(), !state.windows.isEmpty else { return }
            // the one that was shaken: same size (it's still moving, so not the same place), else the front one
            let folder = (state.windows.first { abs($0.frame.width - b.width) < 3 && abs($0.frame.height - b.height) < 3 } ?? state.windows[0]).folder
            await tidy(folder)
        }
    }

    /// Sorts the loose files of one folder into Tidy's folders and says so. Nothing is trashed.
    static func tidy(_ folder: URL) async {
        let model = AppModel.shared
        if model.isRealDesktop(folder) { model.tidyDesktopNow(); return }
        do { try Safety.checkRoot(folder) } catch {
            HUD.shared.show(symbol: "hand.raised", text: "Tidy leaves this folder alone", action: "", hold: 3, run: nil)
            return
        }
        let apps = model.env.appDirs, trasher = model.env.trasher
        let result = await Task.detached(priority: .userInitiated) { sort(folder, apps: apps, trasher: trasher) }.value
        let name = FileManager.default.displayName(atPath: folder.path)
        guard let r = result else {
            HUD.shared.show(symbol: "exclamationmark.triangle", text: "Tidy couldn\u{2019}t read \(name)", action: "", hold: 4, run: nil)
            return
        }
        guard !r.ops.isEmpty else {
            HUD.shared.show(symbol: "checkmark", text: "Nothing loose in \(name)", action: "", hold: 2.5, run: nil)
            return
        }
        let run = Run(kind: .cleanup, title: "Tidied \(name) \u{00B7} \(r.moved) sorted", root: folder.path, ops: r.ops)
        model.record(run)
        model.refreshSummary(force: true)
        HUD.shared.show(symbol: "sparkles", text: "\(Fmt.count(r.moved, "file")) into folders", action: "Undo", hold: 8) { model.undo(run) }
    }

    /// The sort itself: every loose file Tidy has a folder for goes into it. Files Tidy would suggest
    /// for the Trash (duplicates, old installers) stay exactly where they are: a shake only sorts.
    nonisolated static func sort(_ folder: URL, apps: [URL]?, trasher: Trasher) -> CleanupResult? {
        guard (try? Safety.checkRoot(folder)) != nil, let scan = try? Scanner(appDirs: apps).scan(folder) else { return nil }
        var plan = CleanupPlan(scan: scan)
        for it in scan.flagged { plan.decisions[it.id] = .keep; plan.excluded.insert(it.id) }
        return Cleanup.apply(plan, mover: Mover(root: folder, trasher: trasher))
    }

    #if TIDY_DEV
    /// --shake-check <folder> <log>: the shake's sort on a test folder, then its undo. Shows nothing.
    static func check(folder: URL, log: URL) {
        var lines: [String] = []
        func say(_ s: String) { lines.append(s); try? lines.joined(separator: "\n").write(to: log, atomically: true, encoding: .utf8) }
        func names() -> [String] {
            let e = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
            return ((e?.allObjects as? [URL]) ?? []).filter { !$0.hasDirectoryPath }.map { String($0.path.dropFirst(folder.path.count + 1)) }.sorted()
        }
        say("start \(names())")
        let env = AppModel.shared.env
        guard let r = sort(folder, apps: env.appDirs, trasher: env.trasher) else { say("refused or unreadable"); say("done"); exit(0) }
        say("moved \(r.moved) trashed \(r.trashed) problems \(r.problems)")
        say("after \(names())")
        let u = Undo.reverse(r.ops, root: folder.path, trasher: env.trasher)
        say("undo \(u)")
        say("after undo \(names())")
        say("home refused \(sort(FileManager.default.homeDirectoryForCurrentUser, apps: nil, trasher: env.trasher) == nil)")
        say("done")
        exit(0)
    }
    #endif
}
