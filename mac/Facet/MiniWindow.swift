import SwiftUI
import UniformTypeIdentifiers

/// A panel that floats above every window, on every desktop, and never takes the keyboard from
/// the app the user is in. It fits its content and remembers where it was left under `name`;
/// at first it is in the screen's top right corner, `down` points lower.
@MainActor func floatingPanel(_ content: NSView, style: NSWindow.StyleMask, name: String? = nil, down: CGFloat = 0) -> NSPanel {
    let panel = NSPanel(contentRect: .zero, styleMask: style.union(.nonactivatingPanel), backing: .buffered, defer: true)
    panel.level = .floating
    panel.hidesOnDeactivate = false
    panel.isReleasedWhenClosed = false
    panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
    panel.contentView = content
    panel.setContentSize(content.fittingSize)
    if let screen = NSScreen.main?.visibleFrame {
        panel.setFrameTopLeftPoint(NSPoint(x: screen.maxX - panel.frame.width - 20, y: screen.maxY - 20 - down))
    }
    if let name { panel.setFrameAutosaveName(name) }
    return panel
}

/// The compact progress window: the downloads in progress and their speed together.
@MainActor enum MiniWindow {
    private static let panel: NSPanel = {
        let panel = floatingPanel(NSHostingView(rootView: MiniView()), style: [.titled, .closable, .utilityWindow], name: "mini")
        panel.title = "Downloads"
        return panel
    }()

    static func toggle() {
        if panel.isVisible { panel.close() } else { panel.orderFrontRegardless() }
    }
}

private struct MiniView: View {
    private var store = Store.shared

    var body: some View {
        let rows = store.items.values
            .filter { !$0.trashed }
            .map { Row(item: $0, progress: store.progress[$0.id]) }
            .filter { $0.status.isActive || $0.item.status == .queued }
            .sorted { $0.position < $1.position }
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.down").foregroundStyle(.tint)
                Text(bytes(rows.reduce(0) { $0 + $1.speed }) + "/s").bold().monospacedDigit()
                Text("\(rows.count) in progress").foregroundStyle(.secondary)
            }
            if rows.isEmpty {
                Button("Nothing downloading. Open Facet", systemImage: "checkmark.circle") { store.showMain() }
                    .buttonStyle(.link)
            }
            ForEach(rows.prefix(6)) { row in
                Button { store.showMain() } label: { MiniRow(row: row).contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    // "Retrying in 4 s", "Muxing", ...
                    .help(row.progress?.detail ?? "")
            }
        }
        .padding(12)
        .frame(width: 300, alignment: .leading)
    }
}

private struct MiniRow: View {
    let row: Row

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Image(nsImage: NSWorkspace.shared.icon(
                    for: UTType(filenameExtension: (row.name as NSString).pathExtension) ?? .data))
                    .resizable().frame(width: 16, height: 16)
                Text(row.name).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text(row.fraction.formatted(.percent.precision(.fractionLength(0)))).bold().monospacedDigit()
            }
            ProgressView(value: min(max(row.fraction, 0), 1)).controlSize(.small)
            Text(detail).font(.caption).foregroundStyle(.secondary).monospacedDigit()
        }
    }

    private var detail: String {
        guard row.speed > 0 else { return row.status.label }
        let rate = bytes(row.speed) + "/s"
        guard row.eta != .max else { return rate }
        return rate + " · " + Duration.seconds(row.eta).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow)) + " left"
    }
}
