import AppKit
import SwiftUI

/// Tidy in the menu bar. Click: the Tidy panel drops down (switches, what's waiting, recent).
/// Right-click (or Control-click): a plain menu of things to do right now, Tidy Desktop first.
/// SwiftUI's MenuBarExtra can't tell the two clicks apart, so this is a regular status item with
/// its own panel and menu.
@MainActor
final class StatusItemController: NSObject, NSMenuDelegate, NSWindowDelegate {
    static let shared = StatusItemController()
    private var item: NSStatusItem?
    private var panel: StatusPanel?
    private var outsideClicks: Any?

    func install() {
        guard item == nil else { return }
        let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        if let b = it.button {
            b.image = Brand.menuBarImage
            b.setAccessibilityLabel("Tidy")
            b.target = self
            b.action = #selector(clicked(_:))
            b.sendAction(on: [.leftMouseDown, .rightMouseDown])
        }
        item = it
    }

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let e = NSApp.currentEvent
        if e?.type == .rightMouseDown || e?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            togglePanel()
        }
    }

    // MARK: right-click menu

    static func makeMenu() -> NSMenu {
        let m = NSMenu()
        m.addItem(DockMenuItem("Tidy Desktop") { AppModel.shared.tidyDesktopNow() })
        m.addItem(DockMenuItem("Tidy Downloads") { DownloadsNow.run() })
        m.addItem(DockMenuItem("Tidy Storage") { WindowManager.shared.showStorage() })
        m.addItem(DockMenuItem("Tidy Notes") { WindowManager.shared.showNotes() })
        m.addItem(DockMenuItem("Merge Finder Windows") { AppModel.shared.tidyWindows() })
        m.addItem(.separator())
        for t in Tool.all where t.title != "Merge Windows" && t.title != "Tidy Notes" { m.addItem(DockMenuItem(t.title) { t.run() }) }
        m.addItem(.separator())
        m.addItem(DockMenuItem("Quit Tidy") { NSApp.terminate(nil) })
        return m
    }

    private func showMenu() {
        closePanel()
        guard let it = item else { return }
        let m = Self.makeMenu()
        m.delegate = self
        // the system's own way to drop a menu from a status item (position, highlight, dark appearance)
        it.menu = m
        it.button?.performClick(nil)
    }

    nonisolated func menuDidClose(_ menu: NSMenu) {
        // the next left click opens the panel again, not the menu
        MainActor.assumeIsolated { item?.menu = nil }
    }

    // MARK: click panel

    private func togglePanel() {
        if let p = panel, p.isVisible { closePanel(); return }
        guard let button = item?.button, let bw = button.window else { return }
        let screen = NSScreen.screens.first { $0.frame.intersects(bw.frame) } ?? NSScreen.main
        let p = Self.makePanel(room: (screen?.visibleFrame.height ?? 800) - 12)
        p.delegate = self
        panel = p
        let anchor = bw.convertToScreen(button.convert(button.bounds, to: nil))
        place(p, under: anchor)
        p.makeKeyAndOrderFront(nil)
        button.highlight(true)
        // a click anywhere else closes it, like a menu
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { _ in
            MainActor.assumeIsolated { StatusItemController.shared.closePanel() }
        }
    }

    /// The panel at its own height, or scrolling inside `room` on a screen too short for it.
    static func makePanel(room: CGFloat) -> StatusPanel {
        func host(_ height: CGFloat?) -> NSHostingController<AnyView> {
            NSHostingController(rootView: AnyView(PanelSurface {
                if let height { ScrollView { MenuContent() }.frame(width: 330, height: height) } else { MenuContent() }
            }.environment(AppModel.shared)))
        }
        // measured once as it opens, then fixed: a window that keeps re-fitting its SwiftUI content can
        // loop AppKit's layout until it throws
        var h = host(nil)
        var fitted = h.view.fittingSize
        if fitted.height > room { h = host(room); fitted = NSSize(width: 330, height: room) }
        h.sizingOptions = []
        let p = StatusPanel(contentViewController: h)
        if fitted.width > 0 && fitted.height > 0 { p.setContentSize(fitted) }
        return p
    }

    #if TIDY_DEV
    /// The panel drawn into pictures, never put on screen: at its own height, and on a short screen.
    static func preview(to out: URL) {
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        for (name, room) in [("full", CGFloat(850)), ("short", 560)] {
            for dark in [false, true] {
                let p = makePanel(room: room)
                p.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                p.backgroundColor = .windowBackgroundColor
                p.contentView?.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.6))
                print(name, dark ? "dark" : "light", p.frame.size, "recent", AppModel.shared.recent.count)
                PanelPreview.save(p, to: out.appendingPathComponent("menu-\(name)-\(dark ? "dark" : "light").png"))
            }
        }
        for m in NSApp.mainMenu?.items ?? [] { print("menu bar:", m.title, "|", m.submenu?.items.map(\.title).joined(separator: ", ") ?? "") }
        print("right-click:", makeMenu().items.map { $0.isSeparatorItem ? "---" : $0.title }.joined(separator: " | "))
    }
    #endif

    /// Under the icon, its right edge kept on screen, 4 pt below the menu bar.
    private func place(_ p: NSPanel, under anchor: NSRect) {
        let size = p.frame.size
        let screen = NSScreen.screens.first { $0.frame.contains(anchor.origin) } ?? NSScreen.main
        let vf = screen?.visibleFrame ?? .zero
        var x = anchor.midX - 22
        x = min(x, vf.maxX - size.width - 6)
        x = max(x, vf.minX + 6)
        p.setFrameTopLeftPoint(NSPoint(x: x, y: anchor.minY - 4))
    }

    func closePanel() {
        if let m = outsideClicks { NSEvent.removeMonitor(m); outsideClicks = nil }
        panel?.orderOut(nil)
        panel = nil
        item?.button?.highlight(false)
    }

    nonisolated func windowDidResignKey(_ notification: Notification) {
        // opening Settings, a cleanup or another app closes it, as a menu bar panel does
        MainActor.assumeIsolated { closePanel() }
    }

    nonisolated func windowDidResize(_ notification: Notification) {
        // the content grew or shrank (Recent filled in): keep the top edge under the menu bar
        MainActor.assumeIsolated {
            guard let p = panel, let button = item?.button, let bw = button.window else { return }
            place(p, under: bw.convertToScreen(button.convert(button.bounds, to: nil)))
        }
    }
}

/// The drop-down's window: no title bar, takes typing without bringing Tidy's other windows forward.
final class StatusPanel: NSPanel {
    init(contentViewController vc: NSViewController) {
        super.init(contentRect: NSRect(x: 0, y: 0, width: 330, height: 300),
                   styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView], backing: .buffered, defer: false)
        contentViewController = vc
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary, .ignoresCycle]
    }
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { StatusItemController.shared.closePanel() }
}

/// The menu material behind the panel's content, with the rounded corners of a menu bar panel.
struct PanelSurface<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .background(MenuMaterial())
            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
    }
}

struct MenuMaterial: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .menu
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) {}
}
