import Foundation
import Testing
@testable import TidyCore

/// Hourglass (files away until a time, then back) and Peel (the folded sheet).
@Suite struct HourglassTests {
    final class Box {
        let base: URL, desk: URL, support: URL
        init() throws {
            base = FileManager.default.temporaryDirectory.appendingPathComponent("tidy-hourglass-\(UUID().uuidString)")
            desk = base.appendingPathComponent("Desktop"); support = base.appendingPathComponent("Support")
            try FileManager.default.createDirectory(at: desk, withIntermediateDirectories: true)
        }
        func file(_ name: String, _ body: String = "x") throws -> URL {
            let u = desk.appendingPathComponent(name)
            try body.write(to: u, atomically: true, encoding: .utf8)
            return u
        }
        func names() -> [String] { ((try? FileManager.default.contentsOfDirectory(atPath: desk.path)) ?? []).sorted() }
        deinit { try? FileManager.default.removeItem(at: base) }
    }

    @Test func aFileGoesAwayAndComesBackWhereItWas() throws {
        let b = try Box()
        let f = try b.file("lease.pdf", "the lease")
        let ledger = HourglassLedger(directory: b.support)
        let due = Date().addingTimeInterval(3600)
        let w = ledger.hide([f], until: due, places: ["lease.pdf": CGPoint(x: 300, y: 200)])
        #expect(w.count == 1 && w[0].x == 300 && w[0].y == 200)
        #expect(b.names().isEmpty)
        #expect(ledger.due(now: Date()).isEmpty)
        #expect(ledger.due(now: due.addingTimeInterval(1)).count == 1)
        // the list survives a relaunch
        let again = HourglassLedger(directory: b.support)
        #expect(again.waiting.count == 1)
        let back = again.bringBack(again.waiting.map(\.id))
        #expect(back.count == 1 && back[0].1.path == f.standardizedFileURL.path)
        #expect(b.names() == ["lease.pdf"])
        #expect(try String(contentsOf: f, encoding: .utf8) == "the lease")
        #expect(again.waiting.isEmpty)
        #expect(((try? FileManager.default.contentsOfDirectory(atPath: again.hold.path)) ?? []).isEmpty)
    }

    @Test func itNeverWritesOverAFileThatTookItsName() throws {
        let b = try Box()
        let f = try b.file("notes.txt", "old")
        let ledger = HourglassLedger(directory: b.support)
        ledger.hide([f], until: Date())
        _ = try b.file("notes.txt", "new")
        let back = ledger.bringBack(ledger.waiting.map(\.id))
        #expect(back.count == 1)
        #expect(b.names().count == 2)
        #expect(try String(contentsOf: f, encoding: .utf8) == "new")
        #expect(try String(contentsOf: back[0].1, encoding: .utf8) == "old")
    }

    @Test func filesInFoldersTidyNeverTouchesStayPut() throws {
        let b = try Box()
        let ledger = HourglassLedger(directory: b.support)
        let home = FileManager.default.homeDirectoryForCurrentUser
        #expect(ledger.hide([home.appendingPathComponent("Library")], until: Date()).isEmpty)
        #expect(ledger.hide([b.desk.appendingPathComponent("not-there.txt")], until: Date()).isEmpty)
        #expect(ledger.waiting.isEmpty)
    }

    @Test func theTimesOfferedAreAlwaysAhead() {
        var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
        // Tuesday Dec 15 2026, 10:30
        let tue = cal.date(from: DateComponents(year: 2026, month: 12, day: 15, hour: 10, minute: 30))!
        let c = HourglassLedger.choices(now: tue, calendar: cal)
        #expect(c.map(\.title) == ["In an hour", "This evening", "Tomorrow morning", "Friday morning", "Monday morning"])
        #expect(c.allSatisfy { $0.date > tue })
        #expect(cal.component(.weekday, from: c[3].date) == 6 && cal.component(.hour, from: c[3].date) == 9)
        #expect(cal.component(.weekday, from: c[4].date) == 2 && cal.component(.day, from: c[4].date) == 21)
        // Friday 8 PM: no evening left, no Friday, Monday still offered
        let fri = cal.date(from: DateComponents(year: 2026, month: 12, day: 18, hour: 20))!
        #expect(HourglassLedger.choices(now: fri, calendar: cal).map(\.title) == ["In an hour", "Tomorrow morning", "Monday morning"])
        // Sunday: tomorrow morning is Monday, so Monday isn't listed twice
        let sun = cal.date(from: DateComponents(year: 2026, month: 12, day: 20, hour: 9))!
        #expect(HourglassLedger.choices(now: sun, calendar: cal).map(\.title) == ["In an hour", "This evening", "Tomorrow morning"])
    }

    @Test func aPeeledSheetFoldsAlongTheHalfwayLine() {
        let size = CGSize(width: 400, height: 300)
        let rest = PeelGeometry.split(size: size, pull: .zero)
        #expect(rest.flat.count == 4 && rest.flap.isEmpty)
        #expect(PeelGeometry.lifted(size: size, pull: .zero) == 0)
        // the corner pulled 100 up and left: a triangle with 100-point legs lifts and folds back
        let g = PeelGeometry.split(size: size, pull: CGSize(width: -100, height: -100))
        #expect(g.flat.count == 5 && g.flap.count == 3)
        #expect(g.flap.contains { abs($0.x - 300) < 0.01 && abs($0.y - 200) < 0.01 })   // the corner itself, now at the pull point
        #expect(abs(PeelGeometry.lifted(size: size, pull: CGSize(width: -100, height: -100)) - 5000.0 / 120000.0) < 0.0001)
        // pulled right off the far corner: nothing left lying flat
        #expect(PeelGeometry.lifted(size: size, pull: CGSize(width: -820, height: -620)) > 0.99)
    }
}
