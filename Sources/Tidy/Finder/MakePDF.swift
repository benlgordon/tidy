import AppKit
import PDFKit
import TidyCore
import UniformTypeIdentifiers

/// One PDF out of several files: each picture becomes a page, each PDF gives all of its pages.
/// The files themselves stay where they are; Undo moves the new PDF to the Trash.
@MainActor
enum MakePDF {
    private static var busy = false
    static var lastUndo: (() -> Void)?

    /// Pictures and PDFs are what a PDF can be made of.
    nonisolated static func usable(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        return type.conforms(to: .image) || type.conforms(to: .pdf)
    }

    /// From the menu: whatever is selected in Finder now.
    static func fromSelection() {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            guard let state = await VacuumSeal.finderState() else {
                HUD.shared.show(symbol: "exclamationmark.triangle", text: "Tidy couldn't ask Finder what's selected", action: "", hold: 4, run: nil)
                return
            }
            await run(state.selection, into: nil)
        }
    }

    /// These files into one PDF, beside them or in `folder`.
    static func make(_ urls: [URL], into folder: URL? = nil) {
        Task { await run(urls, into: folder) }
    }

    private static func run(_ urls: [URL], into folder: URL?) async {
        let fm = FileManager.default
        let items = urls.map(\.standardizedFileURL).filter { fm.fileExists(atPath: $0.path) && usable($0) }
        guard !items.isEmpty else {
            HUD.shared.show(symbol: "exclamationmark.triangle", text: "A PDF needs pictures or PDFs", action: "", hold: 4, run: nil)
            return
        }
        guard let dest = (folder ?? ZipSeal.parent(of: items))?.standardizedFileURL, (try? Safety.checkRoot(dest)) != nil,
              fm.isWritableFile(atPath: dest.path) else {
            HUD.shared.show(symbol: "exclamationmark.triangle", text: "Tidy can't make a PDF there", action: "", hold: 4, run: nil)
            return
        }
        let made = await Task.detached(priority: .userInitiated) { build(items, in: dest) }.value
        guard let made else {
            HUD.shared.show(symbol: "exclamationmark.triangle", text: "Couldn't make the PDF", action: "", hold: 4, run: nil)
            return
        }
        let trasher = AppModel.shared.env.trasher
        let undo = {
            if FileManager.default.fileExists(atPath: made.file.path) { _ = try? trasher.trash(made.file) }
            HUD.shared.show(symbol: "arrow.uturn.backward", text: "PDF removed", undo: nil)
        }
        lastUndo = undo
        HUD.shared.show(symbol: "doc.richtext", text: "\(made.file.lastPathComponent) \u{00B7} \(Fmt.count(made.pages, "page"))", file: made.file, undo: undo)
        AppModel.shared.refreshSummary(force: true)
    }

    /// Writes the PDF. Pages go in name order, the way Finder lists them. Nil when nothing could be read.
    nonisolated static func build(_ items: [URL], in dest: URL) -> (file: URL, pages: Int)? {
        let sorted = items.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        let doc = PDFDocument()
        for url in sorted {
            if url.pathExtension.lowercased() == "pdf" {
                guard let src = PDFDocument(url: url) else { continue }
                for i in 0..<src.pageCount {
                    if let page = src.page(at: i)?.copy() as? PDFPage { doc.insert(page, at: doc.pageCount) }
                }
            } else if let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 {
                // no page larger than a sheet of paper: a photo straight off a phone would be metres wide
                let fit = min(1, 612 / image.size.width, 792 / image.size.height)
                image.size = NSSize(width: (image.size.width * fit).rounded(), height: (image.size.height * fit).rounded())
                if let page = PDFPage(image: image) { doc.insert(page, at: doc.pageCount) }
            }
        }
        guard doc.pageCount > 0 else { return nil }
        let stem: String
        if sorted.count == 1 {
            stem = sorted[0].deletingPathExtension().lastPathComponent
        } else {
            let zip = ZipSeal.archiveName(items: sorted) { _ in false }
            stem = zip == "Archive.zip" ? "Combined" : String(zip.dropLast(4))
        }
        let out = Safety.uniqueURL(dest.appendingPathComponent(stem + ".pdf"))
        guard doc.write(to: out) else { return nil }
        return (out, doc.pageCount)
    }

    #if TIDY_DEV
    /// `--pdf-check <folder> <log>`: one PDF of what's in the folder, written and read back. Shows nothing.
    static func check(folder: URL, log: URL) {
        var lines: [String] = []
        let files = ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).filter { !$0.lastPathComponent.hasPrefix(".") }
        lines.append("usable \(files.filter(usable).count) of \(files.count)")
        if let made = build(files.filter(usable), in: folder) {
            let back = PDFDocument(url: made.file)
            lines.append("made \(made.file.lastPathComponent) pages \(made.pages) read back \(back?.pageCount ?? -1)")
            if let b = back { for i in 0..<b.pageCount { let r = b.page(at: i)!.bounds(for: .mediaBox); lines.append("page \(i) \(Int(r.width))x\(Int(r.height))") } }
        } else { lines.append("nothing made") }
        try? lines.joined(separator: "\n").write(to: log, atomically: true, encoding: .utf8)
        exit(0)
    }
    #endif
}
