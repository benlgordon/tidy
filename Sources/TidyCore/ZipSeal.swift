import Foundation

/// Sealing files into a zip: the name it gets, what is handed to `zip`, and the line that says how
/// much smaller it came out. Plain logic, no Finder.
public enum ZipSeal {
    /// The files have to sit side by side: one zip, made next to them.
    public static func parent(of items: [URL]) -> URL? {
        guard let first = items.first else { return nil }
        let p = first.deletingLastPathComponent().standardizedFileURL
        return items.allSatisfy { $0.deletingLastPathComponent().standardizedFileURL == p } ? p : nil
    }

    /// Top folders whose own name would make an odd archive name ("Desktop.zip" on the Desktop).
    static let plainParents: Set<String> = ["Desktop", "Downloads", "Documents", "Pictures", "Movies", "Music"]

    /// One item keeps its name, as Finder does ("Fonts.zip", "report.pdf.zip"). Several take the
    /// folder's name, or "Archive" in a folder like Desktop. A number is added until it's free.
    public static func archiveName(items: [URL], taken: (String) -> Bool) -> String {
        let stem: String
        if items.count == 1 {
            stem = items[0].lastPathComponent
        } else {
            let folder = items.first?.deletingLastPathComponent().lastPathComponent ?? ""
            stem = folder.isEmpty || folder == "/" || plainParents.contains(folder) ? "Archive" : folder
        }
        var name = stem + ".zip", n = 2
        while taken(name) { name = "\(stem) \(n).zip"; n += 1 }
        return name
    }

    /// Arguments for /usr/bin/zip, run in the items' folder. Names go in as "./name" so one that
    /// starts with a dash is still a name. Symlinks are kept as links; Finder's own litter stays out.
    public static func arguments(archive: String, items: [URL]) -> [String] {
        ["-r", "-y", "-q", "-X", archive] + items.map { "./" + $0.lastPathComponent } + ["-x", "*.DS_Store", "-x", "__MACOSX/*"]
    }

    /// "6 items" or the one file's name.
    public static func subject(_ items: [URL]) -> String {
        items.count == 1 ? items[0].lastPathComponent : "\(items.count) items"
    }

    /// "2.4 GB → 515 MB"; just the new size when the old one isn't known or it didn't shrink.
    public static func sizes(before: Int64, after: Int64) -> String {
        guard before > 0, after < before else { return Fmt.bytes(after) }
        return "\(Fmt.bytes(before)) \u{2192} \(Fmt.bytes(after))"
    }
}
