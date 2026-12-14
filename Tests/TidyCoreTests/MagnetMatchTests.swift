import Foundation
import Testing
@testable import TidyCore

/// The magnet: which files come along with the one it touches.
struct MagnetMatchTests {
    typealias E = MagnetMatch.Entry

    @Test func imagesComeWithAnImage() {
        let all = [E(name: "b.jpg"), E(name: "a.png"), E(name: "notes.txt"), E(name: "c.HEIC"), E(name: "Projects", isDirectory: true)]
        let g = MagnetMatch.group(touched: E(name: "a.png"), among: all)
        #expect(g?.names == ["a.png", "b.jpg", "c.HEIC"])
        #expect(g?.label == "images")
    }

    @Test func screenshotsAreTheirOwnKind() {
        let shot = "Screenshot 2026-12-11 at 9.41.22 AM.png"
        let all = [E(name: shot), E(name: "Screenshot 2026-12-12 at 8.00.01 AM.png"), E(name: "logo.png")]
        #expect(MagnetMatch.group(touched: E(name: shot), among: all)?.names.count == 2)
        #expect(MagnetMatch.group(touched: E(name: "logo.png"), among: all)?.names == ["logo.png"])
    }

    @Test func aFolderIsLeftAlone() {
        #expect(MagnetMatch.group(touched: E(name: "Projects", isDirectory: true), among: [E(name: "a.png")]) == nil)
    }

    @Test func anAppCountsAsAFile() {
        let all = [E(name: "Tidy.app", isDirectory: true, isPackage: true), E(name: "Tidy.dmg"), E(name: "a.png")]
        #expect(MagnetMatch.group(touched: E(name: "Tidy.dmg"), among: all)?.names == ["Tidy.dmg", "Tidy.app"])
    }

    @Test func anUnknownKindGoesByItsExtension() {
        let all = [E(name: "one.xyz"), E(name: "two.xyz"), E(name: "three.abc"), E(name: "README")]
        let g = MagnetMatch.group(touched: E(name: "one.xyz"), among: all)
        #expect(g?.names == ["one.xyz", "two.xyz"])
        #expect(g?.label == "XYZ files")
        #expect(MagnetMatch.group(touched: E(name: "README"), among: all)?.names == ["README"])
    }

    @Test func hiddenFilesNeverCome() {
        let all = [E(name: "a.png"), E(name: ".hidden.png"), E(name: ".DS_Store")]
        #expect(MagnetMatch.group(touched: E(name: "a.png"), among: all)?.names == ["a.png"])
        #expect(MagnetMatch.group(touched: E(name: ".hidden.png"), among: all) == nil)
    }

    @Test func theTouchedFileIsFirstAndTheRestByName() {
        let all = [E(name: "img10.png"), E(name: "img2.png"), E(name: "img1.png")]
        #expect(MagnetMatch.group(touched: E(name: "img10.png"), among: all)?.names == ["img10.png", "img1.png", "img2.png"])
    }

    @Test func itStopsAtTheMost() {
        let all = (0..<500).map { E(name: "f\($0).png") }
        #expect(MagnetMatch.group(touched: all[0], among: all)?.names.count == MagnetMatch.most)
    }
}
