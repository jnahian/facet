import SwiftUI

/// Asks for an address; the core then opens the Download File sheet for it.
struct AddURLSheet: View {
    private var store = Store.shared
    @State private var url = ""
    @State private var error: String?
    @State private var busy = false
    /// What the range in the address makes, as the core expands it.
    @State private var range: RangePreview?

    private struct RangePreview: Decodable, Sendable {
        let count: Int
        let first: String
        let last: String
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Download").font(.headline)
            TextField("Address", text: $url, prompt: Text("https://, ftp:// or magnet:"), axis: .vertical)
                .lineLimit(1...6)
                .textFieldStyle(.roundedBorder)
                .onSubmit(add)
            Text("Several addresses, or a range such as photo-[001-120].jpg, give a list to choose from.")
                .font(.callout).foregroundStyle(.secondary)
            if let range {
                VStack(alignment: .leading, spacing: 2) {
                    Text(range.first).lineLimit(1).truncationMode(.middle)
                    Text("… \(range.count) addresses …").foregroundStyle(.secondary)
                    Text(range.last).lineLimit(1).truncationMode(.middle)
                }
                .font(.callout.monospaced())
            }
            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { store.showAddURL = false }
                    .keyboardShortcut(.cancelAction)
                Button("Continue", action: add)
                    .keyboardShortcut(.defaultAction).prominentGlassButton()
                    .disabled(busy || url.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 460)
        .onAppear {
            let pasted = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !pasted.contains(where: \.isWhitespace), pasted.contains("://") || pasted.hasPrefix("magnet:") {
                url = pasted
            }
        }
        .task(id: url) {
            let text = url.trimmingCharacters(in: .whitespaces)
            var made: RangePreview?
            if text.contains("["), !text.contains(where: \.isWhitespace) {
                made = try? await Core.invoke("expand_pattern", ["pattern": text], returning: RangePreview.self)
            }
            // An answer for text that has changed since is dropped.
            if !Task.isCancelled { range = made.flatMap { $0.count > 1 ? $0 : nil } }
        }
    }

    private func add() {
        busy = true
        Task {
            do {
                // A list gets a sheet of its own, which the core asks for.
                if url.split(whereSeparator: \.isWhitespace).count > 1 {
                    try await Core.invoke("batch_from_text", ["text": url])
                } else if url.contains(/\[(\d+-\d+|[A-Za-z]-[A-Za-z])(:\d+)?\]/) {
                    try await Core.invoke("batch_from_pattern", ["pattern": url.trimmingCharacters(in: .whitespaces)])
                } else if url.wholeMatch(of: /\s*(datasets\/)?[A-Za-z0-9][\w-]*\/[\w.-]+\s*/) != nil {
                    // A Hugging Face model's name ("Qwen/Qwen3-8B").
                    store.models.append(ModelRequest(source: url.trimmingCharacters(in: .whitespaces)))
                } else {
                    let info = try await Core.invoke("add_url", ["url": url], returning: CaptureInfo.self)
                    // So do a video page, a torrent and a Hugging Face model (it has no file name).
                    if info.kind != "video", info.kind != "torrent", !info.fileName.isEmpty { store.addCapture(info) }
                }
                store.showAddURL = false
            } catch {
                self.error = error.localizedDescription
            }
            busy = false
        }
    }
}

/// The "Download File" dialog: name and folder for a download the core is asking about.
struct CaptureSheet: View {
    let info: CaptureInfo
    private var store = Store.shared
    @Environment(\.openWindow) private var openWindow
    @State private var name = ""
    @State private var folder = ""
    @State private var category = ""
    /// The folder was chosen by hand: a new category no longer moves it.
    @State private var folderChosen = false
    @State private var user = ""
    @State private var password = ""
    @State private var conflict = "rename"
    @State private var note = ""
    /// Make this folder the category's.
    @State private var remember = false
    @State private var ownFolder = false

    init(info: CaptureInfo) {
        self.info = info
    }

    private var free: Int64? { freeSpace(in: folder) }
    private var lowSpace: Bool {
        if let size = info.size, let free { size > free } else { false }
    }
    /// The folder "Put it in its own folder" makes: the file's name without its extension.
    private var ownFolderPath: String {
        let stem = name.replacing(/\.[^.\/\\]{1,12}$/, with: "").replacing(/[. ]+$/, with: "")
        return (folder as NSString).appendingPathComponent(stem.isEmpty ? name : stem)
    }
    /// A ZIP over HTTP(S) from a server that sends parts: its list of files can be read first.
    private var isZip: Bool {
        let mime = info.mime?.split(separator: ";").first?.trimmingCharacters(in: .whitespaces).lowercased() ?? ""
        return info.kind == "http" && info.resumable == true
            && (info.fileName.lowercased().hasSuffix(".zip")
                || ["application/zip", "application/x-zip-compressed", "application/x-zip"].contains(mime))
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                LabeledContent("Address") {
                    Text(info.url).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                }
                TextField("Name", text: $name)
                LabeledContent("Size") {
                    if info.probing {
                        ProgressView().controlSize(.small)
                    } else {
                        Text(info.size.map(bytes) ?? "Unknown")
                    }
                    if let free {
                        Text("\(bytes(free)) free").foregroundStyle(lowSpace ? .red : .secondary)
                    }
                }
                if isZip {
                    ZipContents(captureId: info.id, folder: folder)
                }
                LabeledContent("Save to") {
                    Text((folder as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.head)
                    Button("Choose…") {
                        guard let chosen = chooseFolder(from: folder) else { return }
                        folder = chosen
                        folderChosen = true
                    }
                    RecentFolders(folder: Binding(get: { folder }, set: {
                        folder = $0
                        folderChosen = true
                    }))
                }
                Picker("Category", selection: $category) {
                    ForEach(store.categories) { Text($0.name).tag($0.id) }
                }
                Toggle("Remember this folder for \(store.categories.first { $0.id == category }?.name ?? "this category")", isOn: $remember)
                    .disabled(ownFolder)
                Toggle("Put it in its own folder", isOn: $ownFolder)
                    .help((ownFolderPath as NSString).appendingPathComponent(name))
                TextField("Description", text: $note, prompt: Text("Optional note shown in the list"), axis: .vertical)
                    .lineLimit(1...4)
                if info.needsAuth {
                    Section("Sign In") {
                        // The core's own words: the server wants them, or refused the ones given.
                        if let problem = info.probeError {
                            Text(problem).foregroundStyle(.red)
                        }
                        TextField("User name", text: $user)
                        SecureField("Password", text: $password).onSubmit(retry)
                        Button("Try Again", action: retry).disabled(info.probing)
                    }
                }
                if let already = info.already.flatMap({ store.items[$0] }) {
                    LabeledContent {
                        Button("Details") { openWindow(id: "details", value: already.id) }
                    } label: {
                        Label("Already in your list: \(already.fileName) (\(already.status.label))", systemImage: "info.circle")
                    }
                }
                if info.exists {
                    Picker(selection: $conflict) {
                        Text("Keep Both").tag("rename")
                        Text("Replace").tag("overwrite")
                    } label: {
                        Label("A file with this name already exists.", systemImage: "exclamationmark.triangle")
                    }
                    .pickerStyle(.segmented)
                }
                if let problem = info.probeError, !info.needsAuth {
                    Text(problem).foregroundStyle(.red)
                } else if info.resumable == false, !info.probing {
                    Text("This server can't resume: one connection, and it starts again from zero if interrupted.")
                        .foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Cancel", role: .cancel) {
                    store.invoke("cancel_capture", ["id": info.id])
                    store.captures.removeAll { $0.id == info.id }
                }
                .keyboardShortcut(.cancelAction)
                Spacer()
                if lowSpace {
                    Text("Not enough free space").font(.callout).foregroundStyle(.red)
                }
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
                Button("Download") { confirm(["type": "now"]) }
                    .keyboardShortcut(.defaultAction).prominentGlassButton()
                    .disabled(lowSpace)
            }
            .disabled(name.isEmpty)
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 520)
        .onAppear {
            name = info.fileName
            folder = info.saveDir
            category = info.category
            note = info.description
        }
        // The server's answer may bring a better name and with it another category and its
        // folder: they replace what the user has not changed.
        .onChange(of: info.fileName) { old, new in if name == old { name = new } }
        .onChange(of: info.saveDir) { old, new in if folder == old { folder = new } }
        .onChange(of: info.category) { old, new in if category == old { category = new } }
        .onChange(of: info.description) { if note.isEmpty { note = info.description } }
        .onChange(of: category) {
            if !folderChosen, category != info.category { folder = store.folder(for: category) }
        }
    }

    private func retry() {
        store.invoke("reprobe_capture", ["id": info.id, "username": user, "password": password])
    }

    private func confirm(_ mode: [String: Any]) {
        var decision: [String: Any] = [
            "id": info.id, "fileName": name, "saveDir": ownFolder ? ownFolderPath : folder, "category": category,
            "description": note, "rememberDir": remember && !ownFolder, "mode": mode,
        ]
        if !user.isEmpty { decision["username"] = user }
        if !password.isEmpty { decision["password"] = password }
        if info.exists { decision["conflict"] = conflict }
        store.run {
            try await Core.invoke("confirm_capture", ["decision": decision])
            store.captures.removeAll { $0.id == info.id }
        }
    }
}

/// Free bytes on the folder's disk (the folder may not exist yet).
func freeSpace(in folder: String) -> Int64? {
    var url = URL(fileURLWithPath: folder)
    while url.path != "/", !FileManager.default.fileExists(atPath: url.path) { url.deleteLastPathComponent() }
    return (try? url.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
        .volumeAvailableCapacityForImportantUsage
}

/// Asks for a folder, starting in `folder`.
@MainActor func chooseFolder(from folder: String) -> String? {
    let panel = NSOpenPanel()
    panel.canChooseFiles = false
    panel.canChooseDirectories = true
    panel.canCreateDirectories = true
    panel.directoryURL = URL(fileURLWithPath: folder)
    return panel.runModal() == .OK ? panel.url?.path : nil
}

/// The folders downloads went to lately, as a menu beside a Choose… button.
struct RecentFolders: View {
    @Binding var folder: String

    var body: some View {
        let recent = Store.shared.settings["downloads"]["recentDirs"].strings
        if !recent.isEmpty {
            Menu {
                Section("Recent folders") {
                    ForEach(recent, id: \.self) { dir in
                        Toggle((dir as NSString).abbreviatingWithTildeInPath, isOn: Binding(get: { folder == dir }, set: { _ in folder = dir }))
                    }
                }
            } label: {
                Label("Recent folders", systemImage: "clock.arrow.circlepath").labelStyle(.iconOnly)
            }
            .fixedSize().help("Recent folders")
        }
    }
}
