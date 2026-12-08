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
        Binding { Int(self.settings[section][key].number ?? 0) / unit } set: { self.set(section, key, $0 * unit) }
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
    @FocusState private var focused: Bool

    var body: some View {
        TextField(title, text: $text, prompt: Text(prompt), axis: .vertical)
            .focused($focused)
            .onAppear { text = value }
            .onChange(of: value) { text = $1 }
            .onSubmit { value = text }
            .onChange(of: focused) { if !$1, text != value { value = text } }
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
                Toggle("Show a window when a download finishes", isOn: store.bool("general", "showCompletionDialog"))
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
                }
            }
            Section("Torrents") {
                Field(title: "Extra trackers", value: store.list("connection", "torrentTrackers"), prompt: "Added to every torrent")
            }
            Section("Hugging Face") {
                let server = store.string("huggingFace", "endpoint")
                Field(
                    title: "Server", value: Binding { server.wrappedValue } set: { server.wrappedValue = $0.trimmingCharacters(in: .whitespaces) },
                    prompt: "huggingface.co")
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
                    Text("Start downloads from the browser at once")
                    Text("The ones Facet doesn't ask about. Off: they wait in the list")
                }
                Picker(selection: store.string("capture", "bypassKey")) {
                    Text("Option").tag("alt")
                    Text("Control").tag("ctrl")
                    Text("Shift").tag("shift")
                    Text("None").tag("none")
                } label: {
                    Text("Key that leaves a download to the browser")
                    Text("Hold it while clicking the link")
                }
            }
            Section {
                Toggle("Show the Download button on videos", isOn: store.bool("capture", "videoButton"))
                if store.settings["capture"]["videoButton"].bool ?? true {
                    Picker("Button", selection: store.string("capture", "videoButtonStyle")) {
                        Text("Download, with its label").tag("full")
                        Text("Small and round").tag("compact")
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
        Form {
            Section {
                Picker(selection: store.string("video", "preferredCodec")) {
                    Text("Automatic").tag("")
                    Text("AV1").tag("av1")
                    Text("VP9").tag("vp9")
                    Text("H.264").tag("h264")
                } label: {
                    Text("Preferred codec")
                    Text("When a video comes in several codecs at the same quality")
                }
                Toggle(isOn: store.bool("video", "accelerate")) {
                    Text("Download over several connections")
                    Text("Facet downloads the direct formats itself, then ffmpeg joins them")
                }
                Toggle(isOn: store.bool("video", "numberPlaylistVideos")) {
                    Text("Number playlist videos")
                    Text("Each file name starts with the video's place in the playlist: 01 - Title")
                }
                Picker(selection: store.string("video", "cookiesFromBrowser")) {
                    Text("None").tag("")
                    ForEach(["chrome", "edge", "firefox", "brave", "opera", "vivaldi"], id: \.self) { Text($0.capitalized).tag($0) }
                } label: {
                    Text("Cookies from browser")
                    Text("For videos that need you to be signed in")
                }
            }
            Section("Tools") {
                Field(title: "yt-dlp", value: store.string("video", "ytdlpPath"), prompt: "Facet's own")
                Field(title: "ffmpeg", value: store.string("video", "ffmpegPath"), prompt: "Facet's own")
            }
        }
    }
}

/// AI agents and scripts reach Facet through the helper program in the app, once this is on.
private struct AutomationSettings: View {
    private var store = Store.shared
    private let host = Bundle.main.url(forAuxiliaryExecutable: "prism-native-host")?.path ?? "prism-native-host"

    var body: some View {
        Form {
            Section {
                Toggle(isOn: store.bool("automation", "enabled")) {
                    Text("Let AI agents and scripts use Facet")
                    Text("They can add downloads, follow them, and pause, resume or take them off the list. Files are never deleted.")
                }
            }
            Section("AI agents (MCP)") {
                code("Claude Code", "claude mcp add facet -- \"\(host)\" mcp")
                code("Other agents", "{ \"mcpServers\": { \"facet\": { \"command\": \"\(host)\", \"args\": [\"mcp\"] } } }")
            }
            Section("Command line") {
                code("Program", host)
                code("Examples", ["add https://example.com/file.zip --wait", "list --status active", "limit 2M", "help commands"]
                    .map { "prism-native-host \($0)" }.joined(separator: "\n"))
            }
        }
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
