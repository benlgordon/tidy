import Foundation
import Testing
@testable import TidyCore

@Suite struct DustyTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func ago(_ days: Double) -> Date { now.addingTimeInterval(-days * 86_400) }

    @Test func oldEverythingIsDusty() {
        #expect(Dusty.isDusty(opened: ago(200), added: ago(300), modified: ago(250), created: ago(400), now: now))
    }
    @Test func oneRecentDateKeepsItClean() {
        #expect(!Dusty.isDusty(opened: ago(10), added: ago(300), modified: ago(250), created: ago(400), now: now))
        #expect(!Dusty.isDusty(opened: nil, added: ago(5), modified: ago(250), created: ago(400), now: now))
    }
    @Test func noDatesIsLeftAlone() {
        #expect(!Dusty.isDusty(opened: nil, added: nil, modified: nil, created: nil, now: now))
    }
    @Test func ageReadsRoughly() {
        #expect(Dusty.age(of: ago(95), now: now) == "3 months")
        #expect(Dusty.age(of: ago(400), now: now) == "1 year")
    }
}
