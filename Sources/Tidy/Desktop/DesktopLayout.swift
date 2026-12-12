import AppKit
import os
import TidyCore

/// Where Finder shows each Desktop icon, and lining them up. Finder owns the Desktop's icon positions,
/// so everything here goes through Finder's own scripting (Tidy already asks to control Finder for
/// merging windows). Positions are Finder's: points from the top-left of the main display.
///
/// Lining up: Finder's own "Clean Up By Name" snaps every icon into its grid (it knows the icon size,
/// the label size, the widgets and any disks on the Desktop). Tidy reads the slots that gives, then
/// puts its own folders first, top right, the way they appear in Tidy, and everything else after
/// them by name, filling down each column from the right like Finder does.
enum DesktopLayout {
    struct Icon: Equatable {
        let name: String
        let point: CGPoint
    }

    /// Tidy's folders, in the order Tidy lists them.
    static var tidyFolderOrder: [String] { Category.allCases.map(\.folderName) }

    // MARK: reading

    /// Every Desktop icon Finder knows about, with its position. Raw values come out of Finder and are
    /// turned into text outside its tell block: Finder on macOS 27 refuses to coerce them itself.
    static func icons() -> Result<[Icon], FinderScriptError> {
        let src = """
        set nl to (ASCII character 10)
        set sep to (ASCII character 9)
        tell application "Finder"
            set ns to name of every item of desktop
            set ps to desktop position of every item of desktop
        end tell
        set out to ""
        repeat with k from 1 to (count of ns)
            set p to item k of ps
            set out to out & (item k of ns) & sep & ((item 1 of p) as text) & "," & ((item 2 of p) as text) & nl
        end repeat
        return out
        """
        return FinderScript.run(src).map { text in
            text.split(separator: "\n").compactMap { line -> Icon? in
                let f = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
                guard f.count == 2 else { return nil }
                let xy = f[1].split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
                guard xy.count == 2 else { return nil }
                return Icon(name: String(f[0]), point: CGPoint(x: xy[0], y: xy[1]))
            }
        }
    }

    // MARK: lining up

    /// Lines up every Desktop icon: Tidy's folders first, then folders, then files, by name.
    /// Returns where each one went, or why it couldn't.
    @discardableResult
    static func lineUp(desktop: URL) -> Result<[Icon], FinderScriptError> {
        // Finder's grid, with every icon snapped into it
        if case .failure(let e) = FinderScript.run(#"tell application "Finder" to clean up window of desktop by name"#) { return .failure(e) }
        let snapped: [Icon]
        switch icons() {
        case .success(let i): snapped = i
        case .failure(let e): return .failure(e)
        }
        let plan = assign(snapped, desktop: desktop)
        if plan.isEmpty { return .success(snapped) }
        if case .failure(let e) = setPositions(plan) { return .failure(e) }
        return .success(plan)
    }

    /// Lining up right after Tidy has moved files. Finder learns about the moves a moment later, and
    /// a folder it hasn't noticed yet gets no slot: it then turns up wherever there was room, and it
    /// took a second Tidy Desktop to put it in line. So this waits until Finder shows what is really
    /// on the Desktop, lines up, and checks that everything stayed where it was put (one more pass if
    /// something arrived late).
    @discardableResult
    static func lineUpSettled(desktop: URL) -> Result<[Icon], FinderScriptError> {
        waitForFinder(desktop: desktop)
        var result = lineUp(desktop: desktop)
        for _ in 0..<2 {
            guard case .success(let placed) = result, !placed.isEmpty else { break }
            Thread.sleep(forTimeInterval: 0.35)
            guard case .success(let now) = icons(), !inPlace(placed, now: now) else { break }
            waitForFinder(desktop: desktop, limit: 1.5)
            result = lineUp(desktop: desktop)
        }
        return result
    }

    /// What is on the Desktop that Finder shows as an icon: no hidden files.
    static func visibleNames(desktop: URL) -> Set<String> {
        let urls = (try? FileManager.default.contentsOfDirectory(at: desktop, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
        return Set(urls.map { $0.lastPathComponent.precomposedStringWithCanonicalMapping })
    }

    /// Finder has caught up when it shows every item that is on the Desktop and none that has left
    /// (disks on the Desktop are Finder's own icons, with no file behind them).
    static func caughtUp(finder: [String], disk: Set<String>, volumes: Set<String>) -> Bool {
        let shown = Set(finder.map(\.precomposedStringWithCanonicalMapping))
        return disk.isSubset(of: shown) && shown.subtracting(disk).isSubset(of: volumes)
    }

    /// Every icon is where the line-up put it, and there is no icon the line-up didn't know about.
    static func inPlace(_ placed: [Icon], now: [Icon]) -> Bool {
        let want = Dictionary(placed.map { ($0.name, $0.point) }, uniquingKeysWith: { a, _ in a })
        return now.allSatisfy { icon in
            guard let p = want[icon.name] else { return false }
            return abs(p.x - icon.point.x) <= 2 && abs(p.y - icon.point.y) <= 2
        }
    }

    private static func waitForFinder(desktop: URL, limit: TimeInterval = 4) {
        // a nudge, so Finder looks at the folder now; if it refuses, the waiting below still works
        _ = FinderScript.run(#"tell application "Finder" to update desktop"#)
        let volumes = Set((FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: [.volumeLocalizedNameKey], options: []) ?? []).flatMap { url -> [String] in
            [url.lastPathComponent, (try? url.resourceValues(forKeys: [.volumeLocalizedNameKey]))?.volumeLocalizedName ?? ""]
        }.map(\.precomposedStringWithCanonicalMapping))
        let until = Date().addingTimeInterval(limit)
        while Date() < until {
            guard case .success(let shown) = icons() else { return }
            if caughtUp(finder: shown.map(\.name), disk: visibleNames(desktop: desktop), volumes: volumes) { return }
            Thread.sleep(forTimeInterval: 0.25)
        }
    }

    /// The slots Finder's clean up gave, filled in Tidy's order. Pure, so it can be tested.
    static func assign(_ snapped: [Icon], desktop: URL) -> [Icon] {
        let slots = order(slots: snapped.map(\.point))
        let names = sortNames(snapped.map(\.name), isFolder: { name in
            var dir: ObjCBool = false
            let path = desktop.appendingPathComponent(name).path
            return FileManager.default.fileExists(atPath: path, isDirectory: &dir) && dir.boolValue
                && !NSWorkspace.shared.isFilePackage(atPath: path)
        })
        return zip(names, slots).map { Icon(name: $0, point: $1) }
    }

    /// Finder fills the Desktop from the top right: down a column, then the next column to its left.
    static func order(slots: [CGPoint]) -> [CGPoint] {
        guard !slots.isEmpty else { return [] }
        // icons in one column share x (give or take a label's rounding)
        let xs = slots.map(\.x).sorted(by: >)
        var columns: [CGFloat] = []
        for x in xs where columns.last.map({ abs($0 - x) > 12 }) ?? true { columns.append(x) }
        func column(_ p: CGPoint) -> Int { columns.firstIndex(where: { abs($0 - p.x) <= 12 }) ?? 0 }
        return slots.sorted { a, b in
            let ca = column(a), cb = column(b)
            return ca != cb ? ca < cb : a.y < b.y
        }
    }

    /// Tidy's folders in Tidy's order, then other folders, then files, each by name as Finder sorts.
    static func sortNames(_ names: [String], isFolder: (String) -> Bool) -> [String] {
        let tidy = tidyFolderOrder
        func rank(_ n: String) -> (Int, Int) {
            if let i = tidy.firstIndex(of: n), isFolder(n) { return (0, i) }
            return (isFolder(n) ? 1 : 2, 0)
        }
        return names.sorted { a, b in
            let ra = rank(a), rb = rank(b)
            if ra != rb { return ra < rb }
            return a.localizedStandardCompare(b) == .orderedAscending
        }
    }

    static func setPositions(_ icons: [Icon]) -> Result<Void, FinderScriptError> {
        // names and numbers go in as arguments (never pasted into the script), coerced before the tell
        let src = """
        on run argv
            set moves to {}
            repeat with k from 1 to (count of argv) by 3
                set end of moves to {item k of argv, {(item (k + 1) of argv) as integer, (item (k + 2) of argv) as integer}}
            end repeat
            tell application "Finder"
                repeat with m in moves
                    set m to contents of m
                    try
                        set desktop position of item (item 1 of m) of desktop to (item 2 of m)
                    end try
                end repeat
            end tell
        end run
        """
        let args = icons.flatMap { [$0.name, String(Int($0.point.x.rounded())), String(Int($0.point.y.rounded()))] }
        return FinderScript.run(src, args: args).map { _ in () }
    }
}

struct FinderScriptError: Error {
    let message: String
    let denied: Bool
}

/// Runs a script with osascript, as Tidy (so Tidy's own Finder permission applies).
enum FinderScript {
    static func run(_ src: String, args: [String] = []) -> Result<String, FinderScriptError> {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        // "--" ends osascript's own options, so an icon named "-x" reaches the script as a name
        p.arguments = ["-e", src, "--"] + args
        let out = Pipe(), err = Pipe()
        p.standardOutput = out
        p.standardError = err
        do { try p.run() } catch { return .failure(FinderScriptError(message: "Couldn't ask Finder", denied: false)) }
        let data = out.fileHandleForReading.readDataToEndOfFile()
        let errText = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        p.waitUntilExit()
        guard p.terminationStatus == 0 else {
            let denied = errText.contains("-1743") || errText.localizedCaseInsensitiveContains("not authorized")
            Logger(subsystem: "here.tidy.mac", category: "finder").error("Finder script failed: \(errText, privacy: .private)")
            return .failure(FinderScriptError(message: errText.trimmingCharacters(in: .whitespacesAndNewlines), denied: denied))
        }
        return .success(String(data: data, encoding: .utf8) ?? "")
    }
}
