import SwiftUI
import AppKit
import TidyCore

/// Peel: the last tidy as a sheet you can lift. On top, the folder as it is now; pull the bottom
/// right corner back and underneath is the folder as it was. Let go early and the sheet lies back
/// down. Pull it most of the way off and the tidy is undone: every file back where it was.
struct PeelView: View {
    @Environment(AppModel.self) private var model
    let run: Run?
    /// For pictures of it: the corner held at this pull.
    var fixedPull: CGSize?

    @State private var pull: CGSize = .zero
    @State private var dragging = false
    @State private var done = false

    static let sheet = CGSize(width: 520, height: 330)
    /// The corner sits a little lifted, so it's plain there's something to take hold of.
    static let rest = CGSize(width: -30, height: -30)
    /// Lifted this much of the sheet, letting go undoes the tidy.
    static let enough = 0.55

    private var moves: [TidyCore.Operation] { (run?.ops ?? []).filter { $0.op == .move && $0.to != nil } }
    private var before: [String] { moves.map { URL(fileURLWithPath: $0.from).lastPathComponent } }
    private var folders: [(name: String, count: Int)] {
        var order: [String] = [], n: [String: Int] = [:]
        for m in moves {
            let f = URL(fileURLWithPath: m.to!).deletingLastPathComponent().lastPathComponent
            if n[f] == nil { order.append(f) }
            n[f, default: 0] += 1
        }
        return order.map { ($0, n[$0]!) }
    }
    private var shown: CGSize { fixedPull ?? (done ? CGSize(width: -Self.sheet.width * 2.2, height: -Self.sheet.height * 2.2) : pull) }
    private var lifted: Double { PeelGeometry.lifted(size: Self.sheet, pull: shown) }

    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0).frame(height: 46)
            if let run, !moves.isEmpty {
                Text(done ? "Put back" : run.title)
                    .font(.system(size: 17, weight: .semibold))
                    .lineLimit(1).truncationMode(.middle)
                Text(done ? "\(Fmt.count(moves.count, "file")) where \(moves.count == 1 ? "it was" : "they were")"
                          : run.date.formatted(.relative(presentation: .named)).capitalizedFirst)
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .padding(.top, 3)
                stage.padding(.top, 22)
                Text(done ? " " : lifted >= Self.enough ? "Let go to undo" : "Pull the corner back to see it before. Pull it off to undo.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .padding(.top, 18)
            } else {
                Spacer()
                Image(systemName: "square.stack").font(.system(size: 30)).foregroundStyle(.tertiary)
                Text("Nothing to peel yet").font(.system(size: 15, weight: .semibold)).padding(.top, 10)
                Text("After Tidy sorts a folder, its last tidy shows here.")
                    .font(.system(size: 12.5)).foregroundStyle(.secondary).padding(.top, 3)
                Spacer()
            }
            Spacer(minLength: 0)
        }
        .frame(width: 620, height: 520)
        .onAppear { pull = Self.rest }
    }

    private var stage: some View {
        let s = Self.sheet
        return ZStack(alignment: .topLeading) {
            // underneath: the folder as it was
            // (laid out from the bottom right, where the corner lifts first)
            page(title: "Before", tint: Color(nsColor: .windowBackgroundColor), fromCorner: true) {
                grid(before.map { (name: $0, icon: Self.fileIcon($0), detail: nil as String?) })
                    .environment(\.layoutDirection, .rightToLeft)
            }
            // on top: the folder now, with the lifted part cut away
            page(title: "Now", tint: Color(nsColor: .controlBackgroundColor)) {
                grid(folders.map { (name: $0.name, icon: Self.folderIcon, detail: Fmt.count($0.count, "file") as String?) })
            }
            .clipShape(PeelShape(pull: shown, part: .flat))
            .shadow(color: .black.opacity(0.18), radius: 10, y: 3)
            // the lifted part, seen from behind
            PeelShape(pull: shown, part: .flap)
                .fill(LinearGradient(colors: [Color(white: 0.97), Color(white: 0.84)], startPoint: .bottomTrailing, endPoint: .topLeading))
                .shadow(color: .black.opacity(0.28), radius: 9, x: -3, y: -3)
            PeelShape(pull: shown, part: .flap).stroke(Color.black.opacity(0.08), lineWidth: 0.5)
        }
        .frame(width: s.width, height: s.height)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.1), lineWidth: 0.5))
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 2)
            .onChanged { g in
                // only from the corner
                guard dragging || (g.startLocation.x > s.width - 110 && g.startLocation.y > s.height - 110) else { return }
                dragging = true
                pull = CGSize(width: min(-4, Self.rest.width + g.translation.width), height: min(-4, Self.rest.height + g.translation.height))
            }
            .onEnded { _ in
                guard dragging else { return }
                dragging = false
                if lifted >= Self.enough, let run {
                    withAnimation(.easeIn(duration: 0.32)) { done = true }
                    model.undo(run, quiet: true)
                } else {
                    withAnimation(.spring(response: 0.42, dampingFraction: 0.72)) { pull = Self.rest }
                }
            })
        .accessibilityElement()
        .accessibilityLabel("The last tidy. Now: \(folders.map { "\($0.name), \($0.count)" }.joined(separator: "; ")). Before: \(before.count) loose files.")
        .accessibilityAction(named: "Undo this tidy") {
            guard let run, !done else { return }
            done = true
            model.undo(run, quiet: true)
        }
    }

    private func page<C: View>(title: String, tint: Color, fromCorner: Bool = false, @ViewBuilder _ content: () -> C) -> some View {
        let label = Text(title.uppercased()).font(.system(size: 10.5, weight: .semibold)).kerning(0.6).foregroundStyle(.secondary)
        return VStack(alignment: fromCorner ? .trailing : .leading, spacing: 12) {
            if fromCorner { Spacer(minLength: 0); content(); label } else { label; content(); Spacer(minLength: 0) }
        }
        .padding(18)
        .frame(width: Self.sheet.width, height: Self.sheet.height, alignment: fromCorner ? .bottomTrailing : .topLeading)
        .background(tint)
    }

    /// Up to twelve icons with their names; the rest as a count.
    private func grid(_ items: [(name: String, icon: NSImage, detail: String?)]) -> some View {
        let show = Array(items.prefix(items.count > 12 ? 11 : 12))
        return LazyVGrid(columns: Array(repeating: GridItem(.fixed(74), spacing: 6), count: 6), alignment: .leading, spacing: 12) {
            ForEach(Array(show.enumerated()), id: \.offset) { _, it in
                VStack(spacing: 4) {
                    Image(nsImage: it.icon).resizable().interpolation(.high).frame(width: 46, height: 46)
                    Text(it.name).font(.system(size: 10.5)).lineLimit(1).truncationMode(.middle)
                    if let d = it.detail { Text(d).font(.system(size: 9.5)).foregroundStyle(.secondary).lineLimit(1) }
                }
                .frame(width: 74)
                .environment(\.layoutDirection, .leftToRight)
            }
            if items.count > show.count {
                Text("+\(items.count - show.count) more").font(.system(size: 11, weight: .medium)).foregroundStyle(.secondary)
                    .frame(width: 74, height: 46)
            }
        }
    }

    static var folderIcon: NSImage { NSWorkspace.shared.icon(for: .folder) }
    static func fileIcon(_ name: String) -> NSImage {
        NSWorkspace.shared.icon(for: UTType(filenameExtension: (name as NSString).pathExtension) ?? .data)
    }

    #if TIDY_DEV
    /// --preview-peel <folder>: the window at rest, half lifted and nearly off, as pictures. Shows nothing.
    @MainActor static func preview(to out: URL) {
        try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
        let root = "/tmp/Project"
        let files = ["photo-a.jpg": "Images", "photo-b.png": "Images", "beach.heic": "Images", "notes.pdf": "Documents", "report.pdf": "Documents",
                     "readme.txt": "Documents", "song.mp3": "Audio", "clip.mov": "Video", "data.csv": "Spreadsheets"]
        let ops = files.keys.sorted().map { TidyCore.Operation(op: .move, from: "\(root)/\($0)", to: "\(root)/\(files[$0]!)/\($0)") }
        let run = Run(kind: .cleanup, title: "Tidied Project \u{00B7} 9 sorted", root: root, ops: ops)
        for (name, pull) in [("rest", rest), ("half", CGSize(width: -260, height: -170)), ("far", CGSize(width: -470, height: -300))] {
            let v = PeelView(run: run, fixedPull: pull).environment(AppModel.shared)
                .background(Color(nsColor: .windowBackgroundColor)).environment(\.colorScheme, .light)
            let r = ImageRenderer(content: v); r.scale = 2
            if let img = r.nsImage, let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) {
                try? rep.representation(using: .png, properties: [:])?.write(to: out.appendingPathComponent("peel-\(name).png"))
            }
        }
        print("saved \(out.path)")
    }
    #endif
}

import UniformTypeIdentifiers

private extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}

/// The flat part of a peeled sheet, or its folded-back flap. Animates with the pull.
struct PeelShape: Shape {
    enum Part { case flat, flap }
    var pull: CGSize
    var part: Part

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(pull.width, pull.height) }
        set { pull = CGSize(width: newValue.first, height: newValue.second) }
    }

    func path(in rect: CGRect) -> Path {
        let g = PeelGeometry.split(size: rect.size, pull: pull)
        let pts = part == .flat ? g.flat : g.flap
        var p = Path()
        guard pts.count > 2 else { return p }
        p.addLines(pts.map { CGPoint(x: $0.x + rect.minX, y: $0.y + rect.minY) })
        p.closeSubpath()
        return p
    }
}
