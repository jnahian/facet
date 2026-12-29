import ServiceManagement
import SwiftUI

/// The settings the Mac app acts on, by their names in crates/prism-core/src/settings.rs.
/// A change goes to the core at once.
/// Its pages are in a sidebar, each with a coloured tile, as in System Settings.
struct SettingsView: View {
    @AppStorage("settingsPage") private var page = SettingsPage.general

    var body: some View {
        NavigationSplitView {
            List(SettingsPage.allCases, selection: Binding { page } set: { if let new = $0 { page = new } }) { page in
                Label {
                    Text(page.title)
                } icon: {
                    Image(systemName: page.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(page.color.gradient, in: .rect(cornerRadius: 5, style: .continuous))
                }
            }
            .toolbar(removing: .sidebarToggle)
            .navigationSplitViewColumnWidth(180)
        } detail: {
            page.content
                .formStyle(.grouped)
                .navigationTitle(page.title)
        }
        .frame(width: 720, height: 500)
    }
}

private enum SettingsPage: String, CaseIterable, Identifiable {
    case general, downloads, network, browser, video, sounds, automation, shortcuts

    var id: Self { self }

    var title: String {
        switch self {
        case .general: "General"
        case .downloads: "Downloads"
        case .network: "Network"
        case .browser: "Browser"
        case .video: "Video"
        case .sounds: "Sounds"
        case .automation: "MCP & CLI"
        case .shortcuts: "Shortcuts"
        }
    }

    var icon: String {
        switch self {
        case .general: "gearshape.fill"
        case .downloads: "arrow.down"
        case .network: "network"
        case .browser: "puzzlepiece.extension.fill"
        case .video: "play.rectangle.fill"
        case .sounds: "speaker.wave.2.fill"
        case .automation: "terminal.fill"
        case .shortcuts: "keyboard.fill"
        }
    }

    var color: Color {
        switch self {
        case .general: .gray
        case .downloads: .blue
        case .network: .indigo
        case .browser: .orange
        case .video: .red
        case .sounds: .pink
        case .automation: .green
        case .shortcuts: .purple
        }
    }

    @ViewBuilder var content: some View {
        switch self {
        case .general: GeneralSettings()
        case .downloads: DownloadSettings()
        case .network: NetworkSettings()
        case .browser: BrowserSettings()
        case .video: VideoSettings()
        case .sounds: SoundSettings()
        case .automation: AutomationSettings()
        case .shortcuts: ShortcutSettings()
        }
    }
}

extension Store {
    func bool(_ section: String, _ key: String) -> Binding<Bool> {
        Binding { self.settings[section][key].bool ?? false } set: { self.set(section, key, $0) }
    }

    /// A number, shown divided by `unit` (a limit kept in bytes and shown in KB).
    func int(_ section: String, _ key: String, unit: Int = 1) -> Binding<Int> {
        Binding { Int(self.settings[section][key].number ?? 0) / unit } set: { self.set(section, key, min($0, .max / unit) * unit) }
    }

    func string(_ section: String, _ key: String) -> Binding<String> {
        Binding { self.settings[section][key].string ?? "" } set: { self.set(section, key, $0) }
    }

    /// A list of words, shown separated by commas.
    func list(_ section: String, _ key: String) -> Binding<String> {
        Binding {
            self.settings[section][key].strings.joined(separator: ", ")
        } set: { text in
            let words = text.split { $0 == "," || $0.isWhitespace }.map(String.init)
            self.set(section, key, words)
        }
    }
}

/// A text field that saves when the user leaves it or presses Return, not on every key.
private struct Field: View {
    let title: String
    @Binding var value: String
    var prompt = ""
    @State private var text = ""
    /// What was last sent, so that text the core refused is not sent again when the field goes away.
    @State private var sent: String?
    @FocusState private var focused: Bool

    var body: some View {
        TextField(title, text: $text, prompt: Text(prompt), axis: .vertical)
            .focused($focused)
            .onAppear { text = value }
            .onChange(of: value) { text = $1 }
            .onSubmit(save)
            .onChange(of: focused) { if !$1 { save() } }
            // Closing Settings takes the field away without taking the focus from it first.
            .onDisappear(perform: save)
    }

    private func save() {
        guard text != value, text != sent else { return }
        sent = text
        value = text
    }
}

/// Whether the core takes `text` as an address with one of these schemes, as its `url::Url` reads it.
private func isAddress(_ text: String, schemes: [String]) -> Bool {
    guard let url = URLComponents(string: text, encodingInvalidCharacters: false) else { return false }
    return schemes.contains(url.scheme?.lowercased() ?? "") && !(url.host ?? "").isEmpty && (url.port ?? 0) <= 65535
}

private func isProgram(_ path: String) -> Bool {
    var folder: ObjCBool = false
    return FileManager.default.fileExists(atPath: path, isDirectory: &folder) && !folder.boolValue
        && FileManager.default.isExecutableFile(atPath: path)
}

/// A picker's row for a saved value that is none of its choices (another Prism's, or an imported
/// file's), so that the picker shows it.
@ViewBuilder private func savedChoice(_ value: String, unless known: [String]) -> some View {
    if !value.isEmpty, !known.contains(value) { Text(value).tag(value) }
}

/// Says so in red when something saved will not be used.
private func warning(_ text: String) -> some View {
    Text(text).font(.callout).foregroundStyle(.red)
}

/// A folder that may be left unset.
private struct FolderRow: View {
    let title: String
    let detail: String
    @Binding var path: String
    /// What it says with no folder chosen.
    let unset: String

    var body: some View {
        LabeledContent {
            Text(path.isEmpty ? unset : (path as NSString).abbreviatingWithTildeInPath)
                .lineLimit(1).truncationMode(.head).foregroundStyle(path.isEmpty ? .secondary : .primary)
            Button("Choose…") { if let chosen = chooseFolder(from: path) { path = chosen } }
            if !path.isEmpty {
                Button("Clear", systemImage: "xmark.circle.fill") { path = "" }.labelStyle(.iconOnly).buttonStyle(.plain)
            }
        } label: {
            Text(title)
            Text(detail)
        }
    }
}

/// A whole number in a text field.
private struct NumberField: View {
    let title: String
    @Binding var value: Int

    var body: some View {
        Field(title: title, value: Binding { String(value) } set: { value = max(0, Int($0) ?? value) })
    }
}

private struct GeneralSettings: View {
    private var store = Store.shared
    @State private var atLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        Form {
            Section {
                Toggle("Open Facet at login", isOn: Binding { atLogin } set: { on in
                    do {
                        try on ? SMAppService.mainApp.register() : SMAppService.mainApp.unregister()
                        store.set("general", "launchAtStartup", on)
                    } catch {
                        store.error = error.localizedDescription
                    }
                    atLogin = SMAppService.mainApp.status == .enabled
                })
                Toggle("Keep running in the menu bar when the window is closed", isOn: store.bool("general", "closeToTray"))
                Toggle("Show notifications", isOn: store.bool("general", "notifications"))
                AutomaticUpdatesToggle()
                Toggle(isOn: store.bool("general", "startMinimized")) {
                    Text("Start without the window")
                    Text("Facet waits in the menu bar. Not with the menu bar icon hidden, or when Facet doesn't keep running there")
                }
                Toggle("Show a download's window when it starts", isOn: store.bool("general", "showProgressWindow"))
                if store.settings["general"]["showProgressWindow"].bool == true {
                    Toggle("Only when the main window is closed or minimized", isOn: store.bool("general", "progressWindowInBackgroundOnly"))
                }
                Toggle("Show a window when a download finishes", isOn: store.bool("general", "showCompletionDialog"))
                if store.settings["general"]["showCompletionDialog"].bool ?? true {
                    Toggle("Only when the main window is closed or minimized", isOn: store.bool("general", "completionWindowInBackgroundOnly"))
                    Toggle("Not for downloads in a queue", isOn: store.bool("general", "noCompletionWindowForQueues"))
                }
            }
            SystemSettings()
            Section("List") {
                Toggle("Confirm before deleting", isOn: store.bool("general", "confirmDelete"))
                Toggle(isOn: store.bool("general", "useTrash")) {
                    Text("Use the trash")
                    Text("Deleted downloads can be restored until you empty the trash")
                }
                Toggle("Remove finished downloads whose file was deleted", isOn: store.bool("general", "removeDeletedFiles"))
                NumberField(title: "Remove finished downloads after days (0 is never)", value: store.int("general", "removeFinishedAfterDays"))
                Toggle(isOn: store.bool("general", "removeFinishedAtOnce")) {
                    Text("Remove finished downloads as soon as they finish")
                    Text("Their files stay where they are")
                }
            }
        }
    }
}

private struct DownloadSettings: View {
    private var store = Store.shared

    var body: some View {
        let folder = store.settings["downloads"]["defaultDir"].string ?? ""
        Form {
            Section {
                LabeledContent("Save to") {
                    Text((folder as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.head)
                    Button("Choose…") {
                        if let chosen = chooseFolder(from: folder) { store.set("downloads", "defaultDir", chosen) }
                    }
                }
                Toggle("Sort into category folders", isOn: store.bool("downloads", "useCategoryFolders"))
                Toggle("Give files the server's date", isOn: store.bool("downloads", "useServerTimestamp"))
            }
            Section {
                let connections = store.int("downloads", "defaultConnections")
                Stepper("Connections per download: \(connections.wrappedValue)", value: connections, in: 1...32)
                NumberField(title: "Downloads at once (0 is no limit)", value: store.int("downloads", "maxSimultaneous"))
                NumberField(title: "Retries", value: store.int("downloads", "maxRetries"))
                Toggle("Continue downloads when Facet starts", isOn: store.bool("downloads", "continueOnStart"))
            }
            Section {
                Toggle("Limit speed", isOn: store.bool("downloads", "speedLimiterEnabled"))
                NumberField(title: "Limit (KB/s)", value: store.int("downloads", "speedLimit", unit: 1024))
                Toggle("Start Facet with the limit off", isOn: store.bool("downloads", "limiterOffOnStart"))
            }
            Section("When a download finishes") {
                Toggle(isOn: store.bool("downloads", "openWhenFinished")) {
                    Text("Open it")
                    Text("Files of the types below. Programs, installers and scripts are never opened")
                }
                if store.settings["downloads"]["openWhenFinished"].bool == true {
                    Field(title: "File types", value: store.list("downloads", "openTypes"), prompt: "pdf")
                }
                Toggle(isOn: store.bool("archives", "autoExtract")) {
                    Text("Extract archives")
                    Text("ZIP, 7z, RAR and tar, into a folder beside the archive")
                }
                if store.settings["archives"]["autoExtract"].bool == true {
                    Toggle("Delete the archive once it is extracted", isOn: store.bool("archives", "deleteAfter"))
                }
            }
        }
    }
}

private struct NetworkSettings: View {
    private var store = Store.shared

    var body: some View {
        Form {
            Section("Connection") {
                Picker("HTTP version", selection: store.string("connection", "httpVersion")) {
                    Text("HTTP/1.1, one connection per part").tag("http1")
                    Text("HTTP/2 when the server offers it").tag("auto")
                    savedChoice(store.settings["connection"]["httpVersion"].string ?? "", unless: ["http1", "auto"])
                }
                NumberField(title: "Connect timeout (seconds)", value: store.int("connection", "connectTimeoutSecs"))
                NumberField(title: "Read timeout (seconds)", value: store.int("connection", "readTimeoutSecs"))
                NumberField(title: "Connections per server (0 is no limit)", value: store.int("connection", "maxConnectionsPerHost"))
                Field(title: "User agent", value: store.string("connection", "userAgent"), prompt: "A current browser's")
            }
            Section("Proxy") {
                let mode = store.string("proxy", "mode")
                Picker("Proxy", selection: mode) {
                    Text("None").tag("none")
                    Text("The system's").tag("system")
                    Text("HTTP").tag("http")
                    Text("SOCKS5").tag("socks5")
                }
                if mode.wrappedValue == "http" || mode.wrappedValue == "socks5" {
                    Field(title: "Address", value: store.string("proxy", "address"), prompt: "host:port")
                    Field(title: "User name", value: store.string("proxy", "username"))
                    SecureField("Password", text: store.string("proxy", "password"))
                    Field(title: "Not for these hosts", value: store.list("proxy", "bypass"))
                    Toggle("Only for the hosts below", isOn: store.bool("proxy", "onlyListed"))
                    if store.settings["proxy"]["onlyListed"].bool == true {
                        Field(title: "Hosts", value: store.list("proxy", "onlyFor"), prompt: "example.com")
                    }
                }
                if mode.wrappedValue == "socks5" {
                    Toggle(isOn: store.bool("proxy", "torrents")) {
                        Text("For torrents too")
                        Text("From the next time Facet starts")
                    }
                }
            }
            Section("Torrents") {
                Field(title: "Extra trackers", value: store.list("connection", "torrentTrackers"), prompt: "Added to every torrent")
                // As Connection::extra_trackers takes them.
                let unused = store.settings["connection"]["torrentTrackers"].strings
                    .filter { !isAddress($0, schemes: ["udp", "http", "https", "ws", "wss"]) }
                if !unused.isEmpty {
                    warning("Not used: \(unused.joined(separator: ", ")). A tracker starts with udp://, http://, https://, ws:// or wss://")
                }
                FolderRow(
                    title: "Save torrents to", detail: "Instead of their category's folder",
                    path: store.string("connection", "torrentFolder"), unset: "By category")
                Toggle(isOn: Binding { !(store.settings["connection"]["torrentNoFolder"].bool ?? false) } set: {
                    store.set("connection", "torrentNoFolder", !$0)
                }) {
                    Text("A folder for each torrent")
                    Text("Off: a torrent's files go straight into the folder it is saved to")
                }
                FolderRow(
                    title: "Watch a folder", detail: "Torrent files put there are added by themselves",
                    path: store.string("connection", "torrentWatch"), unset: "Off")
                LabeledContent {
                    NumberField(title: "Port", value: store.int("connection", "torrentPort")).labelsHidden().frame(width: 80)
                } label: {
                    Text("Port for peers")
                    Text("0 is Facet's own choice. From the next time Facet starts")
                }
            }
            Section("Hugging Face") {
                let server = store.string("huggingFace", "endpoint")
                Field(
                    title: "Server",
                    value: Binding { server.wrappedValue } set: {
                        // The core takes only a whole address, and uses huggingface.co for anything else.
                        let typed = $0.trimmingCharacters(in: .whitespaces)
                        server.wrappedValue = typed.isEmpty || typed.contains("://") ? typed : "https://" + typed
                    },
                    prompt: "https://huggingface.co")
                if !server.wrappedValue.isEmpty, !isAddress(server.wrappedValue, schemes: ["http", "https"]) {
                    warning("Not used: a server's address starts with https:// or http://")
                }
                Text("A copy such as https://hf-mirror.com, for places where Hugging Face is blocked")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
    }
}

private struct BrowserSettings: View {
    private var store = Store.shared

    var body: some View {
        Form {
            Section {
                Toggle("Take over downloads from the browser", isOn: store.bool("capture", "enabled"))
                Toggle("Ask where to save each one", isOn: store.bool("general", "showCaptureDialog"))
                Toggle("Don't ask for files that have a category", isOn: store.bool("general", "skipDialogForCategorized"))
                Toggle(isOn: store.bool("downloads", "autoStart")) {
                    Text("Start downloads from the browser right away")
                    Text("The ones Facet doesn't ask about. Off: they wait in the list")
                }
                let key = store.string("capture", "bypassKey")
                Picker(selection: key) {
                    Text("Option").tag("alt")
                    // A click with Control opens the browser's menu on a Mac, so it is no choice here.
                    if key.wrappedValue == "ctrl" { Text("Control").tag("ctrl") }
                    Text("Shift").tag("shift")
                    Text("None").tag("none")
                } label: {
                    Text("Key that leaves a download to the browser")
                    Text("Hold it while clicking the link")
                }
                if key.wrappedValue != "none" {
                    Toggle(isOn: store.bool("capture", "holdToCapture")) {
                        Text("Take over downloads only while the key is held")
                        Text("The other way around: the browser keeps every download but those")
                    }
                }
            }
            Section {
                let session = store.string("capture", "browserSession")
                Picker(selection: session) {
                    Text("All sites").tag("all")
                    Text("Only the sites below").tag("sites")
                    Text("Off").tag("off")
                    savedChoice(session.wrappedValue, unless: ["all", "sites", "off"])
                } label: {
                    Text("Use the browser's sign-in")
                    Text("The cookies the extension sends along, for files that need you signed in")
                }
                if session.wrappedValue == "sites" {
                    Field(title: "Sites", value: store.list("capture", "sessionSites"), prompt: "example.com")
                }
            }
            Section {
                Toggle("Show the Download button on videos", isOn: store.bool("capture", "videoButton"))
                if store.settings["capture"]["videoButton"].bool ?? true {
                    let style = store.string("capture", "videoButtonStyle")
                    Picker("Button", selection: style) {
                        Text("Download, with its label").tag("full")
                        Text("Small and round").tag("compact")
                        savedChoice(style.wrappedValue, unless: ["full", "compact"])
                    }
                }
            }
            Section {
                NumberField(title: "Leave files smaller than this to the browser (KB)", value: store.int("capture", "minSizeKb"))
                Field(title: "File types", value: store.list("capture", "extensions"))
                Field(title: "MIME types", value: store.list("capture", "mimeTypes"))
                Field(title: "Never from these sites", value: store.list("capture", "excludedSites"))
            }
        }
    }
}

private struct VideoSettings: View {
    private var store = Store.shared

    var body: some View {
        let codec = store.string("video", "preferredCodec")
        let cookies = store.string("video", "cookiesFromBrowser")
        let browsers = ["chrome", "edge", "firefox", "brave", "opera", "vivaldi"]
        Form {
            Section {
                Picker(selection: codec) {
                    Text("Automatic").tag("")
                    Text("AV1").tag("av1")
                    Text("VP9").tag("vp9")
                    Text("H.264").tag("h264")
                    savedChoice(codec.wrappedValue, unless: ["av1", "vp9", "h264"])
                } label: {
                    Text("Preferred codec")
                    Text("When a video comes in several codecs at the same quality")
                }
                Toggle(isOn: store.bool("video", "accelerate")) {
                    Text("Download over several connections")
                    Text("Facet downloads the direct formats itself, then ffmpeg joins them")
                }
                Picker(selection: store.string("video", "audioFormat")) {
                    Text("MP3").tag("mp3")
                    Text("M4A").tag("m4a")
                    Text("Opus").tag("opus")
                    Text("FLAC").tag("flac")
                    savedChoice(store.settings["video"]["audioFormat"].string ?? "", unless: ["mp3", "m4a", "opus", "flac"])
                } label: {
                    Text("Audio format")
                    Text("What Audio only opens on in the Download Video sheet")
                }
                Toggle(isOn: store.bool("video", "remuxToMp4")) {
                    Text("Save TS and MKV files as MP4")
                    Text("Without encoding them again")
                }
                if store.settings["video"]["remuxToMp4"].bool == true {
                    Toggle("Delete the original once the MP4 is checked", isOn: store.bool("video", "removeAfterRemux"))
                }
                Toggle("Put a playlist's videos in a folder named after it", isOn: store.bool("video", "playlistFolder"))
                Toggle(isOn: store.bool("video", "numberPlaylistVideos")) {
                    Text("Number playlist videos")
                    Text("Each file name starts with the video's place in the playlist: 01 - Title")
                }
                Picker(selection: cookies) {
                    Text("None").tag("")
                    ForEach(browsers, id: \.self) { Text($0.capitalized).tag($0) }
                    savedChoice(cookies.wrappedValue, unless: browsers)
                } label: {
                    Text("Cookies from browser")
                    Text("For videos that need you to be signed in")
                }
            }
            Section("Tools") {
                Toggle(isOn: store.bool("video", "autoUpdate")) {
                    Text("Keep yt-dlp up to date")
                    Text("Facet's own copy, checked when Facet starts")
                }
                YtdlpUpdate()
                tool("yt-dlp", "ytdlpPath")
                tool("ffmpeg", "ffmpegPath")
            }
        }
    }

    /// A path to the user's own copy of a tool. The core does not check it: a wrong one for yt-dlp is
    /// passed over, and a wrong one for ffmpeg leaves streams unjoined.
    @ViewBuilder private func tool(_ name: String, _ key: String) -> some View {
        Field(title: name, value: store.string("video", key), prompt: "Facet's own")
        let path = (store.settings["video"][key].string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        // yt-dlp may be given as its folder; ffmpeg is run as it is.
        if !path.isEmpty, !isProgram(path), !(name == "yt-dlp" && isProgram(path + "/yt-dlp")) {
            warning("There is no program at this path. Give the path of the \(name) file itself")
        }
    }
}

/// yt-dlp's version, and the check for a newer one.
private struct YtdlpUpdate: View {
    @State private var version = ""
    @State private var result = ""
    @State private var busy = false

    var body: some View {
        LabeledContent {
            if busy { ProgressView().controlSize(.small) }
            Button("Update Now") {
                busy = true
                Task {
                    do {
                        let outcome = try await Core.invoke("update_ytdlp", returning: JSONValue.self)
                        result = switch outcome["status"].string {
                        case "updated": "Updated"
                        case "notManaged": "This copy is not Facet's own, so Facet leaves it alone"
                        default: "Up to date"
                        }
                    } catch {
                        result = error.localizedDescription
                    }
                    await read()
                    busy = false
                }
            }
            .disabled(busy)
        } label: {
            Text(version)
            Text(result)
        }
        // Again when the path below changes: the row is about the copy in use.
        .task(id: Store.shared.settings["video"]["ytdlpPath"].string) { await read() }
    }

    private func read() async {
        let tool = try? await Core.invoke("tool_status", returning: JSONValue.self)["ytDlp"]
        version = tool?["version"].string.map { "Version \($0)" }
            ?? (tool?["source"].string == "missing" ? "Not installed yet" : "Version unknown")
    }
}

/// AI agents and scripts reach Facet through the helper program in the app, once this is on.
private struct AutomationSettings: View {
    private var store = Store.shared
    private let host = Bundle.main.url(forAuxiliaryExecutable: "prism-native-host")?.path ?? "prism-native-host"
    /// Set when this app keeps its data apart (a Debug build): the helper needs it too, to find this app.
    private let dataDir = getenv("PRISM_DATA_DIR").map { String(cString: $0) }

    var body: some View {
        let env = dataDir.map { "PRISM_DATA_DIR=\(quoted($0)) " } ?? ""
        Form {
            Section {
                Toggle(isOn: store.bool("automation", "enabled")) {
                    Text("Let AI agents and scripts use Facet")
                    Text("They can add downloads, follow them, pause, resume or take them off the list, start and stop queues, and set the speed limit. Finished files are never deleted.")
                }
                if host.hasPrefix("/Volumes/") || host.contains("/AppTranslocation/") {
                    warning("Move Facet to the Applications folder and open it from there first: the paths below stop working once this copy is gone")
                }
            }
            Section("AI agents (MCP)") {
                code("Claude Code", "claude mcp add facet \(dataDir == nil ? "" : "-e \(env)")-- \(quoted(host)) mcp")
                code("Other agents", json)
            }
            Section("Command line") {
                code("Program", host)
                code("Examples", ["add https://example.com/file.zip --wait", "list --status active", "limit 2M", "help commands"]
                    .map { "\(env)\(quoted(host)) \($0)" }.joined(separator: "\n"))
            }
        }
    }

    /// In single quotes, where the shell changes nothing.
    private func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    private var json: String {
        var server: [String: Any] = ["command": host, "args": ["mcp"]]
        if let dataDir { server["env"] = ["PRISM_DATA_DIR": dataDir] }
        let data = try? JSONSerialization.data(
            withJSONObject: ["mcpServers": ["facet": server]], options: [.sortedKeys, .withoutEscapingSlashes])
        return String(decoding: data ?? Data(), as: UTF8.self)
    }

    private func code(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
            Text(text).font(.callout.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
        }
    }
}

private struct SoundSettings: View {
    private var store = Store.shared
    @State private var volume = 1.0
    private static let sounds = ["classic", "cascade", "droplet", "glide", "harp", "kalimba", "music-box", "pop", "prism", "snap", "sparkle"]

    var body: some View {
        Form {
            Toggle("Play sounds", isOn: store.bool("sounds", "enabled"))
            Section {
                Toggle("When a download completes", isOn: store.bool("sounds", "onComplete"))
                Picker("Sound", selection: Binding {
                    store.settings["sounds"]["completeSound"].string ?? "classic"
                } set: { name in
                    store.set("sounds", "completeSound", name)
                    store.play("complete", completeSound: name)
                }) {
                    ForEach(Self.sounds, id: \.self) { Text($0.capitalized).tag($0) }
                    if store.settings["sounds"]["completeSound"].string == "custom" {
                        Text("My own file").tag("custom")
                    }
                }
                Toggle("When a download is added", isOn: store.bool("sounds", "onAdded"))
                Toggle("When a download fails", isOn: store.bool("sounds", "onFailed"))
                Toggle("When a queue finishes", isOn: store.bool("sounds", "onQueueDone"))
            }
            Slider(value: $volume, in: 0...1) {
                Text("Volume")
            } onEditingChanged: { editing in
                if !editing { store.set("sounds", "volume", volume) }
            }
        }
        .onAppear { volume = store.settings["sounds"]["volume"].number ?? 1 }
    }
}
