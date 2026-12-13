import Foundation
import Testing
@testable import TidyCore

/// Sealing files into a zip: its name, what zip is told, and the size line.
struct ZipSealTests {
    func u(_ p: String) -> URL { URL(fileURLWithPath: p) }

    @Test func oneItemKeepsItsNameLikeFinder() {
        #expect(ZipSeal.archiveName(items: [u("/Users/me/Work/Fonts")], taken: { _ in false }) == "Fonts.zip")
        #expect(ZipSeal.archiveName(items: [u("/Users/me/Work/report.pdf")], taken: { _ in false }) == "report.pdf.zip")
    }

    @Test func severalItemsTakeTheFoldersName() {
        let items = [u("/Users/me/Handoff/Poster.tiff"), u("/Users/me/Handoff/Orders.csv")]
        #expect(ZipSeal.archiveName(items: items, taken: { _ in false }) == "Handoff.zip")
    }

    @Test func aFolderLikeDesktopGivesArchive() {
        let items = [u("/Users/me/Desktop/a.png"), u("/Users/me/Desktop/b.png")]
        #expect(ZipSeal.archiveName(items: items, taken: { _ in false }) == "Archive.zip")
    }

    @Test func aTakenNameGetsANumber() {
        let items = [u("/Users/me/Handoff/a.png"), u("/Users/me/Handoff/b.png")]
        let there: Set<String> = ["Handoff.zip", "Handoff 2.zip"]
        #expect(ZipSeal.archiveName(items: items, taken: { there.contains($0) }) == "Handoff 3.zip")
    }

    @Test func itemsMustShareAFolder() {
        #expect(ZipSeal.parent(of: [u("/a/b/x"), u("/a/b/y")])?.path == "/a/b")
        #expect(ZipSeal.parent(of: [u("/a/b/x"), u("/a/c/y")]) == nil)
        #expect(ZipSeal.parent(of: []) == nil)
    }

    @Test func namesThatLookLikeOptionsStayNames() {
        let args = ZipSeal.arguments(archive: ".seal.zip", items: [u("/a/-rf"), u("/a/My File.txt")])
        #expect(args == ["-r", "-y", "-q", "-X", ".seal.zip", "./-rf", "./My File.txt", "-x", "*.DS_Store", "-x", "__MACOSX/*"])
    }

    @Test func sizeLineShowsTheSavingOnlyWhenThereIsOne() {
        #expect(ZipSeal.sizes(before: 2_400_000_000, after: 515_000_000) == "2.4 GB \u{2192} 515 MB")
        #expect(ZipSeal.sizes(before: 1_000_000, after: 1_200_000) == "1.2 MB")
        #expect(ZipSeal.sizes(before: 0, after: 1_200_000) == "1.2 MB")
    }

    @Test func subjectNamesOneFileOrCountsSeveral() {
        #expect(ZipSeal.subject([u("/a/report.pdf")]) == "report.pdf")
        #expect(ZipSeal.subject([u("/a/x"), u("/a/y"), u("/a/z")]) == "3 items")
    }
}
