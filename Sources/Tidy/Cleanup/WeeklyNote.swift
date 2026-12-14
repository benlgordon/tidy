import AppKit
import TidyCore

/// Once a week the notch says what could go from Downloads (installers already installed, zips
/// already unzipped, duplicates, unfinished downloads) and offers one button. Nothing happens
/// without that click, everything goes to the Trash, and the note that follows has Undo.
@MainActor
enum WeeklyNote {
    static let every: TimeInterval = 7 * 86_400
    private static var timer: Timer?
    private static var looking = false

    static func start() {
        let d = AppModel.shared.env.defaults
        // the first one comes a week after Tidy first runs, not on day one
        if d.object(forKey: "weeklyNoteAt") == nil { d.set(Date().timeIntervalSince1970, forKey: "weeklyNoteAt") }
        timer?.invalidate()
        let t = Timer(timeInterval: 1800, repeats: true) { _ in MainActor.assumeIsolated { Task { await offer() } } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { Task { await offer() } }
    }

    /// What the note would say now: how many, how big, and the plan that clears them.
    static func look() async -> (plan: CleanupPlan, count: Int, bytes: Int64, duplicates: Int)? {
        let root = AppModel.shared.env.downloads, apps = AppModel.shared.env.appDirs
        guard let scan = await Task.detached(priority: .utility, operation: { try? TidyCore.Scanner(appDirs: apps).scan(root) }).value else { return nil }
        var plan = CleanupPlan(scan: scan)
        // only the clearing: nothing is sorted into folders by this note
        for it in scan.items where plan.decisions[it.id] != .trash { plan.excluded.insert(it.id) }
        let going = plan.toTrash
        guard !going.isEmpty else { return nil }
        return (plan, going.count, plan.trashBytes, going.filter { $0.flag?.isDuplicate == true }.count)
    }

    static func offer(force: Bool = false) async {
        let model = AppModel.shared, d = model.env.defaults
        guard force || (model.weeklyNote && Date().timeIntervalSince1970 - d.double(forKey: "weeklyNoteAt") >= every) else { return }
        guard !looking else { return }
        looking = true
        defer { looking = false }
        guard let found = await look() else {
            d.set(Date().timeIntervalSince1970, forKey: "weeklyNoteAt")
            if force { HUD.shared.show(symbol: "checkmark.circle", text: "Nothing to clear from Downloads", action: "", hold: 3, run: nil) }
            return
        }
        let what = found.duplicates == found.count ? Fmt.count(found.count, "duplicate")
                 : found.duplicates == 0 ? Fmt.count(found.count, "old download") : "\(Fmt.count(found.count, "old download")) and duplicates"
        let text = "\(what) in Downloads can go"
        let detail = "\(ByteCountFormatter.string(fromByteCount: found.bytes, countStyle: .file)) \u{00B7} to the Trash, with Undo"
        let run: () async -> String? = { await clear(found.plan); return nil }
        // shown, or the notch is busy or off: then it waits for the next look
        if Notch.shared.ask(text: text, detail: detail, primary: "Clear", action: run) {
            d.set(Date().timeIntervalSince1970, forKey: "weeklyNoteAt")
        } else if force || !Notch.shared.isOn {
            d.set(Date().timeIntervalSince1970, forKey: "weeklyNoteAt")
            HUD.shared.show(symbol: "sparkles", text: text, action: "Clear", hold: 12, run: { Task { await clear(found.plan) } })
        }
    }

    @discardableResult
    static func clear(_ plan: CleanupPlan) async -> Run? {
        let model = AppModel.shared
        let mover = Mover(root: model.env.downloads, trasher: model.env.trasher)
        let res = await Task.detached(priority: .userInitiated) { Cleanup.apply(plan, mover: mover, confirm: DuplicateCheck.confirm) }.value
        guard !res.ops.isEmpty else {
            HUD.shared.show(symbol: "checkmark.circle", text: "Nothing to clear from Downloads", action: "", hold: 3, run: nil)
            return nil
        }
        let line = "\(Fmt.trashCount(res.trashed, duplicates: res.duplicates)) to the Trash"
        let run = Run(kind: .cleanup, title: "Cleared Downloads \u{00B7} \(line)", root: model.env.downloads.path, ops: res.ops)
        model.record(run)
        model.refreshSummary(force: true)
        HUD.shared.show(symbol: "trash", text: line, action: "Undo", hold: 8) { AppModel.shared.undo(run) }
        return run
    }
}
