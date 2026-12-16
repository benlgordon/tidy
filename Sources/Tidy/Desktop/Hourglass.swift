import AppKit
import TidyCore

/// Hourglass: drop a file on the notch with Control held, pick a time, and it's out of sight until
/// then. When the time comes it's back where it was (on the Desktop, at the same spot) with a note.
/// The files wait, untouched, in Tidy's own folder; Bring Back in Tidy's menu returns them at once.
@MainActor
final class Hourglass: NSObject {
    static let shared = Hourglass()

    private(set) lazy var ledger = HourglassLedger(directory: AppModel.shared.env.supportDir)
    private var timer: Timer?
    private var pending: [URL] = []

    var waitingCount: Int { ledger.waiting.count }

    func start() {
        guard timer == nil else { return }
        let t = Timer(timeInterval: 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.check() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        NSWorkspace.shared.notificationCenter.addObserver(self, selector: #selector(woke), name: NSWorkspace.didWakeNotification, object: nil)
        check()
    }

    @objc private func woke() { check() }

    private func check() {
        let due = ledger.due()
        if !due.isEmpty { bringBack(due.map(\.id), note: true) }
    }

    /// The times to pick from, as a menu at the pointer (right after a drop on the notch).
    func ask(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        pending = urls
        // once the drag has fully ended: a menu can't open inside it
        DispatchQueue.main.async {
            let menu = NSMenu()
            let head = NSMenuItem(title: urls.count == 1 ? "Bring \(urls[0].lastPathComponent) back" : "Bring \(urls.count) files back", action: nil, keyEquivalent: "")
            head.isEnabled = false
            menu.addItem(head)
            let f = DateFormatter(); f.dateFormat = "EEE h:mm a"
            for c in HourglassLedger.choices() {
                let it = NSMenuItem(title: "\(c.title)   \(f.string(from: c.date))", action: #selector(self.picked(_:)), keyEquivalent: "")
                it.target = self
                it.representedObject = c.date
                menu.addItem(it)
            }
            menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
            self.pending = []
        }
    }

    @objc private func picked(_ item: NSMenuItem) {
        guard let due = item.representedObject as? Date else { return }
        let urls = pending
        pending = []
        Task { await self.hide(urls, until: due) }
    }

    func hide(_ urls: [URL], until due: Date) async {
        let model = AppModel.shared
        let desk = model.env.desktop.standardizedFileURL.path
        var places: [String: CGPoint] = [:]
        if model.isRealDesktop(model.env.desktop), urls.contains(where: { $0.deletingLastPathComponent().standardizedFileURL.path == desk }) {
            let icons = await Task.detached { (try? DesktopLayout.icons().get()) ?? [] }.value
            for ic in icons { places[ic.name] = ic.point }
        }
        let ledger = self.ledger
        let onDesk = urls.filter { $0.deletingLastPathComponent().standardizedFileURL.path == desk }.map(\.lastPathComponent)
        let done = await Task.detached(priority: .userInitiated) {
            ledger.hide(urls, until: due, places: places.filter { onDesk.contains($0.key) })
        }.value
        guard !done.isEmpty else {
            HUD.shared.show(symbol: "hourglass", text: "Tidy left \(urls.count == 1 ? "it" : "them") in place", action: "", hold: 3, run: nil)
            return
        }
        let f = DateFormatter(); f.dateFormat = Calendar.current.isDateInToday(due) ? "h:mm a" : "EEE h:mm a"
        let what = done.count == 1 ? done[0].name : Fmt.count(done.count, "file")
        let ids = done.map(\.id)
        HUD.shared.show(symbol: "hourglass", text: "\(what) \u{00B7} back \(f.string(from: due))", action: "Undo", hold: 8) { [weak self] in
            self?.bringBack(ids, note: false)
        }
    }

    func bringAllBack() {
        let ids = ledger.waiting.map(\.id)
        guard !ids.isEmpty else {
            HUD.shared.show(symbol: "hourglass", text: "Nothing is waiting", action: "", hold: 2.5, run: nil)
            return
        }
        bringBack(ids, note: true)
    }

    private func bringBack(_ ids: [UUID], note: Bool) {
        let ledger = self.ledger
        let desk = AppModel.shared.env.desktop.standardizedFileURL.path
        let real = AppModel.shared.isRealDesktop(AppModel.shared.env.desktop)
        Task {
            let back = await Task.detached(priority: .userInitiated) { ledger.bringBack(ids) }.value
            guard !back.isEmpty else { return }
            // Desktop files return to their own spot, once Finder has seen them arrive
            let spots = back.compactMap { w, url -> DesktopLayout.Icon? in
                guard real, url.deletingLastPathComponent().path == desk, let x = w.x, let y = w.y else { return nil }
                return DesktopLayout.Icon(name: url.lastPathComponent, point: CGPoint(x: x, y: y))
            }
            if !spots.isEmpty {
                Task.detached(priority: .userInitiated) {
                    try? await Task.sleep(for: .milliseconds(700))
                    _ = DesktopLayout.setPositions(spots)
                }
            }
            guard note else { return }
            let text = back.count == 1 ? "\(back[0].1.lastPathComponent) is back" : "\(back.count) files are back"
            HUD.shared.show(symbol: "hourglass", text: text, file: back.count == 1 ? back[0].1 : nil, undo: nil)
        }
    }
}
