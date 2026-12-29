import QuickLook
import SwiftUI
import UniformTypeIdentifiers

/// A download as the list shows it: the saved item with its live progress, if it is running.
struct Row: Identifiable {
    let item: DownloadItem
    let progress: Progress?

    var id: String { item.id }
    var name: String { item.fileName }
    var added: Int64 { item.addedAt }
    var position: Int64 { item.position }
    var status: Status { progress?.status ?? item.status }
    var size: Int64 { progress?.size ?? item.size ?? -1 }
    var speed: Int64 { progress?.speed ?? 0 }
    var eta: Int64 { progress?.etaSecs ?? .max }
    var fraction: Double {
        if status == .completed { return 1 }
        if let share = progress?.fraction { return share }
        return size > 0 ? Double(progress?.downloaded ?? item.downloaded) / Double(size) : 0
    }
}

struct MainView: View {
    private var store = Store.shared
    @Environment(\.openWindow) private var openWindow
    /// `.key` unless a sheet or another window has the keyboard.
    @Environment(\.controlActiveState) private var active
    @State private var filter: Filter? = .all
    @State private var selection = Set<String>()
    @State private var search = ""
    @State private var sortOrder = [KeyPathComparator(\Row.added, order: .reverse)]
    @State private var deletion: Deletion?
    /// The finished file Quick Look shows.
    @State private var preview: URL?

    /// A delete waiting for its answer; `withFiles` when "Delete with Files…" was chosen.
    private struct Deletion {
        let ids: Set<String>
        let withFiles: Bool
    }

    /// Deleting takes downloads off the list for good: from the trash, or with the trash turned off.
    private var permanent: Bool { filter == .trash || !(store.settings["general"]["useTrash"].bool ?? true) }

    private var rows: [Row] {
        let filter = filter ?? .all
        let query = search.lowercased()
        return store.items.values
            .filter { item in
                guard item.trashed == (filter == .trash) else { return false }
                switch filter {
                case .all, .trash: break
                case .unfinished: if item.status == .completed { return false }
                case .finished: if item.status != .completed { return false }
                case .category(let id): if item.category != id { return false }
                case .queue(let id): if item.queueId != id { return false }
                case .grabber(let id): if item.grabberProject != id { return false }
                }
                return query.isEmpty || item.fileName.lowercased().contains(query)
                    || item.url.lowercased().contains(query)
            }
            .map { Row(item: $0, progress: store.progress[$0.id]) }
            .sorted(using: sortOrder)
    }

    var body: some View {
        @Bindable var store = store
        NavigationSplitView {
            List(selection: $filter) {
                Label("All Downloads", systemImage: "arrow.down.circle").tag(Filter.all)
                Label("Unfinished", systemImage: "circle.dotted").tag(Filter.unfinished)
                Label("Finished", systemImage: "checkmark.circle").tag(Filter.finished)
                Section("Categories") {
                    ForEach(store.categories) { category in
                        Label(category.name, systemImage: "folder").tag(Filter.category(category.id))
                    }
                }
                Section {
                    ForEach(store.queues) { queue in
                        Label(queue.name, systemImage: queue.running ? "play.circle.fill" : "list.bullet")
                            .tag(Filter.queue(queue.id))
                            .contextMenu { queueMenu(queue) }
                    }
                } header: {
                    HStack {
                        Text("Queues")
                        Spacer()
                        Button("New Queue", systemImage: "plus") { store.editingQueue = Queue() }
                            .labelStyle(.iconOnly)
                            .buttonStyle(.plain)
                    }
                }
                GrabberSection(filter: $filter)
                Section {
                    Label("Trash", systemImage: "trash").tag(Filter.trash)
                }
            }
            // A queue lists its downloads in the order it will run them.
            .onChange(of: filter) { old, new in
                selection = []  // or Delete would also take the downloads selected in the view just left
                let (was, now) = (isQueue(old), isQueue(new))
                if now, !was { sortOrder = [KeyPathComparator(\Row.position)] }
                if was, !now { sortOrder = [KeyPathComparator(\Row.added, order: .reverse)] }
            }
            .sheet(item: $store.editingQueue) { queue in
                QueueEditor(queue: queue).glassButtons()
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 200)
        } detail: {
            table
        }
        .searchable(text: $search)
        .focusedSceneValue(\.sidebar, $filter)
        .toolbar { toolbar }
        .sheet(isPresented: Binding(
            get: { store.showAddURL || !store.captures.isEmpty || !store.videos.isEmpty || !store.torrents.isEmpty || !store.batches.isEmpty || !store.models.isEmpty },
            set: { if !$0 { store.showAddURL = false } }
        )) {
            Group {
                if let capture = store.captures.first {
                    CaptureSheet(info: capture).id(capture.id)
                } else if let video = store.videos.first {
                    VideoSheet(capture: video).id(video.id)
                } else if let torrent = store.torrents.first {
                    TorrentSheet(request: torrent).id(torrent.id)
                } else if let batch = store.batches.first {
                    BatchSheet(batch: batch).id(batch.id)
                } else if let model = store.models.first {
                    ModelSheet(request: model).id(model.id)
                } else {
                    AddURLSheet()
                }
            }
            .glassButtons()
        }
        .sheet(item: $store.editingItem) { item in
            PropertiesSheet(item: item).glassButtons()
        }
        .sheet(item: $store.grabber) { request in
            GrabberSheet(request: request).glassButtons()
        }
        .alert("Facet", isPresented: Binding(get: { store.error != nil }, set: { _ in store.error = nil })) {
            Button("OK") {}
        } message: {
            Text(store.error ?? "")
        }
        .alert("Downloads Finished", isPresented: Binding(get: { store.pendingAction != nil }, set: { _ in store.pendingAction = nil })) {
            Button("Cancel", role: .cancel) { store.invoke("cancel_post_action") }
            Button("OK") {}
        } message: {
            Text(store.pendingAction ?? "")
        }
        .alert(
            deletion?.withFiles == true ? "Delete with Files?" : permanent ? "Delete permanently?" : "Move to Trash?",
            isPresented: Binding(get: { deletion != nil }, set: { _ in deletion = nil }),
            presenting: deletion
        ) { deletion in
            if !deletion.withFiles {
                Button(permanent ? "Delete" : "Move to Trash") { delete(deletion.ids, files: false) }
            }
            Button("Delete with Files", role: .destructive) { delete(deletion.ids, files: true) }
            Button("Cancel", role: .cancel) {}
        } message: { deletion in
            let name = selected(deletion.ids).first?.fileName ?? ""
            let one = deletion.ids.count == 1
            if deletion.withFiles {
                Text(one ? "“\(name)” and its downloaded file will be deleted. The file can't be restored."
                    : "\(deletion.ids.count) downloads and their files will be deleted. The files can't be restored.")
            } else {
                let what = one ? "“\(name)”" : "\(deletion.ids.count) downloads"
                Text((permanent ? "\(what) will be removed from the list."
                    : "\(what) will move to the trash. You can restore \(one ? "it" : "them") from there.")
                    + " Delete with Files also deletes \(one ? "the downloaded file" : "the downloaded files") from disk.")
            }
        }
        .frame(minWidth: 760, minHeight: 400)
    }

    private var table: some View {
        let rows = rows
        // The selected finished files, in the list's order, for Quick Look.
        let files = rows.filter { selection.contains($0.id) && $0.status == .completed }.map(\.item.fileURL)
        let quickLook = { preview = preview == nil ? files.first : nil }
        return Table(of: Row.self, selection: $selection, sortOrder: $sortOrder) {
            TableColumn("Name", value: \.name) { row in
                Label {
                    Text(row.name).lineLimit(1).truncationMode(.middle)
                } icon: {
                    Image(nsImage: NSWorkspace.shared.icon(
                        for: UTType(filenameExtension: (row.name as NSString).pathExtension) ?? .data))
                        .resizable().frame(width: 18, height: 18)
                }
            }
            .width(min: 160, ideal: 240)
            TableColumn("Size", value: \.size) { row in
                Text(row.size >= 0 ? bytes(row.size) : "—").monospacedDigit()
            }
            .width(80)
            TableColumn("Status", value: \.fraction) { row in
                StatusCell(row: row)
            }
            .width(min: 140, ideal: 160)
            TableColumn("Speed", value: \.speed) { row in
                Text(row.speed > 0 ? bytes(row.speed) + "/s" : "").monospacedDigit()
            }
            .width(90)
            TableColumn("Time Left", value: \.eta) { row in
                Text(row.status.isActive && row.eta != .max
                    ? Duration.seconds(row.eta).formatted(.units(allowed: [.hours, .minutes, .seconds], width: .narrow))
                    : "")
                    .monospacedDigit()
            }
            .width(80)
            TableColumn("Added", value: \.added) { row in
                Text(Date(timeIntervalSince1970: Double(row.added) / 1000), format: .dateTime.month().day().hour().minute())
                    .foregroundStyle(.secondary)
            }
            .width(110)
        } rows: {
            // Finished files drag out into Finder, a chat or an e-mail, the selected ones together.
            ForEach(rows) { row in
                TableRow(row).itemProvider(row.status != .completed ? nil : {
                    FileManager.default.fileExists(atPath: row.item.fileURL.path)
                        ? NSItemProvider(contentsOf: row.item.fileURL) : nil
                })
            }
        }
        .contextMenu(forSelectionType: String.self) { ids in
            menu(for: ids)
        } primaryAction: { ids in
            // Finished files open; everything else shows its details.
            for item in ids.compactMap({ store.items[$0] }) {
                if item.status == .completed {
                    NSWorkspace.shared.open(item.fileURL)
                } else {
                    openWindow(id: "details", value: item.id)
                }
            }
        }
        // The menu bar's Downloads menu acts on the selection while the list has the keyboard,
        // and so do these keys: never while typing in the search field or a sheet.
        .focusedValue(\.downloads, active != .key ? nil : DownloadsTarget(
            ids: selection, filter: filter, permanent: permanent,
            delete: { askToDelete(selection, withFiles: $0) }, quickLook: quickLook))
        .onKeyPress(.space) {
            guard preview != nil || !files.isEmpty else { return .ignored }
            quickLook()
            return .handled
        }
        .onDeleteCommand { if !selection.isEmpty { askToDelete(selection) } }
        .onCopyCommand {
            let addresses = selected(selection).map(\.url)
            return addresses.isEmpty ? [] : [NSItemProvider(object: addresses.joined(separator: "\n") as NSString)]
        }
        .quickLookPreview($preview, in: files)
        // Quick Look follows the selection, as in Finder.
        .onChange(of: selection) { if preview != nil { preview = files.first } }
        .overlay {
            if rows.isEmpty {
                ContentUnavailableView(
                    search.isEmpty ? "No Downloads" : "No Results", systemImage: "arrow.down.circle",
                    description: Text(search.isEmpty && filter == .all ? "Press ⌘N to add an address." : ""))
            }
        }
        .navigationTitle("Facet")
    }

    private func isQueue(_ filter: Filter?) -> Bool {
        if case .queue = filter { true } else { false }
    }

    @ViewBuilder private func queueMenu(_ queue: Queue) -> some View {
        if queue.running {
            Button("Stop Queue") { store.invoke("stop_queue", ["id": queue.id]) }
        } else {
            Button("Start Queue") { store.invoke("start_queue", ["id": queue.id]) }
        }
        Button("Edit…") { store.editingQueue = queue }
        if !queue.builtin {
            Divider()
            Button("Delete Queue") {
                store.run {
                    store.queues = try await Core.invoke("delete_queue", ["id": queue.id], returning: [Queue].self)
                }
                if filter == .queue(queue.id) { filter = .all }
            }
        }
    }

    private func selected(_ ids: Set<String>) -> [DownloadItem] {
        ids.compactMap { store.items[$0] }
    }

    private func status(_ item: DownloadItem) -> Status {
        store.progress[item.id]?.status ?? item.status
    }

    @ToolbarContentBuilder private var toolbar: some ToolbarContent {
        let items = selected(selection)
        ToolbarItemGroup {
            Button("New Download", systemImage: "plus") { store.showAddURL = true }
            Button("Resume", systemImage: "play.fill") { store.invoke("start_items", ["ids": Array(selection)]) }
                .disabled(!items.contains { status($0).canResume && !$0.trashed })
            Button("Pause", systemImage: "pause.fill") { store.invoke("pause_items", ["ids": Array(selection)]) }
                .disabled(!items.contains { status($0).canPause })
            Button("Delete", systemImage: "trash") { askToDelete(selection) }
                .disabled(items.isEmpty)
        }
    }

    @ViewBuilder private func menu(for ids: Set<String>) -> some View {
        let items = selected(ids)
        if let first = items.first {
            if filter == .trash {
                Button("Put Back") { store.invoke("restore_items", ["ids": Array(ids)]) }
                Button("Delete from List…") { askToDelete(ids) }.shortcut(.moveToTrash)
                Divider()
                Button("Empty Trash") { store.invoke("empty_trash") }.shortcut(.emptyTrash)
            } else {
                if items.contains(where: { status($0).canResume }) {
                    Button("Resume") { store.invoke("start_items", ["ids": Array(ids)]) }.shortcut(.resume)
                }
                if items.contains(where: { status($0).canPause }) {
                    Button("Pause") { store.invoke("pause_items", ["ids": Array(ids)]) }.shortcut(.pause)
                }
                if first.status == .completed {
                    Button("Open") { NSWorkspace.shared.open(first.fileURL) }.shortcut(.open)
                    Button("Show in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting(
                            items.filter { $0.status == .completed }.map(\.fileURL))
                    }
                    .shortcut(.showInFinder)
                    if items.count == 1 { ToolsMenu(item: first) { openWindow(id: "tools") } }
                    if items.count == 1, first.isArchive { Button("Extract") { store.extract(first) } }
                }
                if items.count == 1, first.kind == "torrent" {
                    Button("Choose Files…") { store.torrents.append(TorrentRequest(source: "", item: first)) }
                }
                Button("Details") { openWindow(id: "details", value: first.id) }
                    .shortcut(.details)
                Button("Properties…") { store.editingItem = first }.shortcut(.properties)
                Button("Copy Address") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(items.map(\.url).joined(separator: "\n"), forType: .string)
                }
                .keyboardShortcut("c")
                Menu("Add to Queue") {
                    ForEach(store.queues) { queue in
                        Button(queue.name) { store.invoke("assign_to_queue", ["ids": Array(ids), "queueId": queue.id]) }
                    }
                }
                if items.contains(where: { $0.queueId != nil }) {
                    Button("Remove from Queue") { store.invoke("assign_to_queue", ["ids": Array(ids), "queueId": NSNull()]) }
                }
                if isQueue(filter) {
                    Button("Move Up") { store.invoke("move_in_queue", ["ids": Array(ids), "delta": -1]) }
                        .shortcut(.moveUp)
                    Button("Move Down") { store.invoke("move_in_queue", ["ids": Array(ids), "delta": 1]) }
                        .shortcut(.moveDown)
                }
                Divider()
                Button(permanent ? "Delete" : "Move to Trash") { askToDelete(ids) }.shortcut(.moveToTrash)
                Button("Delete with Files…") { askToDelete(ids, withFiles: true) }
                    .shortcut(.deleteWithFiles)
            }
        } else if filter == .trash {
            Button("Empty Trash") { store.invoke("empty_trash") }.shortcut(.emptyTrash)
        } else {
            Button("Resume All") { store.invoke("resume_all") }.shortcut(.resumeAll)
            Button("Pause All") { store.invoke("pause_all") }.shortcut(.pauseAll)
            Button("Remove Completed") { store.invoke("remove_completed") }
            Divider()
            WhenDoneMenu()
        }
    }

    /// Asks first, unless "Confirm before deleting" is off; with files and from the trash it always asks.
    private func askToDelete(_ ids: Set<String>, withFiles: Bool = false) {
        if withFiles || filter == .trash || store.settings["general"]["confirmDelete"].bool ?? true {
            deletion = Deletion(ids: ids, withFiles: withFiles)
        } else {
            delete(ids, files: false)
        }
    }

    /// To the list's trash; from the trash, or with the trash turned off, off the list for good.
    private func delete(_ ids: Set<String>, files: Bool) {
        store.invoke("delete_items", ["ids": Array(ids), "deleteFiles": files, "permanent": filter == .trash])
        selection.subtract(ids)
    }
}

private struct StatusCell: View {
    let row: Row

    var body: some View {
        switch row.status {
        case .completed:
            Text("Completed").foregroundStyle(.secondary)
        case .failed:
            Text(row.item.error ?? "Failed").foregroundStyle(.red).lineLimit(1).help(row.item.error ?? "")
        default:
            HStack(spacing: 8) {
                ProgressView(value: min(max(row.fraction, 0), 1)).frame(width: 70)
                Text(row.status.isActive && row.fraction > 0
                    ? row.fraction.formatted(.percent.precision(.fractionLength(0)))
                    : row.status.label)
                    .monospacedDigit().lineLimit(1)
            }
            // "Retrying in 4 s", "Muxing", ...
            .help(row.progress?.detail ?? "")
        }
    }
}

func bytes(_ count: Int64) -> String {
    count.formatted(.byteCount(style: .file, spellsOutZero: false))
}
