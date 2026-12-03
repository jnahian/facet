import SwiftUI

/// "Properties": a download's name, address, folder and the rest of what can be changed later.
struct PropertiesSheet: View {
    let item: DownloadItem
    private var store = Store.shared
    @State private var name = ""
    @State private var url = ""
    @State private var folder = ""
    @State private var category = ""
    @State private var connections = 8
    @State private var checksum = ""
    @State private var user = ""
    @State private var password = ""
    @State private var description = ""
    @State private var error: String?

    init(item: DownloadItem) {
        self.item = item
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                TextField("Name", text: $name)
                // A torrent has no address to replace.
                TextField("Address", text: $url).disabled(item.kind == "torrent")
                LabeledContent("Save to") {
                    Text((folder as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.head)
                    Button("Choose…") { folder = chooseFolder(from: folder) ?? folder }
                }
                Picker("Category", selection: $category) {
                    ForEach(store.categories) { Text($0.name).tag($0.id) }
                }
                Stepper("Connections: \(connections)", value: $connections,
                        in: 1...max(1, Int(store.settings["downloads"]["maxConnections"].number ?? 32)))
                // Checked when the download finishes.
                TextField("Checksum", text: $checksum, prompt: Text("md5:…, sha1:… or sha256:…"))
                TextField("User name", text: $user, prompt: Text("Unchanged"))
                SecureField("Password", text: $password, prompt: Text("Unchanged"))
                TextField("Description", text: $description, axis: .vertical)
                if let error {
                    Text(error).foregroundStyle(.red)
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Show in Finder") {
                    if FileManager.default.fileExists(atPath: item.fileURL.path) {
                        NSWorkspace.shared.activateFileViewerSelecting([item.fileURL])
                    } else {
                        NSWorkspace.shared.open(URL(fileURLWithPath: item.saveDir))
                    }
                }
                Spacer()
                Button("Cancel", role: .cancel) { store.editingItem = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Save", action: save)
                    .keyboardShortcut(.defaultAction).prominentGlassButton()
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 520)
        .onAppear {
            name = item.fileName
            url = item.url
            folder = item.saveDir
            category = item.category
            connections = item.connections
            checksum = item.checksum ?? ""
            description = item.description
        }
    }

    /// Sends only what changed; a finished file is renamed or moved on disk by the core.
    private func save() {
        var patch: [String: Any] = [:]
        if name != item.fileName { patch["fileName"] = name }
        if url != item.url { patch["url"] = url.trimmingCharacters(in: .whitespaces) }
        if folder != item.saveDir { patch["saveDir"] = folder }
        if category != item.category { patch["category"] = category }
        if connections != item.connections { patch["connections"] = connections }
        if checksum != item.checksum ?? "" { patch["checksum"] = checksum.isEmpty ? NSNull() : checksum }
        if description != item.description { patch["description"] = description }
        if !user.isEmpty {
            patch["username"] = user
            patch["password"] = password
        }
        guard !patch.isEmpty else {
            store.editingItem = nil
            return
        }
        Task {
            do {
                try await Core.invoke("update_item", ["id": item.id, "patch": patch])
                store.editingItem = nil
            } catch {
                self.error = error.localizedDescription
            }
        }
    }
}
