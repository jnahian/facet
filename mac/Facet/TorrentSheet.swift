import SwiftUI

/// A folder or file of a torrent, with every file below it.
struct TorrentNode: Identifiable {
    /// Its path in the torrent.
    let id: String
    let name: String
    var size: Int64 = 0
    /// Indexes of the files in it (a file: its own).
    var files: [Int] = []
    var children: [TorrentNode] = []

    mutating func insert(_ path: ArraySlice<Substring>, file: TorrentMeta.File) {
        size += file.size
        files.append(file.index)
        guard let name = path.first else { return }
        if children.last?.name != String(name), !children.contains(where: { $0.name == name }) {
            children.append(TorrentNode(id: "\(id)/\(name)", name: String(name)))
        }
        let i = children.lastIndex { $0.name == name }!
        children[i].insert(path.dropFirst(), file: file)
    }
}

/// "Add torrent": the torrent's files, where they go and when they start. For a torrent already
/// in the list ("Choose Files…") only its files, to change which ones it downloads.
struct TorrentSheet: View {
    let request: TorrentRequest
    private var store = Store.shared
    /// What the core takes: `{type: url | file, value}` (a file's contents in Base64).
    @State private var source: [String: String] = [:]
    @State private var meta: TorrentMeta?
    @State private var tree: [TorrentNode] = []
    @State private var error: String?
    @State private var failure: String?
    @State private var selected = Set<Int>()
    @State private var open = Set<String>()
    @State private var category = "other"
    @State private var folder = ""
    /// The folder was chosen by hand: a new category no longer moves it.
    @State private var folderChosen = false
    @State private var busy = false

    init(request: TorrentRequest) {
        self.request = request
    }

    private var size: Int64 {
        meta?.files.filter { selected.contains($0.index) }.reduce(0) { $0 + $1.size } ?? 0
    }
    private var free: Int64? { freeSpace(in: folder) }
    private var lowSpace: Bool { free.map { size > $0 } ?? false }
    private var ready: Bool { meta != nil && !selected.isEmpty && !busy }

    var body: some View {
        VStack(spacing: 0) {
            header
            Form {
                if let meta {
                    Section {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(tree) { TorrentRow(node: $0, selected: $selected, open: $open) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 200)
                    } header: {
                        HStack {
                            Text("Files")
                            Text("\(selected.count) of \(meta.files.count) selected").foregroundStyle(.secondary)
                            Spacer()
                            Button("Select All") { selected = Set(meta.files.map(\.index)) }
                            Button("None") { selected = [] }
                        }
                        .buttonStyle(.link)
                    }
                }
                if request.item == nil {
                Section {
                    LabeledContent("Save to") {
                        Text((folder as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.head)
                        Button("Choose…") {
                            guard let chosen = chooseFolder(from: folder) else { return }
                            folder = chosen
                            folderChosen = true
                        }
                    }
                    Picker("Category", selection: $category) {
                        ForEach(store.categories) { Text($0.name).tag($0.id) }
                    }
                    .onChange(of: category) {
                        if !folderChosen { folder = store.folder(for: category) }
                    }
                }
                }
            }
            .formStyle(.grouped)
            if let failure {
                Text(failure).font(.callout).foregroundStyle(.red).padding(.horizontal, 20).padding(.bottom, 8)
            }
            footer
        }
        .frame(width: 560)
        .task { await load() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "link.circle.fill").font(.system(size: 36)).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(meta?.name ?? (error == nil ? "Reading metadata…" : "Couldn’t read the torrent"))
                    .font(.headline).lineLimit(2)
                if let meta {
                    Text("\(meta.files.count) \(meta.files.count == 1 ? "file" : "files") · \(meta.infoHash.prefix(12))…")
                        .font(.callout).foregroundStyle(.secondary)
                } else if let error {
                    Text(error).font(.callout).foregroundStyle(.red).textSelection(.enabled)
                } else {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Fetching from peers…").font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
            if let meta {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(bytes(size)).font(.headline).monospacedDigit()
                    if selected.count < meta.files.count {
                        Text("of \(bytes(meta.totalSize))").font(.callout).foregroundStyle(.secondary)
                    } else if let free {
                        Text("\(bytes(free)) free").font(.callout).foregroundStyle(lowSpace ? .red : .secondary)
                    }
                }
            }
        }
        .padding([.horizontal, .top], 20)
    }

    private var footer: some View {
        HStack {
            Button("Cancel", role: .cancel, action: close)
                .keyboardShortcut(.cancelAction)
            Spacer()
            if lowSpace {
                Text("Not enough free space").font(.callout).foregroundStyle(.red)
            }
            if let item = request.item {
                // More files start a finished torrent again; the ones it has are checked, not downloaded again.
                Button("Save") { save(item) }
                    .keyboardShortcut(.defaultAction).prominentGlassButton()
                    .disabled(!ready)
            } else {
                addButtons
            }
        }
        .padding([.horizontal, .bottom], 20)
    }

    @ViewBuilder private var addButtons: some View {
            Menu("Download Later") {
                Section("Add to queue") {
                    ForEach(store.queues) { queue in
                        Button(queue.name) { add(["type": "queue", "queueId": queue.id]) }
                    }
                }
            } primaryAction: {
                add(["type": "later"])
            }
            .fixedSize()
            .disabled(!ready)
            Button("Start Download") { add(["type": "now"]) }
                .keyboardShortcut(.defaultAction).prominentGlassButton()
                .disabled(!ready || lowSpace)
    }

    private func close() {
        store.torrents.removeAll { $0.id == request.id }
    }

    private struct Files: Decodable {
        let meta: TorrentMeta
        let selected: [Int]
    }

    private func load() async {
        folder = request.item?.saveDir ?? store.folder(for: category)
        do {
            let meta: TorrentMeta
            if let item = request.item {
                let files = try await Core.invoke("torrent_files", ["id": item.id], returning: Files.self)
                meta = files.meta
                selected = Set(files.selected)
            } else {
                let link = request.source
                if link.lowercased().hasPrefix("magnet:") || link.lowercased().hasPrefix("http") {
                    source = ["type": "url", "value": link]
                } else {
                    source = ["type": "file", "value": try Data(contentsOf: URL(fileURLWithPath: link)).base64EncodedString()]
                }
                meta = try await Core.invoke("inspect_torrent", ["source": source], returning: TorrentMeta.self)
                selected = Set(meta.files.map(\.index))
            }
            var root = TorrentNode(id: "", name: "")
            for file in meta.files { root.insert(file.path.split(separator: "/")[...], file: file) }
            tree = root.children
            open = Set(tree.filter { !$0.children.isEmpty }.prefix(3).map(\.id))
            // The category of the biggest file.
            let ext = (meta.files.max { $0.size < $1.size }?.path as NSString?)?.pathExtension.lowercased() ?? ""
            category = store.categories.first { c in
                !ext.isEmpty && c.extensions.contains { $0.lowercased().trimmingPrefix(".") == ext }
            }?.id ?? "other"
            self.meta = meta
        } catch {
            self.error = error.localizedDescription
        }
    }

    private func save(_ item: DownloadItem) {
        busy = true
        Task {
            do {
                try await Core.invoke("set_torrent_files", ["id": item.id, "files": selected.sorted()])
                close()
            } catch {
                failure = error.localizedDescription
            }
            busy = false
        }
    }

    private func add(_ mode: [String: Any]) {
        guard let meta else { return }
        let args: [String: Any] = [
            "source": source, "name": meta.name, "size": size,
            "onlyFiles": selected.count == meta.files.count ? NSNull() : selected.sorted(),
            "saveDir": folder, "category": category, "mode": mode,
        ]
        busy = true
        Task {
            do {
                try await Core.invoke("add_torrent", args)
                close()
            } catch {
                failure = error.localizedDescription
            }
            busy = false
        }
    }
}

/// A file, or a folder with what is in it; its checkbox takes every file below it.
private struct TorrentRow: View {
    let node: TorrentNode
    @Binding var selected: Set<Int>
    @Binding var open: Set<String>

    var body: some View {
        if node.children.isEmpty {
            label.padding(.leading, 16)
        } else {
            DisclosureGroup(isExpanded: Binding(
                get: { open.contains(node.id) },
                set: { if $0 { open.insert(node.id) } else { open.remove(node.id) } })
            ) {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(node.children) { TorrentRow(node: $0, selected: $selected, open: $open) }
                }
                .padding(.leading, 14)
            } label: {
                label
            }
        }
    }

    private var label: some View {
        let chosen = node.files.filter(selected.contains).count
        return HStack(spacing: 6) {
            Button {
                if chosen == node.files.count { selected.subtract(node.files) } else { selected.formUnion(node.files) }
            } label: {
                Image(systemName: chosen == 0 ? "square" : chosen == node.files.count ? "checkmark.square.fill" : "minus.square.fill")
                    .foregroundStyle(chosen == 0 ? AnyShapeStyle(.secondary) : AnyShapeStyle(.tint))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Include \(node.name)")
            Image(systemName: node.children.isEmpty ? "doc" : "folder").foregroundStyle(.secondary)
            Text(node.name).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(bytes(node.size)).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}
