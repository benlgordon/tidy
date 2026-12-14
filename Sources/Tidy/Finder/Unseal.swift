import AppKit
import TidyCore
import os

/// The other half of Vacuum Seal: a zip opens and its files come back out beside it, in the folder
/// they were sealed in. The zip goes to the Trash; Undo trades them back. Nothing is overwritten:
/// a file whose name is taken comes out with a number.
@MainActor
enum Unseal {
    private static var busy = false
    private static let log = Logger(subsystem: "here.tidy.mac", category: "unseal")

    /// From the menu: the zips selected in Finder now.
    static func openSelection() {
        Task { open((await VacuumSeal.finderState())?.selection ?? []) }
    }

    static func open(_ urls: [URL]) {
        let zips = urls.map(\.standardizedFileURL).filter { $0.pathExtension.lowercased() == "zip" && FileManager.default.fileExists(atPath: $0.path) }
        guard !zips.isEmpty else {
            HUD.shared.show(symbol: "exclamationmark.triangle", text: "Select a zip in Finder first", action: "", hold: 4, run: nil)
            return
        }
        guard !busy else { return }
        busy = true
        let trasher = AppModel.shared.env.trasher
        Task {
            defer { busy = false }
            var done: [(zip: URL, inTrash: URL?, items: [URL])] = []
            for z in zips {
                if let r = await Task.detached(priority: .userInitiated, operation: { extract(z, trasher: trasher) }).value { done.append((z, r.inTrash, r.items)) }
            }
            guard let first = done.first else {
                HUD.shared.show(symbol: "exclamationmark.triangle", text: "Couldn't open that zip", action: "", hold: 4, run: nil)
                return
            }
            let n = done.reduce(0) { $0 + $1.items.count }
            log.info("unsealed \(done.count) zips, \(n) items")
            let text = done.count == 1 ? "\(first.zip.lastPathComponent) opened \u{00B7} \(Fmt.count(n, "item")) back" : "\(done.count) zips opened \u{00B7} \(Fmt.count(n, "item")) back"
            let undo = {
                let fm = FileManager.default
                for d in done {
                    // the zip comes back first: the files only go once it is there again
                    if let t = d.inTrash, !fm.fileExists(atPath: d.zip.path) { try? fm.moveItem(at: t, to: d.zip) }
                    guard fm.fileExists(atPath: d.zip.path) else { continue }
                    for it in d.items { _ = try? trasher.trash(it) }
                }
                HUD.shared.show(symbol: "arrow.uturn.backward", text: "Sealed again", undo: nil)
            }
            lastUndo = undo
            HUD.shared.show(symbol: "shippingbox", text: text, file: done.count == 1 && n == 1 ? first.items.first : nil, undo: undo)
            AppModel.shared.refreshSummary(force: true)
        }
    }

    private(set) static var lastUndo: (() -> Void)?

    /// Unzips into a hidden folder first, so a half-opened zip is never seen, then sets each thing beside the zip.
    nonisolated static func extract(_ zip: URL, trasher: Trasher) -> (items: [URL], inTrash: URL?)? {
        let fm = FileManager.default
        let parent = zip.deletingLastPathComponent()
        guard fm.isWritableFile(atPath: parent.path) else { return nil }
        let nest = parent.appendingPathComponent(".tidy-unseal-\(UUID().uuidString.prefix(8))")
        guard (try? fm.createDirectory(at: nest, withIntermediateDirectories: false)) != nil else { return nil }
        defer { try? fm.removeItem(at: nest) }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        p.arguments = ["-x", "-k", zip.path, nest.path]
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return nil }
        p.waitUntilExit()
        guard p.terminationStatus == 0 else { return nil }
        let inside = ((try? fm.contentsOfDirectory(at: nest, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? [])
            .filter { $0.lastPathComponent != "__MACOSX" }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var out: [URL] = []
        for it in inside {
            let to = Safety.uniqueURL(parent.appendingPathComponent(it.lastPathComponent))
            if (try? fm.moveItem(at: it, to: to)) != nil { out.append(to) }
        }
        guard !out.isEmpty else { return nil }
        let t = try? trasher.trash(zip)
        return (out, t ?? nil)
    }
}
