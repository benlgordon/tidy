import Foundation
import Testing
@testable import TidyCore

/// Shake to tidy and Leaf Blower: what counts as a shake, and where blown files go.
@Suite struct GestureTests {
    /// The pointer swinging between two x positions, one sample every 8 ms.
    private func swing(_ d: inout ShakeDetector, from: Double, to: Double, start: Double, seconds: Double) -> (Bool, Double) {
        var fired = false
        let n = max(2, Int(seconds / 0.008))
        for k in 1...n {
            let f = Double(k) / Double(n)
            if d.feed(x: from + (to - from) * f, t: start + seconds * f) { fired = true }
        }
        return (fired, start + seconds)
    }

    @Test func aQuickBackAndForthIsAShake() {
        var d = ShakeDetector()
        var t = 0.0, fired = false, x = 400.0
        for k in 0..<6 {
            let to = k % 2 == 0 ? 520.0 : 400.0
            let r = swing(&d, from: x, to: to, start: t, seconds: 0.12)
            if r.0 { fired = true }
            t = r.1; x = to
        }
        #expect(fired)
    }

    @Test func itFiresOnlyOncePerDrag() {
        var d = ShakeDetector()
        var t = 0.0, count = 0, x = 400.0
        for k in 0..<14 {
            let to = k % 2 == 0 ? 520.0 : 400.0
            let r = swing(&d, from: x, to: to, start: t, seconds: 0.1)
            if r.0 { count += 1 }
            t = r.1; x = to
        }
        #expect(count == 1)
        d.reset()
        #expect(swing(&d, from: 400, to: 520, start: t, seconds: 0.1).0 == false)
    }

    @Test func movingAWindowAcrossTheScreenIsNotAShake() {
        var d = ShakeDetector()
        #expect(swing(&d, from: 100, to: 1400, start: 0, seconds: 0.6).0 == false)
        // and back again: two long sweeps are one turn, not a shake
        #expect(swing(&d, from: 1400, to: 100, start: 0.6, seconds: 0.6).0 == false)
    }

    @Test func aSlowWobbleIsNotAShake() {
        var d = ShakeDetector()
        var t = 0.0, fired = false, x = 400.0
        for k in 0..<10 {
            let to = k % 2 == 0 ? 520.0 : 400.0
            let r = swing(&d, from: x, to: to, start: t, seconds: 0.5)
            if r.0 { fired = true }
            t = r.1; x = to
        }
        #expect(!fired)
    }

    @Test func aTremblingHandIsNotAShake() {
        var d = ShakeDetector()
        var fired = false
        for k in 0..<400 where d.feed(x: 400 + (k % 2 == 0 ? 6 : -6), t: Double(k) * 0.008) { fired = true }
        #expect(!fired)
    }

    @Test func blownFilesGoIntoTheirFoldersAndUndoPutsThemBack() throws {
        let fm = FileManager.default
        let desk = fm.temporaryDirectory.appendingPathComponent("tidy-blower-\(UUID().uuidString)/Desktop")
        try fm.createDirectory(at: desk.appendingPathComponent("My Project"), withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: desk.deletingLastPathComponent()) }
        let old = Date().addingTimeInterval(-7200)
        for n in ["beach.jpg", "lease.pdf", "notes.pdf", "movie.mp4.crdownload", "My Project/inside.pdf"] {
            let u = desk.appendingPathComponent(n)
            try n.write(to: u, atomically: true, encoding: .utf8)
            try fm.setAttributes([.modificationDate: n.hasSuffix("crdownload") ? Date().addingTimeInterval(-3 * 86400) : old], ofItemAtPath: u.path)
        }
        var sc = Scanner(appDirs: [])
        sc.hashDuplicates = false
        let scan = try sc.scan(desk)
        let can = Blower.carries(scan)
        #expect(Set(can.map(\.name)) == ["beach.jpg", "lease.pdf", "notes.pdf"])     // never an unfinished download or a folder
        let trash = desk.deletingLastPathComponent().appendingPathComponent("Trash")
        let trasher = FolderTrasher(dir: trash)
        // only what the wind touched moves
        let r = Blower.putAway(can.filter { $0.name != "notes.pdf" }, scan: scan, mover: Mover(root: desk, trasher: trasher))
        #expect(r.moved == 2 && r.trashed == 0 && r.problems.isEmpty)
        func has(_ n: String) -> Bool { fm.fileExists(atPath: desk.appendingPathComponent(n).path) }
        #expect(has("Images/beach.jpg") && has("Documents/lease.pdf") && has("notes.pdf") && has("movie.mp4.crdownload") && has("My Project/inside.pdf"))
        #expect(!has("beach.jpg") && !has("lease.pdf"))
        _ = Undo.reverse(r.ops, root: desk.path, trasher: trasher)
        #expect(has("beach.jpg") && has("lease.pdf") && !has("Images") && !has("Documents"))
    }

    @Test func blownIconsLandInALineAlongTheEdgeAndNeverOnTopOfAnother() {
        let bounds = CGRect(x: 0, y: 30, width: 1440, height: 800)
        let pitch = CGSize(width: 108, height: 112)
        let taken = [CGPoint(x: 1386, y: 422)]           // an icon already resting at the right edge
        let s = Blower.slots(edge: .right, near: 420, count: 5, bounds: bounds, pitch: pitch, taken: taken)
        #expect(s.count == 5)
        #expect(Set(s.map(\.x)).count == 1)              // one line
        #expect(s.allSatisfy { $0.x == 1440 - 54 })
        #expect(s.allSatisfy { bounds.contains($0) })
        for (i, a) in s.enumerated() {
            #expect(!(abs(a.x - taken[0].x) < 86 && abs(a.y - taken[0].y) < 90))
            for b in s[(i + 1)...] { #expect(abs(a.y - b.y) >= pitch.height - 0.001) }
        }
    }

    @Test func aFullEdgeStartsASecondLineInsideIt() {
        let bounds = CGRect(x: 0, y: 0, width: 1000, height: 340)
        let pitch = CGSize(width: 100, height: 110)
        let s = Blower.slots(edge: .left, near: 100, count: 5, bounds: bounds, pitch: pitch, taken: [])
        #expect(s.count == 5)
        #expect(s.filter { $0.x == 50 }.count == 3)
        #expect(s.filter { $0.x == 150 }.count == 2)
        #expect(Blower.slots(edge: .top, near: 500, count: 3, bounds: bounds, pitch: pitch, taken: []).allSatisfy { $0.y == 55 })
    }
}
