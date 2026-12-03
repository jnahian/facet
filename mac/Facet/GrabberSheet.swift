import SwiftUI
import UniformTypeIdentifiers

// Mirrors of crates/prism-core/src/grabber.rs, and of `GrabberProject` in model.rs.

/// The rules of a crawl. Fields left out here take the core's defaults.
struct GrabberConfig: Codable, Sendable {
    struct Login: Codable, Sendable {
        var username = ""
        var password = ""
        /// A form to post them to first; without one they are for HTTP authentication.
        var formUrl: String?
    }

    var startUrl = ""
    var depth = 2
    /// subPath, sameHost, sameDomain or any.
    var scope = "sameDomain"
    var extensions: [String] = []
    var includeEmbedded = true
    var filesAnyHost = true
    var maxPages = 2000
    var concurrency = 6
    var exclude = ["logout", "signout"]
    var fetchSizes = true
    var login: Login?
    var cookies = ""
}

struct FoundFile: Decodable, Identifiable, Sendable {
    let url: String
    let fileName: String
    let size: Int64?
    /// The page the link was found on.
    let referer: String
    let depth: Int

    var id: String { url }
}

struct GrabberProject: Decodable, Identifiable, Sendable {
    struct Results: Decodable, Sendable {
        var files: [FoundFile] = []
        var pages = 0
        /// Its crawl has not been saved yet.
        var running = false
    }

    let id: String
    let name: String
    let config: GrabberConfig
    let results: Results

    private enum Keys: CodingKey { case id, name, config, results }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        id = try c.decode(String.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        // Both are free JSON in the database: one an older Prism saved must not stop the start.
        config = (try? c.decode(GrabberConfig.self, forKey: .config)) ?? GrabberConfig()
        results = (try? c.decode(Results.self, forKey: .results)) ?? Results()
    }
}

enum GrabberEvent: Decodable, Sendable {
    case pageVisited(url: String, pages: Int, queued: Int)
    case fileFound(FoundFile)
    case pageError
    /// Sent twice: when the pages are read, and again when the project is saved with its sizes.
    case finished

    private enum Keys: CodingKey { case type, url, pages, queued, file }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "pageVisited":
            self = .pageVisited(
                url: try c.decode(String.self, forKey: .url), pages: try c.decode(Int.self, forKey: .pages),
                queued: try c.decode(Int.self, forKey: .queued))
        case "fileFound": self = .fileFound(try c.decode(FoundFile.self, forKey: .file))
        case "pageError": self = .pageError
        default: self = .finished
        }
    }
}

/// A crawl going on, from its events.
struct Crawl {
    var pages = 0
    var queued = 0
    var errors = 0
    /// The page being read; nil once all are read and the sizes are being looked up.
    var current: String?
    var files: [FoundFile] = []
}

/// What the Site Grabber sheet opens with: a saved project, or none for a new one.
struct GrabberRequest: Identifiable {
    let id = UUID()
    var project: GrabberProject?
}

extension Store {
    func applyGrabber(_ id: String, _ event: GrabberEvent) {
        switch event {
        case .pageVisited(let url, let pages, let queued):
            crawls[id]?.current = url
            crawls[id]?.pages = pages
            crawls[id]?.queued = queued
        case .fileFound(let file): crawls[id]?.files.append(file)
        case .pageError: crawls[id]?.errors += 1
        case .finished:
            crawls[id]?.current = nil
            run {
                self.grabberProjects = try await Core.invoke("grabber_projects", returning: [GrabberProject].self)
                if self.grabberProjects.first(where: { $0.id == id })?.results.running != true { self.crawls[id] = nil }
            }
        }
    }
}

private let presets: [(name: String, extensions: [String])] = [
    ("Images", ["jpg", "jpeg", "png", "gif", "webp", "avif", "svg", "tif", "tiff", "bmp"]),
    ("Video", ["mp4", "mkv", "webm", "mov", "avi", "m4v"]),
    ("Audio", ["mp3", "m4a", "flac", "wav", "ogg", "opus"]),
    ("Documents", ["pdf", "epub", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "txt"]),
    ("Archives", ["zip", "rar", "7z", "tar", "gz", "xz", "zst"]),
    ("Programs", ["exe", "msi", "dmg", "deb", "rpm", "appimage", "iso"]),
]

/// The preset a file belongs to, by its extension.
private func type(of file: FoundFile) -> String {
    let ext = (file.fileName as NSString).pathExtension.lowercased()
    return presets.first { $0.extensions.contains(ext) }?.name ?? "Other"
}

/// The entries of a list typed with commas or spaces.
private func words(_ text: String) -> [String] {
    text.split { " ,;\n".contains($0) }.map(String.init)
}

/// "Site Grabber": follows a site's links from a start page, lists the files it finds, and
/// downloads the chosen ones. The crawl goes on with the sheet closed; its project is in the sidebar.
struct GrabberSheet: View {
    private var store = Store.shared
    @State private var projectId: String?
    @State private var name: String
    @State private var config: GrabberConfig
    @State private var extensions: String
    @State private var exclude: String
    /// The rules are shown, instead of the crawl or its results.
    @State private var editing: Bool
    /// Every file found is downloaded unless it is unchecked here, by address.
    @State private var unchecked: Set<String> = []
    @State private var shownType = "All"
    @State private var search = ""
    @State private var folder: String
    @State private var keepStructure = false

    init(request: GrabberRequest) {
        let store = Store.shared
        var config = request.project?.config ?? GrabberConfig()
        if request.project == nil {
            let defaults = store.settings["grabber"]
            config.depth = Int(defaults["defaultDepth"].number ?? 2)
            config.maxPages = Int(defaults["maxPages"].number ?? 2000)
            config.concurrency = Int(defaults["concurrentRequests"].number ?? 6)
            config.extensions = presets[0].extensions
        }
        let project = request.project
        _projectId = State(initialValue: project?.id)
        _name = State(initialValue: project?.name ?? "")
        _config = State(initialValue: config)
        _extensions = State(initialValue: config.extensions.joined(separator: ", "))
        _exclude = State(initialValue: config.exclude.joined(separator: ", "))
        _editing = State(initialValue: project.map { $0.results.files.isEmpty && store.crawls[$0.id] == nil } ?? true)
        _folder = State(initialValue: store.folder(for: ""))
    }

    private var project: GrabberProject? { store.grabberProjects.first { $0.id == projectId } }
    private var files: [FoundFile] { project?.results.files ?? [] }
    private var shown: [FoundFile] {
        let query = search.lowercased()
        return files.filter { file in
            (shownType == "All" || type(of: file) == shownType)
                && (query.isEmpty || file.fileName.lowercased().contains(query) || file.url.lowercased().contains(query))
        }
    }
    private var selected: [FoundFile] { files.filter { !unchecked.contains($0.url) } }
    private var extensionList: [String] { words(extensions.lowercased()).map { String($0.drop { $0 == "." }) } }
    private var startUrl: String { config.startUrl.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(spacing: 0) {
            if editing {
                rules
            } else if let crawl = projectId.flatMap({ store.crawls[$0] }) {
                progress(crawl)
            } else {
                results
            }
        }
        .frame(width: 720, height: 600)
    }

    // MARK: Rules

    private var rules: some View {
        VStack(spacing: 0) {
            Form {
                Section {
                    TextField("Start page", text: $config.startUrl, prompt: Text("https://example.org/gallery/"))
                    TextField("Project name", text: $name, prompt: Text(URL(string: startUrl)?.host() ?? "My crawl"))
                    Toggle("The site needs a login", isOn: Binding(
                        get: { config.login != nil }, set: { config.login = $0 ? .init() : nil }))
                    if config.login != nil {
                        let login = Binding(get: { config.login ?? .init() }, set: { config.login = $0 })
                        TextField("User name", text: login.username)
                        SecureField("Password", text: login.password)
                        TextField(
                            "Login form address",
                            text: Binding(get: { login.wrappedValue.formUrl ?? "" }, set: { login.wrappedValue.formUrl = $0.isEmpty ? nil : $0 }),
                            prompt: Text("Empty for HTTP authentication"))
                    }
                    TextField("Cookies", text: $config.cookies, prompt: Text("name=value; other=value"))
                } header: {
                    Text("Site Grabber")
                } footer: {
                    Text("Facet follows the links from the start page and lists the files it finds. Cookies are optional: paste a Cookie header to use a browser's session.")
                        .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                Section("Files to collect") {
                    LabeledContent("File types") {
                        HStack(spacing: 4) {
                            ForEach(presets, id: \.name) { preset in
                                Toggle(preset.name, isOn: Binding(
                                    get: { Set(extensionList).isSuperset(of: preset.extensions) },
                                    set: { on in
                                        let rest = extensionList.filter { !preset.extensions.contains($0) }
                                        extensions = (on ? rest + preset.extensions : rest).joined(separator: ", ")
                                    }))
                                    .toggleStyle(.button)
                            }
                        }
                        .controlSize(.small)
                    }
                    TextField("Extensions", text: $extensions, prompt: Text("jpg, png, pdf"))
                    Toggle("Include embedded images and media", isOn: $config.includeEmbedded)
                    Toggle("Accept files hosted on other sites (CDNs)", isOn: $config.filesAnyHost)
                    Toggle("Look up file sizes", isOn: $config.fetchSizes)
                }
                Section("Pages to follow") {
                    Stepper("Link depth: \(config.depth)", value: $config.depth, in: 0...10)
                    Picker("Follow links on", selection: $config.scope) {
                        Text("This folder").tag("subPath")
                        Text("Same host").tag("sameHost")
                        Text("Same site").tag("sameDomain")
                        Text("Any site").tag("any")
                    }
                    TextField("Maximum pages", value: $config.maxPages, format: .number)
                    Stepper("Parallel requests: \(config.concurrency)", value: $config.concurrency, in: 1...32)
                    TextField("Skip addresses containing", text: $exclude, prompt: Text("logout, /tag/, ?sort="))
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Cancel", role: .cancel) { store.grabber = nil }
                    .keyboardShortcut(.cancelAction)
                if project != nil {
                    Button("Back to Results") { editing = false }
                }
                Spacer()
                Button("Start Crawl", action: start)
                    .keyboardShortcut(.defaultAction).prominentGlassButton()
                    .disabled(startUrl.wholeMatch(of: /https?:\/\/\S+\.\S+/) == nil || extensionList.isEmpty)
            }
            .padding(20)
        }
    }

    private func start() {
        var config = config
        config.startUrl = startUrl
        config.extensions = extensionList
        config.exclude = words(exclude)
        config.maxPages = min(max(config.maxPages, 1), 100_000)
        var args: [String: Any] = ["name": name.trimmingCharacters(in: .whitespaces), "config": jsonObject(config)]
        args["projectId"] = projectId
        store.run {
            let project = try await Core.invoke("start_grabber", args, returning: GrabberProject.self)
            store.grabberProjects.removeAll { $0.id == project.id }
            store.grabberProjects.append(project)
            store.crawls[project.id] = Crawl(current: config.startUrl)
            projectId = project.id
            unchecked = []
            editing = false
        }
    }

    // MARK: Crawl

    private func progress(_ crawl: Crawl) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Text(project?.name ?? "").font(.headline)
            HStack {
                count("Pages scanned", "\(crawl.pages) of \(config.maxPages)")
                count("In queue", "\(crawl.queued)")
                count("Matching files", "\(crawl.files.count)")
                count("Errors", "\(crawl.errors)")
            }
            // Nothing in the queue yet, or the sizes being asked for: no share to show.
            ProgressView(value: crawl.current != nil && crawl.queued > 0
                ? Double(crawl.pages) / Double(crawl.pages + crawl.queued) : nil)
                .progressViewStyle(.linear)
            Text(crawl.current ?? "Looking up file sizes…")
                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
            List(crawl.files.suffix(12).reversed()) { file in
                HStack {
                    Text(file.fileName).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    Text(file.referer).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                }
            }
            HStack {
                Button("Close") { store.grabber = nil }
                    .keyboardShortcut(.cancelAction)
                Text("The crawl goes on with this window closed.").foregroundStyle(.secondary)
                Spacer()
                Button("Stop Crawl") { store.invoke("stop_grabber", ["projectId": projectId ?? ""]) }
                    .disabled(crawl.current == nil)
            }
        }
        .padding(20)
    }

    private func count(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: Results

    private var results: some View {
        VStack(spacing: 0) {
            HStack {
                Text(project?.name ?? "").font(.headline).lineLimit(1)
                Spacer()
                Picker("File type", selection: $shownType) {
                    Text("All (\(files.count))").tag("All")
                    ForEach(presets.map(\.name) + ["Other"], id: \.self) { name in
                        let count = files.count { type(of: $0) == name }
                        if count > 0 { Text("\(name) (\(count))").tag(name) }
                    }
                }
                .labelsHidden().fixedSize()
                TextField("Filter", text: $search, prompt: Text("Filter"))
                    .textFieldStyle(.roundedBorder).frame(width: 150)
            }
            .padding(20)
            Table(shown) {
                TableColumn("") { file in
                    Toggle(file.fileName, isOn: Binding(
                        get: { !unchecked.contains(file.url) },
                        set: { if $0 { unchecked.remove(file.url) } else { unchecked.insert(file.url) } }))
                        .labelsHidden()
                }
                .width(20)
                TableColumn("File") { file in
                    Label {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(file.fileName).lineLimit(1).truncationMode(.middle)
                            Text(file.referer).font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                        }
                    } icon: {
                        Image(nsImage: NSWorkspace.shared.icon(
                            for: UTType(filenameExtension: (file.fileName as NSString).pathExtension) ?? .data))
                            .resizable().frame(width: 18, height: 18)
                    }
                    .help(file.url)
                }
                TableColumn("Depth") { file in
                    Text("\(file.depth)").foregroundStyle(.secondary).monospacedDigit()
                }
                .width(50)
                TableColumn("Size") { file in
                    Text(file.size.map(bytes) ?? "—").monospacedDigit()
                }
                .width(80)
            }
            .overlay {
                if shown.isEmpty {
                    Text(files.isEmpty ? "No matching files on \(project?.results.pages ?? 0) pages." : "No files match the filter.")
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Text("Save to")
                Text((folder as NSString).abbreviatingWithTildeInPath)
                    .foregroundStyle(.secondary).lineLimit(1).truncationMode(.head)
                Button("Choose…") { folder = chooseFolder(from: folder) ?? folder }
                Spacer()
                Toggle("Keep the site's folder structure", isOn: $keepStructure)
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            HStack {
                Button("Close") { store.grabber = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Change Rules…") { editing = true }
                // Both act on the files the filter shows.
                Button("Select All") { unchecked.subtract(shown.map(\.url)) }
                Button("Select None") { unchecked.formUnion(shown.map(\.url)) }
                Spacer()
                let size = selected.reduce(0) { $0 + ($1.size ?? 0) }
                Text("\(selected.count) of \(files.count)" + (size > 0 ? " · \(bytes(size))" : ""))
                    .foregroundStyle(.secondary).monospacedDigit()
                Button("Download \(selected.count)", action: download)
                    .keyboardShortcut(.defaultAction).prominentGlassButton()
                    .disabled(selected.isEmpty)
            }
            .padding([.horizontal, .bottom], 20)
        }
    }

    private func download() {
        let args: [String: Any] = [
            "projectId": projectId ?? "", "urls": selected.map(\.url), "saveDir": folder, "keepStructure": keepStructure,
        ]
        store.run {
            try await Core.invoke("download_grabbed", args)
            store.grabber = nil
        }
    }
}

/// The sidebar's grabber projects: each lists the downloads added from it.
struct GrabberSection: View {
    private var store = Store.shared
    @Binding private var filter: Filter?

    init(filter: Binding<Filter?>) {
        _filter = filter
    }

    var body: some View {
        Section {
            ForEach(store.grabberProjects) { project in
                Label(project.name, systemImage: "globe")
                    .badge(project.results.files.count)
                    .tag(Filter.grabber(project.id))
                    .contextMenu {
                        Button("Open Project…") { store.grabber = GrabberRequest(project: project) }
                        Divider()
                        Button("Delete Project") {
                            store.run {
                                try await Core.invoke("delete_grabber_project", ["projectId": project.id])
                                store.grabberProjects.removeAll { $0.id == project.id }
                            }
                            if filter == .grabber(project.id) { filter = .all }
                        }
                    }
            }
        } header: {
            HStack {
                Text("Grabber")
                Spacer()
                Button("New Grabber Project", systemImage: "plus") { store.grabber = GrabberRequest() }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
            }
        }
    }
}
