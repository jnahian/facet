import SwiftUI

/// The "Download Complete" window: one for each finished download, at most three at once, as
/// a long list can finish hundreds of files within seconds.
@MainActor enum CompleteWindow {
    private static var open: [(id: String, panel: NSPanel)] = []

    /// The downloads with a window on screen: "Remove finished downloads as soon as they finish"
    /// leaves them in the list, as the window's Extract needs them there.
    static var shown: [String] {
        open.removeAll { !$0.panel.isVisible }
        return open.map(\.id)
    }

    /// False when the download gets no window (General › "Show a window when a download
    /// finishes" is off or doesn't cover it, or three are open): the caller notifies instead.
    static func show(_ item: DownloadItem, mainInView: Bool) -> Bool {
        // A model's files finish one after another: its queue says when all of them are done.
        if item.queueId == "huggingface" { return true }
        open.removeAll { !$0.panel.isVisible }
        let general = Store.shared.settings["general"]
        guard general["showCompletionDialog"].bool ?? true, open.count < 3,
            !(general["completionWindowInBackgroundOnly"].bool == true && mainInView),
            !(general["noCompletionWindowForQueues"].bool == true && item.queueId != nil)
        else { return false }
        weak var window: NSPanel?
        let panel = floatingPanel(NSHostingView(rootView: CompleteView(item: item) { window?.close() }), style: [.titled, .closable])
        window = panel
        panel.title = "Download Complete"
        panel.center()
        let shift = CGFloat(open.count * 24)
        panel.setFrameOrigin(NSPoint(x: panel.frame.minX + shift, y: panel.frame.minY - shift))
        panel.orderFrontRegardless()
        open.append((item.id, panel))
        return true
    }
}

private struct CompleteView: View {
    let item: DownloadItem
    let close: () -> Void

    private var summary: String {
        let size = item.size ?? item.downloaded
        guard let finished = item.finishedAt, let started = item.lastTryAt, finished > started else { return bytes(size) }
        let seconds = max(1, (finished - started) / 1000)
        let took = Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
        return "\(bytes(size)) · finished in \(took) · average \(bytes(size / seconds))/s"
    }

    var body: some View {
        let store = Store.shared
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "checkmark.circle.fill").font(.system(size: 36)).foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.fileName).font(.headline).lineLimit(1).truncationMode(.middle).help(item.fileName)
                    Text(summary).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            HStack(spacing: 8) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: item.fileURL.path)).resizable().frame(width: 24, height: 24)
                Text((item.fileURL.path as NSString).abbreviatingWithTildeInPath)
                    .font(.callout.monospaced()).lineLimit(1).truncationMode(.head)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
            .onDrag { NSItemProvider(contentsOf: item.fileURL) ?? NSItemProvider() }
            .help("Drag the file into a chat, an e-mail or a folder")
            let tools = ToolsMenu(item: item) {
                store.showTools()
                close()
            }
            if !tools.quick.isEmpty {
                HStack {
                    Spacer()
                    tools.fixedSize()
                }
            }
            HStack {
                Toggle("Don't show again", isOn: Binding {
                    !(store.settings["general"]["showCompletionDialog"].bool ?? true)
                } set: {
                    store.set("general", "showCompletionDialog", !$0)
                })
                Spacer()
                Button("Copy Path", systemImage: "doc.on.doc") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(item.fileURL.path, forType: .string)
                }
                .labelStyle(.iconOnly).help("Copy path")
                if item.isArchive {
                    // Into a new folder beside the file, which then opens.
                    Button("Extract") {
                        store.extract(item)
                        close()
                    }
                }
                Button("Show in Finder") {
                    if FileManager.default.fileExists(atPath: item.fileURL.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
                    } else {
                        NSWorkspace.shared.open(URL(fileURLWithPath: item.saveDir))
                    }
                    close()
                }
                .shortcut(.showInFinder)
                Button("Open") {
                    NSWorkspace.shared.open(item.fileURL)
                    close()
                }
                .keyboardShortcut(.defaultAction).prominentGlassButton()
            }
        }
        .padding(20)
        .frame(width: 500)
        .glassButtons()
    }
}
