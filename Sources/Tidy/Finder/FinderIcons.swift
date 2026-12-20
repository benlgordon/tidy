import AppKit
import ApplicationServices

/// Where Finder draws the selected files' icons in an icon-view window, asked through Accessibility
/// (Finder's own scripting can't say: its positions ignore how far the window is scrolled).
enum FinderIcons {
    struct Found: Sendable {
        /// Each selected file's icon on screen (AppKit's coordinates), by path.
        var frames: [String: CGRect] = [:]
        /// The part of the window that shows the files.
        var area: CGRect
        var window: CGRect
    }

    /// The icon-view window whose selection holds `url`, with every selected icon's place.
    /// Asked off the main thread (Finder can be slow to answer); `top` is the main screen's height.
    static func selection(holding url: URL, top: CGFloat) -> Found? {
        guard AXIsProcessTrusted(),
              let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { return nil }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.5)
        let flip = { (r: CGRect) in CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height) }
        for w in (attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).prefix(12) {
            guard let list = iconList(in: w, depth: 0), let wf = frame(w) else { continue }
            var found = Found(area: flip(frame(parent(list, role: "AXScrollArea") ?? list) ?? wf), window: flip(wf))
            for el in (attr(list, kAXSelectedChildrenAttribute) as? [AXUIElement] ?? []).prefix(200) {
                guard let img = image(el), let u = attr(img, kAXURLAttribute) as? URL, let f = frame(img) else { continue }
                found.frames[u.standardizedFileURL.path] = flip(f)
            }
            if found.frames[url.standardizedFileURL.path] != nil { return found }
        }
        return nil
    }

    /// One Finder window as it is on screen: the folder it shows and, in icon view, every icon in it.
    struct Window: Sendable {
        var folder: URL?
        /// The part that shows the files, and the whole window (AppKit's coordinates).
        var area: CGRect
        var frame: CGRect
        var icons: [String: CGRect] = [:]
    }

    /// The Finder window whose frame is `cg` (the window server's, from the top left of the main screen).
    static func window(at cg: CGRect, top: CGFloat) -> Window? {
        guard AXIsProcessTrusted(),
              let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { return nil }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.5)
        let flip = { (r: CGRect) in CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height) }
        for w in (attr(app, kAXWindowsAttribute) as? [AXUIElement] ?? []).prefix(24) {
            guard let wf = frame(w), abs(wf.minX - cg.minX) < 3, abs(wf.minY - cg.minY) < 3,
                  abs(wf.width - cg.width) < 3, abs(wf.height - cg.height) < 3 else { continue }
            let doc = (attr(w, kAXDocumentAttribute) as? String).flatMap { URL(string: $0) }
            var out = Window(folder: doc?.isFileURL == true ? doc?.standardizedFileURL : nil, area: flip(wf), frame: flip(wf))
            guard let list = iconList(in: w, depth: 0) else { return out }
            out.area = flip(frame(parent(list, role: "AXScrollArea") ?? list) ?? wf)
            // the icons are the list's own children, or sit one level down in its sections
            var cells: [AXUIElement] = []
            for k in (attr(list, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(600) {
                if attr(k, kAXRoleAttribute) as? String == "AXList" {
                    cells += (attr(k, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(600)
                } else { cells.append(k) }
            }
            for el in cells.prefix(600) {
                guard let img = image(el), let u = attr(img, kAXURLAttribute) as? URL, let f = frame(img) else { continue }
                out.icons[u.standardizedFileURL.path] = flip(f)
            }
            // Finder rarely names the folder on the window itself; its icons all live in it
            if out.folder == nil, let any = out.icons.keys.first { out.folder = URL(fileURLWithPath: any).deletingLastPathComponent().standardizedFileURL }
            return out
        }
        return nil
    }

    /// The file a point is on in a Finder window that isn't in icon view (a list's row, a column's entry):
    /// whatever Finder says is there, and the first thing up from it that names a file.
    static func file(at cg: CGPoint, top: CGFloat) -> (url: URL, frame: CGRect?)? {
        guard AXIsProcessTrusted(),
              let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { return nil }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var hit: AXUIElement?
        guard AXUIElementCopyElementAtPosition(app, Float(cg.x), Float(cg.y), &hit) == .success, var el = hit else { return nil }
        let flip = { (r: CGRect) in CGRect(x: r.minX, y: top - r.maxY, width: r.width, height: r.height) }
        var row: CGRect?
        for _ in 0..<8 {
            let role = attr(el, kAXRoleAttribute) as? String
            if role == "AXRow" || role == "AXImage" || role == "AXCell", row == nil { row = frame(el) }
            if let u = attr(el, kAXURLAttribute) as? URL, u.isFileURL { return (u.standardizedFileURL, (row ?? frame(el)).map(flip)) }
            // a row names its file on the things inside it
            if role == "AXRow" {
                for k in descendants(el, depth: 3) {
                    if let u = attr(k, kAXURLAttribute) as? URL, u.isFileURL { return (u.standardizedFileURL, row.map(flip)) }
                }
            }
            guard let p = attr(el, kAXParentAttribute), CFGetTypeID(p) == AXUIElementGetTypeID() else { return nil }
            el = p as! AXUIElement
        }
        return nil
    }

    private static func descendants(_ e: AXUIElement, depth: Int) -> [AXUIElement] {
        guard depth > 0 else { return [] }
        var out: [AXUIElement] = []
        for k in (attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(12) {
            out.append(k)
            out += descendants(k, depth: depth - 1)
        }
        return out
    }

    /// The Dock's Trash and the folders kept in the Dock, where they are on screen (the window server's coordinates).
    static func dockTargets() -> (trash: CGRect?, folders: [(URL, CGRect)]) {
        guard AXIsProcessTrusted(),
              let dock = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.dock").first else { return (nil, []) }
        let app = AXUIElementCreateApplication(dock.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.5)
        var trash: CGRect?, folders: [(URL, CGRect)] = []
        for list in (attr(app, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(4) {
            for it in (attr(list, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(120) {
                let sub = attr(it, kAXSubroleAttribute) as? String
                guard let f = frame(it) else { continue }
                if sub == "AXTrashDockItem" { trash = f }
                if sub == "AXFolderDockItem", let u = attr(it, kAXURLAttribute) as? URL, u.isFileURL { folders.append((u.standardizedFileURL, f)) }
            }
        }
        return (trash, folders)
    }

    /// Someone is typing in Finder (a file's new name, a search), so keys belong to the text.
    static func isTyping() -> Bool {
        guard AXIsProcessTrusted(),
              let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { return false }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.25)
        guard let f = attr(app, kAXFocusedUIElementAttribute), CFGetTypeID(f) == AXUIElementGetTypeID() else { return false }
        let role = attr(f as! AXUIElement, kAXRoleAttribute) as? String
        return role == kAXTextFieldRole || role == kAXTextAreaRole || role == kAXComboBoxRole
    }

    private static func attr(_ e: AXUIElement, _ name: String) -> AnyObject? {
        var v: AnyObject?
        return AXUIElementCopyAttributeValue(e, name as CFString, &v) == .success ? v : nil
    }

    private static func frame(_ e: AXUIElement) -> CGRect? {
        guard let p = attr(e, kAXPositionAttribute), let s = attr(e, kAXSizeAttribute),
              CFGetTypeID(p) == AXValueGetTypeID(), CFGetTypeID(s) == AXValueGetTypeID() else { return nil }
        var at = CGPoint.zero, size = CGSize.zero
        guard AXValueGetValue(p as! AXValue, .cgPoint, &at), AXValueGetValue(s as! AXValue, .cgSize, &size) else { return nil }
        return CGRect(origin: at, size: size)
    }

    /// The icon view inside a window: a list Finder calls a collection.
    private static func iconList(in e: AXUIElement, depth: Int) -> AXUIElement? {
        let role = attr(e, kAXRoleAttribute) as? String
        if role == "AXList", attr(e, kAXSubroleAttribute) as? String == "AXCollectionList" { return e }
        // only the window's own frame is walked: split views and scroll areas, never the sidebar's rows
        guard depth < 5, role == "AXWindow" || role == "AXSplitGroup" || role == "AXScrollArea" || role == "AXGroup" else { return nil }
        for k in (attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(12) {
            if let l = iconList(in: k, depth: depth + 1) { return l }
        }
        return nil
    }

    private static func parent(_ e: AXUIElement, role: String) -> AXUIElement? {
        guard let p = attr(e, kAXParentAttribute), CFGetTypeID(p) == AXUIElementGetTypeID() else { return nil }
        let el = p as! AXUIElement
        return attr(el, kAXRoleAttribute) as? String == role ? el : nil
    }

    /// A selected entry is the picture itself or the cell around it.
    private static func image(_ e: AXUIElement) -> AXUIElement? {
        if attr(e, kAXRoleAttribute) as? String == "AXImage" { return e }
        return (attr(e, kAXChildrenAttribute) as? [AXUIElement] ?? []).prefix(4).first { attr($0, kAXRoleAttribute) as? String == "AXImage" }
    }
}
