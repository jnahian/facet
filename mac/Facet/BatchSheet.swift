import SwiftUI

/// "Download Links": which of several links to download, and where to.
struct BatchSheet: View {
    let batch: BatchInfo
    private var store = Store.shared
    @State private var checked: Set<String> = []
    @State private var category = "all"
    @State private var extensions = ""
    /// Nil: each file goes to its category's folder.
    @State private var folder: String?
    /// Names typed here, by address.
    @State private var names: [String: String] = [:]

    init(batch: BatchInfo) {
        self.batch = batch
    }

    private var shown: [BatchInfo.Entry] {
        let wanted = extensions.lowercased().split { " ,;".contains($0) }.map { $0.drop { $0 == "." } }
        return batch.entries.filter { entry in
            (category == "all" || entry.category == category)
                && (wanted.isEmpty || wanted.contains(Substring((entry.fileName as NSString).pathExtension.lowercased())))
        }
    }
    private var selected: [BatchInfo.Entry] { batch.entries.filter { checked.contains($0.url) } }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(batch.title).font(.headline).lineLimit(1)
                Spacer()
                Picker("Category", selection: $category) {
                    Text("All (\(batch.entries.count))").tag("all")
                    ForEach(store.categories) { category in
                        let count = batch.entries.count { $0.category == category.id }
                        if count > 0 { Text("\(category.name) (\(count))").tag(category.id) }
                    }
                }
                .labelsHidden().fixedSize()
                TextField("Extensions", text: $extensions, prompt: Text("Extensions: zip pdf"))
                    .textFieldStyle(.roundedBorder).frame(width: 150)
            }
            .padding(20)
            List(shown) { entry in
                HStack(spacing: 10) {
                    Toggle(entry.fileName, isOn: Binding(
                        get: { checked.contains(entry.url) },
                        set: { if $0 { checked.insert(entry.url) } else { checked.remove(entry.url) } }))
                        .labelsHidden()
                    VStack(alignment: .leading, spacing: 1) {
                        TextField("Name", text: Binding(
                            get: { names[entry.url] ?? entry.fileName },
                            set: { names[entry.url] = $0 }))
                            .textFieldStyle(.plain)
                        Text([entry.text, URL(string: entry.url)?.host()].compactMap { $0 }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Text(store.categories.first { $0.id == entry.category }?.name ?? "")
                        .foregroundStyle(.secondary).frame(width: 100, alignment: .leading)
                    Text(entry.size.map(bytes) ?? "—").monospacedDigit().frame(width: 70, alignment: .trailing)
                }
                .opacity(checked.contains(entry.url) ? 1 : 0.5)
            }
            .overlay {
                if shown.isEmpty { Text("No links match the filter.").foregroundStyle(.secondary) }
            }
            .frame(height: 300)
            HStack {
                Text("Save to")
                Spacer()
                Text(folder.map { ($0 as NSString).abbreviatingWithTildeInPath } ?? "Each category's folder")
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                Button("Choose…") { folder = chooseFolder(from: folder ?? store.folder(for: "")) ?? folder }
                RecentFolders(folder: Binding(get: { folder ?? "" }, set: { folder = $0 }))
                if folder != nil {
                    Button("Reset") { folder = nil }
                }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            HStack {
                Button("Cancel", role: .cancel) {
                    store.invoke("cancel_batch", ["id": batch.id])
                    store.batches.removeAll { $0.id == batch.id }
                }
                .keyboardShortcut(.cancelAction)
                // Both act on the links the filter shows.
                Button("Select All") { checked.formUnion(shown.map(\.url)) }
                Button("Select None") { checked.subtract(shown.map(\.url)) }
                Spacer()
                // Sizes are known only for links a page gave them for.
                let size = selected.reduce(0) { $0 + ($1.size ?? 0) }
                Text("\(selected.count) of \(batch.entries.count)" + (size > 0 ? " · \(bytes(size))" : ""))
                    .foregroundStyle(.secondary).monospacedDigit()
                Group {
                    Menu("Download Later") {
                        Section("Add to queue") {
                            ForEach(store.queues) { queue in
                                Button(queue.name) { confirm(["type": "queue", "queueId": queue.id]) }
                            }
                        }
                    } primaryAction: {
                        confirm(["type": "later"])
                    }
                    .fixedSize()
                    Button("Download \(selected.count)") { confirm(["type": "now"]) }
                        .keyboardShortcut(.defaultAction).prominentGlassButton()
                }
                .disabled(selected.isEmpty)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 720)
        .onAppear { checked = Set(batch.entries.map(\.url)) }
    }

    private func confirm(_ mode: [String: Any]) {
        var decision: [String: Any] = [
            "id": batch.id, "urls": selected.map(\.url), "mode": mode,
            "names": names.filter { !$0.value.trimmingCharacters(in: .whitespaces).isEmpty },
        ]
        if let folder { decision["saveDir"] = folder }
        store.run {
            try await Core.invoke("confirm_batch", ["decision": decision])
            store.batches.removeAll { $0.id == batch.id }
        }
    }
}
