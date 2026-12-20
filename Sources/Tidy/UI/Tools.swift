import AppKit
import SwiftUI
import TidyCore

/// Everything Tidy can do on the spot. One list for the menu bar panel, its right-click menu and the
/// Tools menu, so a tool can't be in one and missing from another.
struct Tool: Identifiable {
    let symbol: String
    let title: String
    /// Shown when the pointer rests on it.
    let detail: String
    let run: @MainActor () -> Void
    var id: String { title }

    @MainActor static var all: [Tool] {
        let waiting = Hourglass.shared.waitingCount
        return [
            Tool(symbol: "macwindow.on.rectangle", title: "Merge Windows", detail: "Finder windows into one, with tabs") { AppModel.shared.tidyWindows() },
            Tool(symbol: "note.text", title: "Tidy Notes", detail: "Notes into folders") { WindowManager.shared.showNotes() },
            Tool(symbol: "wind", title: "Leaf Blower", detail: "Sweep Desktop files into folders") { LeafBlower.shared.toggle() },
            Tool(symbol: "square.stack", title: "Peel", detail: "Look under the last tidy") { WindowManager.shared.showPeel() },
            Tool(symbol: "wand.and.stars", title: "Magnet", detail: "Every file of a kind at once") { Magnet.shared.pickUp() },
            Tool(symbol: "hourglass", title: waiting > 0 ? "Bring Back \(waiting)" : "Hourglass",
                 detail: waiting > 0 ? "Bring back the files that are waiting" : "Drop a file on the notch with Control held") {
                if Hourglass.shared.waitingCount > 0 { Hourglass.shared.bringAllBack() }
                else { HUD.shared.show(symbol: "hourglass", text: "Control-drop onto the notch", action: "", hold: 4, run: nil) }
            },
            Tool(symbol: "archivebox", title: "Vacuum Seal", detail: "Selected files into a zip") { VacuumSeal.sealSelection() },
            Tool(symbol: "shippingbox", title: "Unseal", detail: "Open the selected zip") { Unseal.openSelection() },
            Tool(symbol: "doc.richtext", title: "One PDF", detail: "Selected pictures and PDFs into one") { MakePDF.fromSelection() },
            Tool(symbol: "basketball", title: Swish.name, detail: "Shoot the selected files into the Trash (\(Swish.keys) in Finder)") { Swish.shootSelection() },
            Tool(symbol: "aqi.medium", title: "Dust", detail: "Files untouched for 3 months") { Dust.run() },
        ]
    }
}

/// The tools in the panel, two across. A click closes the panel and runs the tool, as in a menu: the
/// panel would otherwise sit over the Desktop the tool works on.
struct ToolGrid: View {
    private let columns = [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)]
    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(Tool.all) { ToolTile(tool: $0) }
        }
    }
}

private struct ToolTile: View {
    let tool: Tool
    @State private var over = false
    var body: some View {
        Button {
            StatusItemController.shared.closePanel()
            tool.run()
        } label: {
            HStack(spacing: 9) {
                Image(systemName: tool.symbol).font(.system(size: 14)).frame(width: 22).foregroundStyle(Brand.accent)
                Text(tool.title).font(.system(size: 13)).lineLimit(1)
            }
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.primary.opacity(over ? 0.11 : 0.05)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .help(tool.detail)
    }
}
