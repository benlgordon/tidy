import AppKit
import QuickLookThumbnailing
import TidyCore
import os

/// Vacuum Seal into Zip: the files selected in Finder become one zip beside them, with the seal
/// played over the Finder window (or the Desktop) they are in. The originals stay unless the
/// setting says to move them to the Trash; Undo takes the zip away and puts them back.
@MainActor
enum VacuumSeal {
    private static var busy = false
    private static let log = Logger(subsystem: "here.tidy.mac", category: "seal")

    /// What Finder has selected and where its windows are.
    struct FinderState {
        var selection: [URL] = []
        /// Front to back: the folder each window shows and its frame, in global points from the bottom left.
        var windows: [(folder: URL, frame: CGRect)] = []
    }

    /// From the menu: whatever is selected in Finder now.
    static func sealSelection() {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            let state = await finderState()
            guard let state else {
                HUD.shared.show(symbol: "exclamationmark.triangle", text: "Tidy couldn't ask Finder what's selected", action: "", hold: 4, run: nil)
                return
            }
            await seal(state.selection, state: state)
        }
    }

    /// From Finder's Services menu: these files.
    static func seal(_ urls: [URL]) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            await seal(urls, state: await finderState() ?? FinderState())
        }
    }

    // MARK: the work

    private static func seal(_ urls: [URL], state: FinderState) async {
        let fm = FileManager.default
        let items = urls.map(\.standardizedFileURL).filter { fm.fileExists(atPath: $0.path) }
        guard !items.isEmpty else {
            HUD.shared.show(symbol: "exclamationmark.triangle", text: "Select files in Finder first", action: "", hold: 4, run: nil)
            return
        }
        guard let parent = ZipSeal.parent(of: items), fm.isWritableFile(atPath: parent.path) else {
            HUD.shared.show(symbol: "exclamationmark.triangle", text: "Those files aren't in one folder Tidy can write to", action: "", hold: 4, run: nil)
            return
        }
        let name = ZipSeal.archiveName(items: items) { fm.fileExists(atPath: parent.appendingPathComponent($0).path) }
        let archive = parent.appendingPathComponent(name)
        // the sealed packet itself is what's left: it becomes the zip's icon
        var shown = Array(items.prefix(SealStage.most))
        // icon view: where Finder draws each of them, and whether they sit in a tidy grid
        var found: FinderIcons.Found?, grid: Int?
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        if parent.path != AppModel.shared.env.desktop.standardizedFileURL.path, let first = shown.first,
           let f = await Task.detached(operation: { FinderIcons.selection(holding: first, top: top) }).value {
            let frames = shown.compactMap { f.frames[$0.path] }
            if frames.count == shown.count, frames.allSatisfy({ f.area.contains(CGPoint(x: $0.midX, y: $0.midY)) }) {
                found = f
                if items.count == shown.count, let g = SealStage.grid(of: frames.map { CGPoint(x: $0.midX, y: $0.midY) }, size: frames[0].width) {
                    shown = g.order.map { shown[$0] }
                    grid = g.cols
                }
            }
        }
        let bag = AppModel.shared.sealBagIcon ? SealStage.bagIcon(images: await pictures(shown, size: 160), cols: grid) : nil
        let stage = await makeStage(shown: shown, parent: parent, state: state, bag: bag, found: found, grid: grid)
        var showOver: Task<Void, Never>?
        if let stage {
            let onDesktop = stage.setup.area == nil
            showOver = Task {
                await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
                    stage.play(below: onDesktop) { c.resume() }
                }
            }
        }

        let result = await Task.detached(priority: .userInitiated) { run(items: items, parent: parent, name: name) }.value
        guard case .success(let made) = result else {
            stage?.cancel()
            if case .failure(let why) = result { log.error("seal failed: \(why.text, privacy: .public)") }
            HUD.shared.show(symbol: "exclamationmark.triangle", text: "Couldn't make the zip", action: "", hold: 4, run: nil)
            return
        }
        let sizes = (before: made.before, after: made.after)

        // the zip is whole (still under a hidden name): now the files can go into it for real
        if let bag { NSWorkspace.shared.setIcon(bag, forFile: made.file.path, options: []) }
        // where, in Finder's own terms, the middle of the packet is: one of the files says how Finder's
        // places map to the screen, while it is still there
        var spot: CGPoint?
        if let stage, stage.setup.holdAir, let first = shown.first, let f = found?.frames[first.path],
           let p = await Task.detached(operation: { finderPlace(of: first) }).value {
            let c = stage.setup.center
            spot = CGPoint(x: (p.x + c.x - f.midX).rounded(), y: (p.y + f.midY - c.y).rounded())
        }
        // through Tidy's own way to the Trash, which also works where the Desktop is in iCloud
        var trashed: [(from: URL, to: URL)] = []
        var stayed = 0, untracked = 0
        if AppModel.shared.sealTrashesOriginals {
            let trasher = AppModel.shared.env.trasher
            for it in items {
                do {
                    if let to = try trasher.trash(it) { trashed.append((it, to)) } else { untracked += 1 }
                } catch {
                    stayed += 1
                    log.error("seal: \(it.lastPathComponent, privacy: .public) stayed: \(error.localizedDescription, privacy: .public)")
                }
            }
        }
        // they have left the window, so the air goes out; the zip takes its name as the packet pulls tight
        if let stage, stage.setup.holdAir {
            stage.airReady()
            try? await Task.sleep(for: .seconds(stage.untilTight()))
        }
        // the zip comes into being under the tight packet, exactly where it will shrink to: Finder itself
        // puts it there, so it is never seen anywhere else first
        var placed = false
        if let spot {
            // it shrinks right where it is, into the picture the zip will wear; only then is the zip itself there
            if let stage {
                stage.landing = stage.setup.center
                stage.landSize = stage.setup.startSize ?? stage.setup.iconSize
                stage.zipReady()
                try? await Task.sleep(for: .seconds(SealStage.T.fly))
            }
            let from = made.file
            placed = await Task.detached { finderMove(from, into: parent, at: spot) }.value && fm.fileExists(atPath: archive.path)
        }
        let nest = made.file.deletingLastPathComponent()
        defer { try? fm.removeItem(at: nest) }
        do { if !placed { try fm.moveItem(at: made.file, to: archive) } } catch {
            stage?.cancel()
            for t in trashed { try? fm.moveItem(at: t.to, to: t.from) }
            HUD.shared.show(symbol: "exclamationmark.triangle", text: "Couldn't make the zip", action: "", hold: 4, run: nil)
            return
        }
        // the zip's own icon where the packet ends (Desktop)
        if let land = stage?.setup.landing, let primary = NSScreen.screens.first {
            let spot = CGPoint(x: land.x - primary.frame.minX, y: primary.frame.maxY - land.y)
            Task.detached { place(name, at: spot) }
        }
        // in a window the zip is selected now, so Finder says where its icon is and the packet can fly to it
        let inWindow = stage?.setup.area != nil
        if inWindow, !placed {
            await select(archive)
            for _ in 0..<(stage?.landing == nil ? 8 : 0) {
                if let f = await Task.detached(operation: { FinderIcons.selection(holding: archive, top: top) }).value?.frames[archive.path] {
                    stage?.landing = CGPoint(x: f.midX, y: f.midY)
                    stage?.landSize = f.width
                    break
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        stage?.zipReady()
        await showOver?.value
        if !inWindow { await select(archive) }

        var text = "\(name) \u{00B7} \(ZipSeal.sizes(before: sizes.before, after: sizes.after))"
        if stayed > 0 { text += " \u{00B7} \(Fmt.count(stayed, "file")) stayed" }
        HUD.shared.show(symbol: "archivebox", text: text, file: archive) {
            // the zip only goes once every file is back: it is never the last copy thrown away
            var back = 0
            for t in trashed where !fm.fileExists(atPath: t.from.path) && (try? fm.moveItem(at: t.to, to: t.from)) != nil { back += 1 }
            if back == trashed.count && untracked == 0 {
                _ = try? AppModel.shared.env.trasher.trash(archive)
            } else {
                HUD.shared.show(symbol: "exclamationmark.triangle", text: "Some files are still in the Trash. The zip was kept", action: "", hold: 5, run: nil)
            }
        }
    }

    struct Failure: Error { let text: String }

    /// Zips into a hidden name first, so Finder never shows half a zip, then gives it its name.
    nonisolated private static func run(items: [URL], parent: URL, name: String) -> Result<(before: Int64, after: Int64, file: URL), Failure> {
        let fm = FileManager.default
        // under its real name inside a hidden folder, so Finder can move it into place as it is
        let nest = ".tidy-seal-\(UUID().uuidString.prefix(8))"
        guard (try? fm.createDirectory(at: parent.appendingPathComponent(nest), withIntermediateDirectories: false)) != nil else {
            return .failure(Failure(text: "couldn't make room for the zip"))
        }
        let temp = nest + "/" + name
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/zip")
        p.currentDirectoryURL = parent
        p.arguments = ZipSeal.arguments(archive: temp, items: items)
        let err = Pipe()
        p.standardOutput = FileHandle.nullDevice
        p.standardError = err
        do { try p.run() } catch {
            try? fm.removeItem(at: parent.appendingPathComponent(nest))
            return .failure(Failure(text: "zip didn't start"))
        }
        let said = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        let made = parent.appendingPathComponent(temp)
        guard p.terminationStatus == 0, fm.fileExists(atPath: made.path) else {
            try? fm.removeItem(at: parent.appendingPathComponent(nest))
            return .failure(Failure(text: "zip exit \(p.terminationStatus) \(said.prefix(200))"))
        }
        let after = ((try? fm.attributesOfItem(atPath: made.path))?[.size] as? NSNumber)?.int64Value ?? 0
        return .success((bytes(of: items), after, made))
    }

    /// Where Finder has a file's icon, in its own terms for the folder's window.
    nonisolated private static func finderPlace(of file: URL) -> CGPoint? {
        let src = """
        on run argv
            set f to (POSIX file (item 1 of argv)) as alias
            tell application "Finder" to set p to position of (item f)
            return ((item 1 of p) as text) & "," & ((item 2 of p) as text)
        end run
        """
        guard case .success(let out) = FinderScript.run(src, args: [file.path]) else { return nil }
        let n = out.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ",").compactMap { Double($0) }
        return n.count == 2 && n[0] >= 0 ? CGPoint(x: n[0], y: n[1]) : nil
    }

    /// Has Finder move a file into a folder with its icon at `spot`, and select it.
    nonisolated private static func finderMove(_ file: URL, into folder: URL, at spot: CGPoint) -> Bool {
        let src = """
        on run argv
            set f to (POSIX file (item 1 of argv)) as alias
            set d to (POSIX file (item 2 of argv)) as alias
            tell application "Finder"
                set r to move f to d positioned at {{(item 3 of argv) as integer, (item 4 of argv) as integer}}
                try
                    set selection to {r}
                end try
            end tell
            return "ok"
        end run
        """
        if case .success = FinderScript.run(src, args: [file.path, folder.path, String(Int(spot.x)), String(Int(spot.y))]) { return true }
        return false
    }

    nonisolated private static func bytes(of items: [URL]) -> Int64 {
        let fm = FileManager.default
        var total: Int64 = 0
        for it in items {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: it.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let e = fm.enumerator(at: it, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey])
                while let f = e?.nextObject() as? URL {
                    let v = try? f.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                    if v?.isRegularFile == true { total += Int64(v?.fileSize ?? 0) }
                }
            } else {
                total += ((try? fm.attributesOfItem(atPath: it.path))?[.size] as? NSNumber)?.int64Value ?? 0
            }
        }
        return total
    }

    // MARK: where it plays

    private static func makeStage(shown: [URL], parent: URL, state: FinderState, bag: NSImage?, found: FinderIcons.Found?, grid: Int?) async -> SealStage? {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return nil }
        let zip = bag ?? NSWorkspace.shared.icon(for: UTTypeBox.type("public.zip-archive"))
        let desktop = AppModel.shared.env.desktop.standardizedFileURL

        // a Finder window showing the folder: the seal plays in the middle of it
        if let w = state.windows.first(where: { $0.folder.standardizedFileURL.path == parent.path }),
           let screen = NSScreen.screens.first(where: { $0.frame.contains(CGPoint(x: w.frame.midX, y: w.frame.midY)) }),
           w.frame.width >= 260, w.frame.height >= 240 {
            // icon view: the copies lift off the icons themselves and the bag closes where they are
            if let found, found.area.width >= 220, found.area.height >= 200 {
                let frames = shown.compactMap { found.frames[$0.path] }
                if frames.count == shown.count {
                    let starts = frames.map { CGPoint(x: $0.midX, y: $0.midY) }
                    if let grid {
                        // a tidy grid: sealed right where it sits, at the size Finder shows it. When the files
                        // go into the zip for real nothing is dimmed (in Dark Mode, which the plastic is drawn for)
                        let trash = AppModel.shared.sealTrashesOriginals
                        let gone = trash && NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
                        let xs = starts.map(\.x), ys = starts.map(\.y), size = frames[0].width
                        let images = await pictures(shown, size: size)
                        return SealStage(.init(screen: screen.frame, area: found.area, starts: starts,
                                               center: CGPoint(x: (xs.min()! + xs.max()!) / 2, y: (ys.min()! + ys.max()!) / 2), iconSize: size,
                                               images: images, zip: zip, landing: nil, scale: screen.backingScaleFactor,
                                               window: found.window, startSize: size, gridCols: grid, dim: !gone, holdAir: trash))
                    }
                    let place = SealStage.placement(starts: starts, area: found.area, wanted: 88)
                    let images = await pictures(shown, size: place.size)
                    return SealStage(.init(screen: screen.frame, area: found.area, starts: starts, center: place.center, iconSize: place.size,
                                           images: images, zip: zip, landing: nil, scale: screen.backingScaleFactor,
                                           window: found.window, startSize: frames[0].width))
                }
            }
            // any other view: in the middle of the window, the toolbar left out
            let body = CGRect(x: w.frame.minX, y: w.frame.minY, width: w.frame.width, height: w.frame.height - 52)
            let size = SealStage.iconSize(fitting: body.size, count: shown.count, wanted: 88)
            let images = await pictures(shown, size: size)
            return SealStage(.init(screen: screen.frame, area: w.frame, starts: nil, center: CGPoint(x: body.midX, y: body.midY),
                                   iconSize: size, images: images, zip: zip, landing: nil, scale: screen.backingScaleFactor))
        }
        // on the Desktop: the copies lift off the icons themselves
        if parent.path == desktop.path, let primary = NSScreen.screens.first {
            let found = await Task.detached { DesktopLayout.icons() }.value
            guard case .success(let all) = found else { return nil }
            let byName = Dictionary(all.map { ($0.name, $0.point) }, uniquingKeysWith: { a, _ in a })
            let f = primary.frame
            let starts = shown.compactMap { byName[$0.lastPathComponent] }.map { CGPoint(x: f.minX + $0.x, y: f.maxY - $0.y) }
            guard starts.count == shown.count else { return nil }
            let size = DesktopFlight.finderIconSize()
            // the bag forms where the files are, kept clear of the screen's edges
            let cx = starts.map(\.x).reduce(0, +) / CGFloat(starts.count), cy = starts.map(\.y).reduce(0, +) / CGFloat(starts.count)
            let reach = size * 2.9
            let center = CGPoint(x: min(max(cx, f.minX + reach), f.maxX - reach), y: min(max(cy, f.minY + reach), f.maxY - reach - 30))
            let images = await pictures(shown, size: size)
            return SealStage(.init(screen: f, area: nil, starts: starts, center: center, iconSize: size, images: images, zip: zip,
                                   landing: center, scale: primary.backingScaleFactor))
        }
        return nil
    }

    /// What Finder shows for each: its preview if one is ready within a second, else its icon.
    static func pictures(_ items: [URL], size: CGFloat) async -> [NSImage] {
        let box = DesktopFlight.PictureBox()
        for it in items {
            Task.detached(priority: .userInitiated) {
                let req = QLThumbnailGenerator.Request(fileAt: it, size: CGSize(width: size, height: size), scale: 2, representationTypes: .all)
                // no preview: its icon, at once, so nothing waits on it
                let img = (try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: req))?.nsImage
                await MainActor.run { box.images[it.path] = img ?? NSWorkspace.shared.icon(forFile: it.path) }
            }
        }
        for _ in 0..<16 {
            if box.images.count >= items.count { break }
            try? await Task.sleep(for: .milliseconds(50))
        }
        return items.map { box.images[$0.path] ?? NSWorkspace.shared.icon(forFile: $0.path) }
    }

    // MARK: Finder

    static func finderState() async -> FinderState? {
        let src = """
        set nl to (ASCII character 10)
        set sep to (ASCII character 9)
        set su to {}
        set wu to {}
        set wb to {}
        tell application "Finder"
            try
                repeat with i in (get selection)
                    set end of su to (URL of i)
                end repeat
            end try
            set c to count of Finder windows
            repeat with k from 1 to c
                set w to Finder window k
                try
                    set u to URL of (target of w)
                    set b to bounds of w
                    set end of wu to u
                    set end of wb to b
                end try
            end repeat
        end tell
        set out to ""
        repeat with u in su
            set out to out & "S" & sep & (u as text) & nl
        end repeat
        repeat with k from 1 to (count of wu)
            set b to item k of wb
            set out to out & "W" & sep & ((item k of wu) as text) & sep & ((item 1 of b) as text) & "," & ((item 2 of b) as text) & "," & ((item 3 of b) as text) & "," & ((item 4 of b) as text) & nl
        end repeat
        return out
        """
        let got = await Task.detached { FinderScript.run(src) }.value
        guard case .success(let text) = got else { return nil }
        let top = NSScreen.screens.first?.frame.maxY ?? 0
        return parse(text, top: top)
    }

    /// Finder's lines into URLs and frames. Finder counts down from the top of the main screen.
    static func parse(_ text: String, top: CGFloat) -> FinderState {
        var s = FinderState()
        for line in text.split(separator: "\n") {
            let f = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
            guard f.count >= 2, let u = URL(string: f[1]), u.isFileURL else { continue }
            if f[0] == "S" { s.selection.append(u) }
            if f[0] == "W", f.count >= 3 {
                let n = f[2].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                guard n.count == 4 else { continue }
                s.windows.append((u, CGRect(x: n[0], y: top - n[3], width: n[2] - n[0], height: n[3] - n[1])))
            }
        }
        return s
    }

    /// Selects the new zip where it is, without bringing a new window up.
    private static func select(_ archive: URL) async {
        let src = """
        on run argv
            set f to (POSIX file (item 1 of argv)) as alias
            tell application "Finder"
                try
                    set selection to {f}
                end try
            end tell
        end run
        """
        await Task.detached {
            // Finder needs a moment to notice the file
            for _ in 0..<6 {
                if case .success = FinderScript.run(src, args: [archive.path]) { return }
                try? await Task.sleep(for: .milliseconds(300))
            }
        }.value
    }

    /// Puts the zip's Desktop icon where the packet was, once Finder knows the file.
    nonisolated private static func place(_ name: String, at spot: CGPoint) {
        for _ in 0..<10 {
            _ = FinderScript.run(#"tell application "Finder" to update desktop"#)
            if case .success(let all) = DesktopLayout.icons(), all.contains(where: { $0.name == name }) {
                _ = DesktopLayout.setPositions([DesktopLayout.Icon(name: name, point: spot)])
                return
            }
            Thread.sleep(forTimeInterval: 0.25)
        }
    }
}

/// Finder's right-click menu, Services: Vacuum Seal into Zip, Unseal with Tidy, Swish into Trash (declared in Info.plist).
final class SealService: NSObject {
    @objc func vacuumSeal(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let urls = (pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        MainActor.assumeIsolated { VacuumSeal.seal(urls) }
    }

    /// Services > Unseal with Tidy, on a zip.
    @objc func unseal(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let urls = (pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        MainActor.assumeIsolated { Unseal.open(urls) }
    }

    /// Services > Swish into Trash.
    @objc func swish(_ pboard: NSPasteboard, userData: String, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        let urls = (pboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]) ?? []
        MainActor.assumeIsolated { Swish.shoot(urls) }
    }
}
