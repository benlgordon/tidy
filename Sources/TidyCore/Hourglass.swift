import Foundation

/// Hourglass: a file put out of sight until a time you pick, then back exactly where it was.
/// While it waits it sits, untouched, in Tidy's own folder (Application Support/Tidy/Hourglass),
/// and a list beside it says where each one came from and when it's due.
public struct Waiting: Codable, Identifiable, Hashable, Sendable {
    public var id = UUID()
    /// Where it was, and where it's kept meanwhile.
    public var original: String
    public var held: String
    public var due: Date
    /// Its place on the Desktop (Finder's points), when it came from there.
    public var x: Double?
    public var y: Double?
    public var name: String { URL(fileURLWithPath: original).lastPathComponent }
}

public final class HourglassLedger: @unchecked Sendable {
    public let file: URL
    public let hold: URL
    public private(set) var waiting: [Waiting] = []
    private let lock = NSLock()

    public init(directory: URL) {
        hold = directory.appendingPathComponent("Hourglass", isDirectory: true)
        file = directory.appendingPathComponent("hourglass.json")
        if let d = try? Data(contentsOf: file), let w = try? JSONDecoder().decode([Waiting].self, from: d) { waiting = w }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let d = try? JSONEncoder().encode(waiting) { try? d.write(to: file, options: .atomic) }
    }

    /// Puts these away until `due`. A file in a folder Tidy never touches, or one that can't be moved,
    /// stays where it is and isn't in the answer. The list is written before each move, so a file
    /// is never in the holding folder without a line saying where it belongs.
    @discardableResult
    public func hide(_ urls: [URL], until due: Date, places: [String: CGPoint] = [:]) -> [Waiting] {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        var done: [Waiting] = []
        for u in urls {
            let src = u.standardizedFileURL
            guard fm.fileExists(atPath: src.path), Safety.isSafeName(src.lastPathComponent),
                  (try? Safety.checkRoot(src.deletingLastPathComponent())) != nil,
                  !Safety.isWithin(hold, src) else { continue }
            var w = Waiting(original: src.path, held: "", due: due)
            let box = hold.appendingPathComponent(w.id.uuidString, isDirectory: true)
            w.held = box.appendingPathComponent(src.lastPathComponent).path
            if let p = places[src.lastPathComponent] { w.x = Double(p.x); w.y = Double(p.y) }
            waiting.append(w); save()
            do {
                try fm.createDirectory(at: box, withIntermediateDirectories: true)
                try fm.moveItem(at: src, to: URL(fileURLWithPath: w.held))
                done.append(w)
            } catch {
                waiting.removeAll { $0.id == w.id }; save()
                try? fm.removeItem(at: box)
            }
        }
        return done
    }

    public func due(now: Date = Date()) -> [Waiting] {
        lock.lock(); defer { lock.unlock() }
        return waiting.filter { $0.due <= now }
    }

    /// Brings these back to where they were. If something else has that name by now, the returning
    /// file gets a number after its name; nothing is ever written over. Answers where each one is.
    @discardableResult
    public func bringBack(_ ids: [UUID]) -> [(Waiting, URL)] {
        lock.lock(); defer { lock.unlock() }
        let fm = FileManager.default
        var back: [(Waiting, URL)] = []
        for w in waiting where ids.contains(w.id) {
            let held = URL(fileURLWithPath: w.held)
            guard fm.fileExists(atPath: held.path) else { waiting.removeAll { $0.id == w.id }; continue }
            let home = URL(fileURLWithPath: w.original)
            try? fm.createDirectory(at: home.deletingLastPathComponent(), withIntermediateDirectories: true)
            let dest = fm.fileExists(atPath: home.path) ? Safety.uniqueURL(home) : home
            do {
                try fm.moveItem(at: held, to: dest)
                try? fm.removeItem(at: held.deletingLastPathComponent())
                waiting.removeAll { $0.id == w.id }
                back.append((w, dest))
            } catch { continue }      // still waiting: it will be tried again
        }
        save()
        return back
    }

    /// The times offered when a file is dropped: each a plain name and the moment it means.
    public static func choices(now: Date = Date(), calendar: Calendar = .current) -> [(title: String, date: Date)] {
        var out: [(String, Date)] = [("In an hour", now.addingTimeInterval(3600))]
        func at(_ hour: Int, daysAhead: Int) -> Date? {
            calendar.date(byAdding: .day, value: daysAhead, to: calendar.startOfDay(for: now)).flatMap {
                calendar.date(bySettingHour: hour, minute: 0, second: 0, of: $0)
            }
        }
        if calendar.component(.hour, from: now) < 17, let d = at(18, daysAhead: 0) { out.append(("This evening", d)) }
        if let d = at(9, daysAhead: 1) { out.append(("Tomorrow morning", d)) }
        let weekday = calendar.component(.weekday, from: now)          // 1 is Sunday
        if (2...4).contains(weekday), let d = at(9, daysAhead: 6 - weekday) { out.append(("Friday morning", d)) }
        let toMonday = (9 - weekday) % 7 == 0 ? 7 : (9 - weekday) % 7
        if toMonday > 1, let d = at(9, daysAhead: toMonday) { out.append(("Monday morning", d)) }
        return out
    }
}

/// Peel: a sheet with one corner pulled back. The fold is the line halfway between where the
/// corner was and where it has been pulled to; what's on the corner's side of it has lifted.
public enum PeelGeometry {
    /// The part of the sheet still lying flat, and the lifted part folded back over it.
    public static func split(size: CGSize, pull: CGSize) -> (flat: [CGPoint], flap: [CGPoint]) {
        let rect = [CGPoint(x: 0, y: 0), CGPoint(x: size.width, y: 0), CGPoint(x: size.width, y: size.height), CGPoint(x: 0, y: size.height)]
        let c = CGPoint(x: size.width, y: size.height)
        let d = hypot(pull.width, pull.height)
        guard d > 0.5 else { return (rect, []) }
        let p = CGPoint(x: c.x + pull.width, y: c.y + pull.height)
        let mid = CGPoint(x: (c.x + p.x) / 2, y: (c.y + p.y) / 2)
        let n = CGPoint(x: (p.x - c.x) / d, y: (p.y - c.y) / d)       // points away from the corner
        func side(_ q: CGPoint) -> CGFloat { (q.x - mid.x) * n.x + (q.y - mid.y) * n.y }
        func clip(_ poly: [CGPoint], keepPositive: Bool) -> [CGPoint] {
            var out: [CGPoint] = []
            for i in poly.indices {
                let a = poly[i], b = poly[(i + 1) % poly.count]
                let sa = side(a) * (keepPositive ? 1 : -1), sb = side(b) * (keepPositive ? 1 : -1)
                if sa >= 0 { out.append(a) }
                if (sa >= 0) != (sb >= 0) {
                    let t = sa / (sa - sb)
                    out.append(CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
                }
            }
            return out
        }
        let flat = clip(rect, keepPositive: true)
        let lifted = clip(rect, keepPositive: false)
        // the lifted part, turned over along the fold
        let flap = lifted.map { q -> CGPoint in
            let s = side(q)
            return CGPoint(x: q.x - 2 * s * n.x, y: q.y - 2 * s * n.y)
        }
        return (flat, flap)
    }

    /// How much of the sheet has lifted, 0 to 1.
    public static func lifted(size: CGSize, pull: CGSize) -> Double {
        func area(_ p: [CGPoint]) -> Double {
            guard p.count > 2 else { return 0 }
            var a = 0.0
            for i in p.indices { let q = p[(i + 1) % p.count]; a += Double(p[i].x * q.y - q.x * p[i].y) }
            return abs(a) / 2
        }
        let whole = Double(size.width * size.height)
        return whole > 0 ? 1 - area(split(size: size, pull: pull).flat) / whole : 0
    }
}
