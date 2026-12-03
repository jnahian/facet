import SwiftUI

/// A Hugging Face model waiting in the Download a Model sheet: its name or link, or "" to search.
struct ModelRequest: Identifiable, Sendable {
    let id = UUID()
    let source: String
}

// Mirrors of crates/prism-core/src/huggingface.rs: only the fields the sheet shows or sends back.

struct ModelRepo: Decodable, Sendable {
    struct File: Codable, Sendable {
        let path: String
        let size: Int64
        /// Checked after the download.
        let sha256: String?
    }
    /// One GGUF version ("Q4_K_M") with its files.
    struct Variant: Decodable, Sendable {
        let label: String
        let files: [String]
        let size: Int64
    }
    struct Suggestion: Decodable, Sendable {
        let variants: [Variant]
        /// The version Prism recommends.
        let variant: String?
        /// Files that go with every version.
        let extras: [String]
        let files: [String]
    }
    /// model or dataset.
    let kind: String
    let id: String
    let sha: String
    let gated: Bool
    let downloads: Int64?
    let pipelineTag: String?
    let gguf: Bool
    let files: [File]
    let pageUrl: String
    let folder: String
    let suggestion: Suggestion
}

struct ModelHit: Decodable, Identifiable, Sendable {
    let id: String
    let downloads: Int64?
    let gguf: Bool
    let gated: Bool
}

struct ModelContext: Decodable, Sendable {
    /// Where the access token comes from; nil without one.
    let token: String?
    /// LM Studio's models folder, when it is installed.
    let lmStudio: String?
}

/// The files already in the folder, and the ones already in the list.
struct ModelPresent: Decodable, Sendable {
    var onDisk: [String] = []
    var listed: [String] = []
}

/// "Download a model" from Hugging Face: find a model by name, link or search, pick its files
/// (one GGUF version, or the weights in one format, is suggested) and they download one after
/// another in the "Hugging Face" queue, each checked by SHA-256.
struct ModelSheet: View {
    let request: ModelRequest
    private var store = Store.shared
    @State private var query: String
    /// The name or link the repository below was asked for.
    @State private var loaded = ""
    @State private var loading = false
    @State private var hits: [ModelHit]?
    @State private var repo: ModelRepo?
    @State private var tree: [TorrentNode] = []
    /// An `hf:` code from the core.
    @State private var problem: String?
    @State private var context: ModelContext?
    @State private var selected = Set<Int>()
    @State private var open = Set<String>()
    @State private var variant: String?
    @State private var folder = ""
    @State private var present = ModelPresent()
    @State private var token = ""
    @State private var failure: String?
    @State private var busy = false

    init(request: ModelRequest) {
        self.request = request
        _query = State(initialValue: request.source)
    }

    private var size: Int64 { selected.reduce(0) { $0 + (repo?.files[$1].size ?? 0) } }
    private var free: Int64? { freeSpace(in: folder) }
    private var lowSpace: Bool { free.map { size > $0 } ?? false }
    private var done: Set<String> { Set(present.onDisk + present.listed) }
    /// A gated model's files need the token: without one every file would fail.
    private var blocked: Bool { repo?.gated == true && context != nil && context?.token == nil }
    private var needsToken: Bool { problem == "hf:needsToken" || problem == "hf:badToken" || blocked }
    private var ready: Bool { repo != nil && !selected.isEmpty && !busy && !blocked }
    /// A name (`owner/name`, `datasets/owner/name`) or a link: opened straight away, not searched.
    private var isName: Bool {
        query.wholeMatch(of: /\s*(https?:\/\/.*|(datasets\/)?[\w.-]+\/[\w.-]+)\s*/.ignoresCase()) != nil
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Form {
                Section {
                    TextField("Model", text: $query, prompt: Text("Model name, link or search (e.g. Qwen/Qwen3-8B)"))
                        .onSubmit {
                            if isName { show(query) } else if let first = hits?.first { show(first.id) }
                        }
                    if let problem {
                        Text(problemText(problem)).foregroundStyle(.red)
                    }
                }
                if needsToken { tokenSection }
                if let repo {
                    files(of: repo)
                    Section {
                        LabeledContent("Save to") {
                            Text((folder as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.head)
                            Button("Choose…") {
                                if let chosen = chooseFolder(from: folder) { folder = chosen }
                            }
                        }
                        if let lmStudio = context?.lmStudio {
                            Button("Save into LM Studio’s models folder") {
                                folder = (lmStudio as NSString).appendingPathComponent(repo.id)
                            }
                            .buttonStyle(.link)
                        }
                    }
                } else if let hits, !loading {
                    Section(query.trimmingCharacters(in: .whitespaces).isEmpty || isName ? "Trending on Hugging Face" : "Models") {
                        if hits.isEmpty { Text("No models found.").foregroundStyle(.secondary) }
                        ForEach(hits) { hit in
                            Button { show(hit.id) } label: {
                                HStack(spacing: 8) {
                                    Text(hit.id).foregroundStyle(.primary).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    if hit.gguf { Text("GGUF").foregroundStyle(.tint) }
                                    if hit.gated { Image(systemName: "lock").accessibilityLabel("Gated") }
                                    if let downloads = hit.downloads {
                                        Label(downloads.formatted(.number.notation(.compactName)), systemImage: "arrow.down")
                                            .monospacedDigit().help("Downloads")
                                    }
                                }
                                .foregroundStyle(.secondary)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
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
        .task {
            context = try? await Core.invoke("hf_context", returning: ModelContext.self)
            if !request.source.isEmpty { show(request.source) }
        }
        // Typing searches, a moment after the last key ("": what's trending); a name or link
        // waits for Return.
        .task(id: query) {
            let text = query.trimmingCharacters(in: .whitespaces)
            if text != loaded { (repo, loaded, loading) = (nil, "", false) }
            guard !isName, repo == nil else { return }
            if !text.isEmpty { try? await Task.sleep(for: .milliseconds(350)) }
            guard !Task.isCancelled else { return }
            do {
                let found = try await Core.invoke("hf_search", ["query": text], returning: [ModelHit].self)
                if !Task.isCancelled { hits = found }
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
        // What's in the folder or the list already isn't downloaded again.
        .task(id: "\(repo?.sha ?? "") \(folder)") {
            guard let repo else { return }
            let args: [String: Any] = [
                "kind": repo.kind, "id": repo.id, "sha": repo.sha, "folder": folder, "files": jsonObject(repo.files),
            ]
            guard let found = try? await Core.invoke("hf_present", ["args": args], returning: ModelPresent.self),
                !Task.isCancelled
            else { return }
            present = found
            let done = done
            selected = selected.filter { !done.contains(repo.files[$0].path) }
        }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "cube.transparent.fill").font(.system(size: 36)).foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(repo?.id ?? "Download a model").font(.headline).lineLimit(2)
                if let repo {
                    HStack(spacing: 8) {
                        if let tag = repo.pipelineTag { Text(tag) }
                        if repo.gguf { Text("GGUF") }
                        if repo.gated { Label("Gated", systemImage: "lock") }
                        if let downloads = repo.downloads {
                            Label(downloads.formatted(.number.notation(.compactName)), systemImage: "arrow.down").help("Downloads")
                        }
                        if let page = URL(string: repo.pageUrl) { Link("Open on Hugging Face", destination: page) }
                    }
                    .font(.callout).foregroundStyle(.secondary)
                } else if loading {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Reading the model’s files…").font(.callout).foregroundStyle(.secondary)
                    }
                } else {
                    Text("From Hugging Face").font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            if repo != nil {
                VStack(alignment: .trailing, spacing: 3) {
                    Text(bytes(size)).font(.headline).monospacedDigit()
                    if let free {
                        Text("\(bytes(free)) free").font(.callout).foregroundStyle(lowSpace ? .red : .secondary)
                    }
                }
            }
        }
        .padding([.horizontal, .top], 20)
    }

    private var tokenSection: some View {
        Section("Access Token") {
            Text(blocked && problem == nil
                ? "This model is gated: accept its terms on its Hugging Face page, then add an access token so Facet can download it."
                : "An access token lets Facet download gated and private models. Read access is enough.")
                .foregroundStyle(.secondary)
            SecureField("Access token", text: $token, prompt: Text("hf_…")).onSubmit(saveToken)
            HStack {
                Link("Create a token", destination: URL(string: "https://huggingface.co/settings/tokens")!)
                Spacer()
                Button("Save", action: saveToken).disabled(token.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }

    @ViewBuilder private func files(of repo: ModelRepo) -> some View {
        if !repo.suggestion.variants.isEmpty {
            Section {
                Picker("Version", selection: Binding(get: { variant }, set: { pick($0) })) {
                    ForEach(repo.suggestion.variants, id: \.label) { v in
                        Text("\(v.label) · \(bytes(v.size))\(v.label == repo.suggestion.variant ? " (recommended)" : "")")
                            .tag(String?.some(v.label))
                    }
                }
            }
        }
        Section {
            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(tree) { ModelRow(node: $0, present: present, selected: $selected, open: $open) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 200)
        } header: {
            HStack {
                Text("Files")
                Text("\(selected.count) of \(repo.files.count) selected").foregroundStyle(.secondary)
                Spacer()
                Button("Recommended") { pick(variant) }
                Button("Select All") { selected = Set(repo.files.indices) }
                Button("None") { selected = [] }
            }
            .buttonStyle(.link)
        }
    }

    private var footer: some View {
        HStack {
            Button("Cancel", role: .cancel, action: close)
                .keyboardShortcut(.cancelAction)
            Spacer()
            if blocked || lowSpace {
                Text(blocked ? "Add an access token first" : "Not enough free space").font(.callout).foregroundStyle(.red)
            }
            Menu("Download Later") {
                Button("Start All Now") { add(["type": "now"]) }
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
            Button("Download") { add(nil) }
                .keyboardShortcut(.defaultAction).prominentGlassButton()
                .disabled(!ready || lowSpace)
                .help("The files download one after another in the Hugging Face queue")
        }
        .padding([.horizontal, .bottom], 20)
    }

    private func close() {
        store.models.removeAll { $0.id == request.id }
    }

    private func problemText(_ code: String) -> String {
        switch code {
        case "hf:notFound": "Hugging Face has no model with this name."
        case "hf:needsToken": "Not found. If it’s a private or gated model, add your Hugging Face access token below."
        case "hf:badToken": "Hugging Face didn’t accept the access token."
        case "hf:gated": "This model is gated: accept its terms on its Hugging Face page, then try again."
        case "hf:rateLimited": "Hugging Face asks to slow down. Try again in a minute."
        case "hf:network": "Couldn’t reach Hugging Face. Check the connection."
        default: "Hugging Face didn’t answer as expected. Try again later."
        }
    }

    /// Reads the repository named by `input` (a name or a link) and ticks the suggested files.
    private func show(_ input: String) {
        let name = input.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        (query, loaded, loading, problem, repo) = (name, name, true, nil, nil)
        Task {
            do {
                let found = try await Core.invoke("hf_repo", ["input": name], returning: ModelRepo.self)
                guard loaded == name else { return }
                var root = TorrentNode(id: "", name: "")
                for (i, file) in found.files.enumerated() {
                    root.insert(file.path.split(separator: "/")[...], file: .init(index: i, path: file.path, size: file.size))
                }
                tree = root.children
                // Folders with suggested files in them start open.
                open = Set(tree.filter { node in
                    !node.children.isEmpty && found.suggestion.files.contains { $0.hasPrefix(node.name + "/") }
                }.map(\.id))
                present = ModelPresent()
                folder = found.folder
                variant = found.suggestion.variant
                selected = indexes(of: found.suggestion.files, in: found)
                repo = found
            } catch {
                guard loaded == name else { return }
                problem = error.localizedDescription
            }
            loading = false
        }
    }

    private func indexes(of paths: [String], in repo: ModelRepo) -> Set<Int> {
        let wanted = Set(paths).subtracting(done)
        return Set(repo.files.indices.filter { wanted.contains(repo.files[$0].path) })
    }

    /// Ticks a version's files with the ones every version needs; without versions, the suggestion.
    private func pick(_ label: String?) {
        guard let repo else { return }
        if let chosen = repo.suggestion.variants.first(where: { $0.label == label }) {
            variant = label
            selected = indexes(of: chosen.files + repo.suggestion.extras, in: repo)
        } else {
            selected = indexes(of: repo.suggestion.files, in: repo)
        }
    }

    private func saveToken() {
        let value = token.trimmingCharacters(in: .whitespaces)
        guard !value.isEmpty else { return }
        store.run {
            store.settings = try await Core.invoke(
                "update_settings", ["patch": ["huggingFace": ["token": value]]], returning: JSONValue.self)
            token = ""
            context = try await Core.invoke("hf_context", returning: ModelContext.self)
            if repo == nil { show(query) }
        }
    }

    /// `mode` nil: into the "Hugging Face" queue, which starts.
    private func add(_ mode: [String: Any]?) {
        guard let repo else { return }
        var args: [String: Any] = [
            "kind": repo.kind, "id": repo.id, "sha": repo.sha, "folder": folder,
            "files": jsonObject(selected.sorted().map { repo.files[$0] }),
        ]
        if let mode { args["mode"] = mode }
        busy = true
        Task {
            do {
                try await Core.invoke("hf_add", ["args": args])
                close()
            } catch {
                failure = error.localizedDescription
            }
            busy = false
        }
    }
}

/// A file, or a folder with what is in it; its checkbox takes every file below it.
private struct ModelRow: View {
    let node: TorrentNode
    let present: ModelPresent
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
                    ForEach(node.children) { ModelRow(node: $0, present: present, selected: $selected, open: $open) }
                }
                .padding(.leading, 14)
            } label: {
                label
            }
        }
    }

    private var label: some View {
        let chosen = node.files.filter(selected.contains).count
        // A node's id is its path with a slash in front.
        let path = String(node.id.dropFirst())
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
            if node.children.isEmpty, present.listed.contains(path) || present.onDisk.contains(path) {
                Text(present.listed.contains(path) ? "In the list" : "Downloaded").font(.caption).foregroundStyle(.green)
            }
            Spacer()
            Text(bytes(node.size)).monospacedDigit().foregroundStyle(.secondary)
        }
    }
}
