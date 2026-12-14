import AppKit
import TidyCore

/// What is under a point on screen, as far as the magnet cares: a file's icon, a folder, the
/// folder a Finder window or the Desktop shows, the Trash. Asked off the main thread; Finder and
/// the Dock answer through Accessibility and Finder's own scripting.
enum MagnetProbe {
    struct Hit: Sendable {
        /// The file or folder whose icon is under the point.
        var item: URL?
        var itemIsFolder = false
        /// Where that icon is (AppKit's coordinates).
        var itemFrame: CGRect?
        /// The folder shown where the point is: a window's, or the Desktop.
        var container: URL?
        /// Every icon showing in that folder, by path.
        var icons: [String: CGRect] = [:]
        var trash = false
        /// The point is on a Finder window Tidy couldn't read (Accessibility is off).
        var unreadable = false
    }

    /// `p` in AppKit's coordinates; `top` the main screen's height; `iconSize` the Desktop's.
    static func at(_ p: CGPoint, top: CGFloat, mainMinX: CGFloat, desktop: URL, iconSize: CGFloat) -> Hit {
        let cg = CGPoint(x: p.x, y: top - p.y)
        var hit = Hit()
        // the Dock first: its window covers the whole screen, so only its own items count
        let dock = FinderIcons.dockTargets()
        if let t = dock.trash, t.insetBy(dx: -4, dy: -6).contains(cg) { hit.trash = true; return hit }
        if let f = dock.folders.first(where: { $0.1.insetBy(dx: -2, dy: -6).contains(cg) }) {
            hit.item = f.0; hit.itemIsFolder = true
            return hit
        }
        // the frontmost ordinary window there, or the Desktop under them all
        let me = ProcessInfo.processInfo.processIdentifier
        guard let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first?.processIdentifier,
              let list = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] else { return hit }
        for w in list {
            guard let layer = w[kCGWindowLayer as String] as? Int, layer <= 0,
                  let pid = w[kCGWindowOwnerPID as String] as? pid_t, pid != me,
                  let b = w[kCGWindowBounds as String] as? [String: CGFloat],
                  (w[kCGWindowAlpha as String] as? Double ?? 1) > 0.01 else { continue }
            let frame = CGRect(x: b["X"] ?? 0, y: b["Y"] ?? 0, width: b["Width"] ?? 0, height: b["Height"] ?? 0)
            guard frame.contains(cg) else { continue }
            guard pid == finder else { return hit }      // another app's window is in the way
            if layer < 0 { return onDesktop(p, top: top, mainMinX: mainMinX, desktop: desktop, iconSize: iconSize) }
            guard let win = FinderIcons.window(at: frame, top: top) else { hit.unreadable = true; return hit }
            hit.container = win.folder ?? folder(ofWindow: frame)
            hit.icons = win.icons
            // an icon, with the room its name takes under it
            if let on = win.icons.first(where: { CGRect(x: $0.value.minX - 10, y: $0.value.minY - 38, width: $0.value.width + 20, height: $0.value.height + 44).contains(p) }),
               win.area.contains(p) {
                set(&hit, URL(fileURLWithPath: on.key), frame: on.value)
            } else if win.icons.isEmpty, win.area.contains(p) || win.frame.contains(p), let f = FinderIcons.file(at: cg, top: top) {
                // a list or columns: Finder says which row
                set(&hit, f.url, frame: f.frame)
                if hit.container == nil || hit.item.map({ $0.deletingLastPathComponent().path != hit.container?.path }) == true {
                    // an entry inside an opened folder, or in another column: it lives where it lives
                    hit.icons = [:]
                }
            }
            return hit
        }
        return hit
    }

    /// The folder a Finder window shows, asked of Finder by the window's place on screen (an empty
    /// folder, or a list, where no icon says).
    private static func folder(ofWindow cg: CGRect) -> URL? {
        let src = """
        set out to ""
        tell application "Finder"
            repeat with k from 1 to (count of Finder windows)
                try
                    set w to Finder window k
                    set u to URL of (target of w)
                    set b to bounds of w
                    set out to out & (u as text) & (ASCII character 9) & ((item 1 of b) as text) & "," & ((item 2 of b) as text) & "," & ((item 3 of b) as text) & "," & ((item 4 of b) as text) & (ASCII character 10)
                end try
            end repeat
        end tell
        return out
        """
        guard case .success(let text) = FinderScript.run(src) else { return nil }
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "\t").map(String.init)
            guard f.count == 2, let u = URL(string: f[0]), u.isFileURL else { continue }
            let n = f[1].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            // Finder's bounds leave the title bar out on some versions: the left, right and bottom edges decide
            guard n.count == 4, abs(n[0] - cg.minX) < 4, abs(n[2] - cg.maxX) < 4, abs(n[3] - cg.maxY) < 4 else { continue }
            return u.standardizedFileURL
        }
        return nil
    }

    private static func set(_ hit: inout Hit, _ url: URL, frame: CGRect?) {
        let rv = try? url.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        hit.item = url
        hit.itemIsFolder = (rv?.isDirectory ?? false) && !(rv?.isPackage ?? false)
        hit.itemFrame = frame
    }

    private static func onDesktop(_ p: CGPoint, top: CGFloat, mainMinX: CGFloat, desktop: URL, iconSize: CGFloat) -> Hit {
        var hit = Hit(container: desktop)
        guard case .success(let all) = DesktopLayout.icons() else { return hit }
        for ic in all {
            // Finder's places are icon middles, from the top left of the main screen
            let c = CGPoint(x: mainMinX + ic.point.x, y: top - ic.point.y)
            hit.icons[desktop.appendingPathComponent(ic.name).standardizedFileURL.path] = CGRect(x: c.x - iconSize / 2, y: c.y - iconSize / 2, width: iconSize, height: iconSize)
        }
        if let on = hit.icons.first(where: { CGRect(x: $0.value.minX - 12, y: $0.value.minY - 36, width: $0.value.width + 24, height: $0.value.height + 42).contains(p) }) {
            set(&hit, URL(fileURLWithPath: on.key), frame: on.value)
        }
        return hit
    }
}
