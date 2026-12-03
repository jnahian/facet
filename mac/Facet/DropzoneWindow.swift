import Observation
import SwiftUI

/// The drop zone: a small square that floats above the other apps. Links, text with addresses
/// and .torrent files dropped on it are sent the way New Download sends them.
@MainActor enum DropzoneWindow {
    private static let panel: NSPanel = {
        let panel = floatingPanel(DropzoneTarget(rootView: DropzoneView()), style: .borderless, name: "dropzone", down: 160)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        return panel
    }()

    static func toggle() {
        if panel.isVisible { panel.close() } else { panel.orderFrontRegardless() }
    }

    /// What the square shows: a drag is over it, or a drop was just taken.
    @MainActor @Observable final class Mark {
        static let shared = Mark()
        var over = false
        var taken = false
    }
}

/// The drop itself is AppKit's: the pasteboard gives the links and files at once.
private final class DropzoneTarget: NSHostingView<DropzoneView> {
    required init(rootView: DropzoneView) {
        super.init(rootView: rootView)
        registerForDraggedTypes([.fileURL, .URL, .string])
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    private var mark: DropzoneWindow.Mark { .shared }

    // The square has no title bar: a drag anywhere moves it, a double click opens Facet.
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { Store.shared.showMain() } else { window?.performDrag(with: event) }
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        mark.over = true
        return .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) { mark.over = false }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        mark.over = false
        let board = sender.draggingPasteboard
        let urls = board.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        let torrents = urls.filter { $0.isFileURL && $0.pathExtension.lowercased() == "torrent" }
        // A link dragged from a browser is there as a URL and as text: each address once.
        let words = urls.filter { !$0.isFileURL }.map(\.absoluteString)
            + (board.string(forType: .string) ?? "").split(whereSeparator: \.isWhitespace).map(String.init)
        let addresses = words.reduce(into: [String]()) { list, word in
            if word.contains("://") || word.hasPrefix("magnet:"), !word.hasPrefix("file:"), !list.contains(word) { list.append(word) }
        }
        // Nothing to download: the drag slides back.
        guard !torrents.isEmpty || !addresses.isEmpty else { return false }

        let store = Store.shared
        if !torrents.isEmpty {
            store.torrents += torrents.map { TorrentRequest(source: $0.path) }
            store.showMain()
        }
        if addresses.count == 1 {
            store.run {
                let info = try await Core.invoke("add_url", ["url": addresses[0]], returning: CaptureInfo.self)
                // A video page and a torrent get a sheet of their own, which the core asks for.
                if info.kind != "video", info.kind != "torrent" {
                    store.addCapture(info)
                    store.showMain()
                }
            }
        } else if addresses.count > 1 {
            store.invoke("batch_from_text", ["text": addresses.joined(separator: "\n")])
        }
        mark.taken = true
        return true
    }
}

private struct DropzoneView: View {
    private var mark = DropzoneWindow.Mark.shared

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 24).fill(.regularMaterial)
            RoundedRectangle(cornerRadius: 24).strokeBorder(mark.over ? Color.accentColor : .secondary.opacity(0.3), lineWidth: mark.over ? 3 : 1)
            if mark.taken {
                Image(systemName: "checkmark").font(.system(size: 34, weight: .semibold)).foregroundStyle(.green)
                    .task {
                        try? await Task.sleep(for: .seconds(0.9))
                        mark.taken = false
                    }
            } else {
                Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 64, height: 64)
            }
        }
        .frame(width: 104, height: 104)
        .contextMenu {
            Button("Hide Drop Zone") { DropzoneWindow.toggle() }
        }
        .help("Drop links or torrent files here. Double-click opens Facet.")
    }
}
