import AppKit
import ApplicationServices

/// Where Finder draws the selected files' icons in an icon-view window, asked through Accessibility
/// (Finder's own scripting can't say: its positions ignore how far the window is scrolled).
@MainActor
enum FinderIcons {
    struct Found {
        /// Each selected file's icon on screen (AppKit's coordinates), by path.
        var frames: [String: CGRect] = [:]
        /// The part of the window that shows the files.
        var area: CGRect
        var window: CGRect
    }

    /// The icon-view window whose selection holds `url`, with every selected icon's place.
    static func selection(holding url: URL) -> Found? {
        guard AXIsProcessTrusted(), let primary = NSScreen.screens.first,
              let finder = NSRunningApplication.runningApplications(withBundleIdentifier: "com.apple.finder").first else { return nil }
        let app = AXUIElementCreateApplication(finder.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.5)
        let flip = { (r: CGRect) in CGRect(x: r.minX, y: primary.frame.maxY - r.maxY, width: r.width, height: r.height) }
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
