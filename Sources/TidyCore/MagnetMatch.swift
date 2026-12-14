import Foundation

/// The magnet: touch one file and every file like it in the same folder comes along. "Like it"
/// is Tidy's own sorting: images with images, screenshots with screenshots, documents with
/// documents. A kind Tidy has no name for goes by its extension alone. Folders never come.
public enum MagnetMatch {
    public struct Entry: Sendable, Equatable {
        public var name: String
        public var isDirectory: Bool
        public var isPackage: Bool
        public init(name: String, isDirectory: Bool = false, isPackage: Bool = false) {
            self.name = name
            self.isDirectory = isDirectory
            self.isPackage = isPackage
        }
    }

    public struct Group: Sendable, Equatable {
        /// The touched file first, then the rest by name.
        public var names: [String]
        /// What they are, for the note: "images", "PDF files".
        public var label: String
        /// One of them: "image", "PDF file".
        public var single: String
    }

    /// At most this many files come at once.
    public static let most = 300

    static func category(_ e: Entry) -> (cat: Category, ext: String)? {
        let ext = Rules.splitExt(e.name, isDirectory: e.isDirectory).ext
        guard let c = Rules.category(name: e.name, ext: ext, isDirectory: e.isDirectory, isPackage: e.isPackage, isScreenCapture: false) else { return nil }
        return (c, ext)
    }

    /// nil: the touched thing is a folder (or hidden), which the magnet leaves alone.
    public static func group(touched: Entry, among all: [Entry]) -> Group? {
        guard !touched.name.hasPrefix("."), let mine = category(touched) else { return nil }
        var rest: [String] = []
        for e in all where e.name != touched.name && !e.name.hasPrefix(".") {
            guard let theirs = category(e), theirs.cat == mine.cat else { continue }
            // no folder of Tidy's for it: only the very same kind of file
            if mine.cat == .other && theirs.ext != mine.ext { continue }
            rest.append(e.name)
        }
        rest.sort { $0.localizedStandardCompare($1) == .orderedAscending }
        let names = Array(([touched.name] + rest).prefix(most))
        let words = label(mine.cat, ext: mine.ext)
        return Group(names: names, label: words.many, single: words.one)
    }

    static func label(_ cat: Category, ext: String) -> (one: String, many: String) {
        switch cat {
        case .screenshots: return ("screenshot", "screenshots")
        case .screenRecordings: return ("screen recording", "screen recordings")
        case .images: return ("image", "images")
        case .documents: return ("document", "documents")
        case .spreadsheets: return ("spreadsheet", "spreadsheets")
        case .presentations: return ("presentation", "presentations")
        case .video: return ("video", "videos")
        case .audio: return ("audio file", "audio files")
        case .archives: return ("archive", "archives")
        case .installers: return ("installer", "installers")
        case .code: return ("code file", "code files")
        case .fonts: return ("font", "fonts")
        case .other: return ext.isEmpty ? ("file", "files") : ("\(ext.uppercased()) file", "\(ext.uppercased()) files")
        }
    }
}
