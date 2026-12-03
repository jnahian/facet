import SwiftUI

/// A Tools job: one conversion, one file made smaller, or one ZIP (`prism_core::media::MediaJob`).
struct MediaJob: Decodable, Identifiable, Sendable {
    struct Op: Decodable, Sendable {
        /// convert, shrink or zip.
        let type: String
        let target: String?
        let targetBytes: Int64?
    }
    let id: String
    let op: Op
    /// The original's name (a ZIP: the archive's).
    let name: String
    let output: String?
    /// queued, preparing, running, done, failed or cancelled.
    let state: String
    let progress: Double?
    /// A second, smaller try: the first came out over the limit.
    let retrying: Bool
    let problem: String?
    let detail: String?
    let before: Int64
    let after: Int64?

    var isActive: Bool { ["queued", "preparing", "running"].contains(state) }
}

/// One file as the tools see it (`prism_video::media::MediaInfo`), kept whole: the estimate for
/// "Make smaller" takes it back as it came.
struct MediaFile: Identifiable {
    let raw: JSONValue

    var id: String { path }
    var path: String { raw["path"].string ?? "" }
    var name: String { raw["name"].string ?? "" }
    var size: Int64 { Int64(raw["size"].number ?? 0) }
    /// image, audio, video or other.
    var kind: String { raw["kind"].string ?? "other" }
    var ext: String { raw["ext"].string ?? "" }
    var duration: Double? { raw["duration"].number }
    var targets: [String] { raw["targets"].strings }
    var problem: String? { raw["problem"].string }
}

/// What "Make smaller" will do with one file (`prism_video::media::shrink::ShrinkPlan`).
struct ShrinkPlan: Decodable, Sendable {
    /// ok, alreadySmall, tooLong or unknown.
    let verdict: String
    /// low, ok or good.
    let grade: String?
    let ext: String
    let estSize: Int64?
    let width: Double?
    let height: Double?
    let fps: Double?
    let audioKbps: Int?
}

private let targetNames = [
    "mp3": "MP3", "m4a": "M4A", "wav": "WAV", "flac": "FLAC", "ogg": "OGG", "jpg": "JPG", "png": "PNG",
    "webp": "WebP", "mp4": "MP4", "webm": "WebM", "gif": "GIF",
]

/// Upload limits in MB, as of 2026.
private let presets = [(id: "discord", name: "Discord", mb: 20), (id: "email", name: "E-mail", mb: 25), (id: "whatsapp", name: "WhatsApp", mb: 16)]

/// What the Tools window works on. It is one window, so a request from a menu changes this.
@MainActor @Observable
final class Tools {
    static let shared = Tools()

    /// "convert" or "shrink".
    var tab = "convert"
    var files: [MediaFile] = []
    /// Paths being read.
    var reading: [String] = []
    /// This session's jobs, oldest first.
    var jobs: [MediaJob] = []

    /// Sets the window up for a tab, with files and a size for "Make smaller", if given.
    func open(_ tab: String, _ paths: [String] = [], preset: String? = nil) {
        self.tab = tab
        if let preset { UserDefaults.standard.set(preset, forKey: "tools.preset") }
        if !paths.isEmpty {
            files = []
            reading = []
            add(paths)
        }
    }

    func add(_ paths: [String]) {
        var seen = Set(files.map(\.path) + reading)
        let fresh = paths.filter { seen.insert($0).inserted }
        guard !fresh.isEmpty else { return }
        reading += fresh
        Store.shared.run { [self] in
            let infos = try await Core.invoke("media_inspect", ["paths": fresh], returning: [JSONValue].self)
            // Not the files replaced by a later request meanwhile.
            files += infos.map(MediaFile.init).filter { reading.contains($0.path) }
            reading.removeAll { fresh.contains($0) }
        }
    }

    func update(_ job: MediaJob) {
        if let i = jobs.firstIndex(where: { $0.id == job.id }) { jobs[i] = job } else { jobs.append(job) }
    }
}

/// File menu: the Tools window on one of its tabs.
struct ToolsCommands: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Divider()
        Button("Convert Files…") { show("convert") }
        Button("Make Files Smaller…") { show("shrink") }
    }

    private func show(_ tab: String) {
        Tools.shared.open(tab)
        openWindow(id: "tools")
    }
}

/// "Convert To" and "Make Smaller" in the menu of a finished picture, song or video.
struct ToolsMenu: View {
    let item: DownloadItem
    /// Shows the Tools window.
    let show: () -> Void

    /// The formats offered right in the menu, most useful first, the file's own left out.
    private var quick: [String] {
        let ext = (item.fileName as NSString).pathExtension.lowercased()
        let own = ["m4b": "m4a", "oga": "ogg", "jpeg": "jpg", "jfif": "jpg", "m4v": "mp4"][ext] ?? ext
        let list: [String] = if ["jpg", "jpeg", "jfif", "png", "webp", "heic", "heif", "avif", "bmp", "tif", "tiff", "gif"].contains(ext) {
            ["jpg", "png", "webp"]
        } else if ["mp3", "m4a", "aac", "flac", "wav", "ogg", "oga", "opus", "wma", "aif", "aiff", "alac", "ape", "wv", "m4b", "amr", "ac3"].contains(ext) {
            ["mp3", "m4a", "wav", "flac"]
        } else if ["mp4", "m4v", "mkv", "webm", "mov", "avi", "wmv", "flv", "mpg", "mpeg", "ts", "mts", "m2ts", "3gp", "ogv", "vob", "f4v"].contains(ext) {
            ["mp4", "mp3", "webm", "gif"]
        } else {
            []
        }
        return list.filter { $0 != own }
    }

    var body: some View {
        let path = item.fileURL.path
        if !quick.isEmpty {
            Menu("Convert To") {
                // These start right away; the Tools window shows how far they are.
                ForEach(quick, id: \.self) { target in
                    Button(targetNames[target] ?? target) {
                        Store.shared.invoke("media_start", ["request": ["op": "convert", "paths": [path], "target": target]])
                        Tools.shared.open("convert")
                        show()
                    }
                }
                Divider()
                Button("More…") { open("convert", path) }
            }
            Menu("Make Smaller") {
                ForEach(presets, id: \.id) { preset in
                    Button("\(preset.name) · \(preset.mb) MB") { open("shrink", path, preset: preset.id) }
                }
                Divider()
                Button("Custom Size…") { open("shrink", path, preset: "custom") }
            }
        }
    }

    private func open(_ tab: String, _ path: String, preset: String? = nil) {
        Tools.shared.open(tab, [path], preset: preset)
        show()
    }
}

/// Tools: pictures, music and videos into other formats, or under a size limit (Discord, e-mail,
/// WhatsApp), and any files into a ZIP. Results go next to the originals; the jobs go on when
/// the window is closed.
struct ToolsView: View {
    private var tools = Tools.shared
    private var store = Store.shared
    @AppStorage("tools.quality") private var quality = "standard"
    @AppStorage("tools.preset") private var preset = "discord"
    @AppStorage("tools.customMB") private var customMB = 10
    @State private var choice = ""
    /// The estimate for each file at the chosen size, by path.
    @State private var plans: [String: ShrinkPlan] = [:]

    init() {}

    private var usable: [MediaFile] { tools.files.filter { $0.problem == nil } }

    /// What all the files can become; several files, or one that can become nothing, also a ZIP.
    private var choices: [String] {
        let files = tools.files
        var list = usable.first?.targets.filter { target in usable.allSatisfy { $0.targets.contains(target) } } ?? []
        // GIF is for short clips: up to a minute.
        if usable.contains(where: { $0.duration ?? 0 > 60 }) { list.removeAll { $0 == "gif" } }
        if files.count > 1 || (files.count == 1 && list.isEmpty && tools.reading.isEmpty) { list.append("zip") }
        return list
    }
    private var picked: String? { choices.contains(choice) ? choice : choices.first }

    private var targetBytes: Int64 {
        Int64(preset == "custom" ? max(1, customMB) : presets.first { $0.id == preset }?.mb ?? 20) * 1_000_000
    }
    private var shrinkable: [MediaFile] {
        usable.filter { $0.kind != "other" && plans[$0.path]?.verdict == "ok" }
    }

    /// "Getting the converter ready (FFmpeg, once)… 42 %", before the first file is read.
    private var fetching: String? {
        guard let tool = store.fetchingTool, tool.tool == "ffmpeg",
            !tools.reading.isEmpty || tools.jobs.contains(where: { $0.state == "preparing" })
        else { return nil }
        let progress = tool.total.map { "\(tool.downloaded * 100 / max($0, 1)) %" } ?? bytes(tool.downloaded)
        return "Getting the converter ready (FFmpeg, once)… \(progress)"
    }

    var body: some View {
        @Bindable var tools = tools
        VStack(spacing: 0) {
            Picker("Tool", selection: $tools.tab) {
                Text("Convert").tag("convert")
                Text("Make smaller").tag("shrink")
            }
            .pickerStyle(.segmented).labelsHidden().fixedSize().padding(12)
            List {
                Section("Files") {
                    ForEach(tools.files) { fileRow($0) }
                    ForEach(tools.reading, id: \.self) { path in
                        HStack(spacing: 10) {
                            ProgressView().controlSize(.small).frame(width: 24)
                            Text((path as NSString).lastPathComponent).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text("Reading…").foregroundStyle(.secondary)
                        }
                    }
                    if tools.files.isEmpty, tools.reading.isEmpty {
                        Text("Drop pictures, music or videos here, or add files.").foregroundStyle(.secondary)
                    }
                }
                if !tools.jobs.isEmpty {
                    Section {
                        ForEach(tools.jobs.reversed()) { JobRow(job: $0, fetching: fetching != nil) }
                    } header: {
                        HStack {
                            Text("Recent")
                            Spacer()
                            if tools.jobs.contains(where: { !$0.isActive }) {
                                Button("Clear Finished") {
                                    store.run { tools.jobs = try await Core.invoke("media_clear", returning: [MediaJob].self) }
                                }
                                .buttonStyle(.link)
                            }
                        }
                    }
                }
            }
            .dropDestination(for: URL.self) { urls, _ in
                tools.add(urls.map(\.path))
                return true
            }
            if let fetching {
                Text(fetching).foregroundStyle(.secondary).monospacedDigit().padding(.top, 10)
            }
            Form {
                if tools.tab == "convert" {
                    if let picked {
                        Picker("Convert to", selection: Binding(get: { picked }, set: { choice = $0 })) {
                            ForEach(choices, id: \.self) { Text(label($0)).tag($0) }
                        }
                        if ["mp3", "m4a", "ogg", "jpg", "webp", "mp4", "webm", "gif"].contains(picked) {
                            Picker("Quality", selection: $quality) {
                                Text("Standard").tag("standard")
                                Text("High quality").tag("high")
                            }
                            .pickerStyle(.segmented).fixedSize()
                        }
                    } else {
                        Text(tools.files.isEmpty ? "Add files to see what they can become."
                            : "These files can't be converted together. Add files of one kind.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Picker("Make it fit", selection: $preset) {
                        ForEach(presets, id: \.id) { Text("\($0.name) · \($0.mb) MB").tag($0.id) }
                        Text("Custom size").tag("custom")
                    }
                    if preset == "custom" {
                        TextField("Size in MB", value: $customMB, format: .number).frame(width: 180)
                    }
                    Text("The originals stay as they are. Upload limits as of 2026; services can change them.")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 20).padding(.top, 12)
            HStack {
                Button("Add Files…") {
                    let panel = NSOpenPanel()
                    panel.allowsMultipleSelection = true
                    if panel.runModal() == .OK { tools.add(panel.urls.map(\.path)) }
                }
                Spacer()
                Button(startLabel) { start() }
                    .keyboardShortcut(.defaultAction).prominentGlassButton()
                    .disabled(!tools.reading.isEmpty || (tools.tab == "convert" ? picked == nil : shrinkable.isEmpty))
            }
            .padding(20)
        }
        .frame(minWidth: 520, minHeight: 440)
        .task(id: tools.files.map(\.path) + ["\(targetBytes)"]) {
            let files = tools.files
            let list = try? await Core.invoke(
                "media_plan", ["files": files.map(\.raw.any), "targetBytes": targetBytes], returning: [ShrinkPlan].self)
            if !Task.isCancelled {
                plans = Dictionary(zip(files.map(\.path), list ?? []), uniquingKeysWith: { first, _ in first })
            }
        }
    }

    private var startLabel: String {
        if tools.tab == "shrink" { return "Make Smaller" }
        guard let picked else { return "Convert" }
        return picked == "zip" ? "Pack into ZIP" : "Convert to \(targetNames[picked] ?? picked)"
    }

    /// "MP3: plays everywhere": a format and what it is good for.
    private func label(_ target: String) -> String {
        let video = usable.allSatisfy { $0.kind == "video" }
        let hint = switch target {
        case "zip": "all files in one"
        case "mp3": video ? "sound only" : "plays everywhere"
        case "m4a": "good for Apple devices"
        case "wav": "uncompressed"
        case "flac": "lossless, smaller than WAV"
        case "ogg": "open format"
        case "jpg": "opens everywhere"
        case "png": "lossless, keeps transparency"
        case "webp": "small, for the web"
        case "mp4": "plays everywhere"
        case "webm": "for the web"
        default: "short clips, no sound"
        }
        return "\(target == "zip" ? "ZIP" : targetNames[target] ?? target): \(hint)"
    }

    private func start() {
        var request: [String: Any]
        if tools.tab == "shrink" {
            // The label goes into the result's name: "clip (Discord).mp4".
            request = ["op": "shrink", "paths": shrinkable.map(\.path), "targetBytes": targetBytes,
                "label": presets.first { $0.id == preset }?.name ?? "smaller"]
        } else if picked == "zip" {
            request = ["op": "zip", "paths": tools.files.map(\.path)]
        } else {
            request = ["op": "convert", "paths": usable.map(\.path), "target": picked ?? "", "quality": quality]
        }
        store.invoke("media_start", ["request": request])
    }

    private func fileRow(_ file: MediaFile) -> some View {
        let plan = tools.tab == "shrink" ? plans[file.path] : nil
        let fits = plan?.verdict == "ok"
        let warning = plan.map { file.kind == "other" || file.problem != nil ? "" : planWarning(file, $0) } ?? ""
        return HStack(spacing: 10) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: file.path)).resizable().frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(file.name).lineLimit(1).truncationMode(.middle)
                Group {
                    if let problem = file.problem {
                        Text(problemText(problem)).foregroundStyle(.red)
                    } else if tools.tab == "shrink", file.kind == "other" {
                        Text("Only pictures, music and videos can be made smaller.")
                    } else if plan?.verdict == "alreadySmall" {
                        Text(problemText("alreadySmall", size: targetBytes)).foregroundStyle(.green)
                    } else {
                        Text(describe(file, fits ? plan : nil)).lineLimit(1)
                    }
                    if !warning.isEmpty {
                        Text(warning).foregroundStyle(fits ? .orange : .red)
                    }
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if fits, let size = plan?.estSize {
                Text("\(bytes(file.size)) → ≈ \(bytes(size))").monospacedDigit()
            } else {
                Text(bytes(file.size)).monospacedDigit()
            }
            if fits, let grade = plan?.grade {
                Text(["good": "Good", "ok": "OK", "low": "Low"][grade] ?? grade)
                    .font(.caption).foregroundStyle(grade == "low" ? .orange : grade == "good" ? .green : .accentColor)
                    .help("How it will look or sound")
            }
            Button("Remove", systemImage: "xmark") { tools.files.removeAll { $0.path == file.path } }
                .labelStyle(.iconOnly).buttonStyle(.borderless)
        }
        .help(file.path)
    }

    /// "1080p" for a video (the short side), "4032 × 3024" for a picture.
    private func resolution(_ kind: String, _ width: Double?, _ height: Double?) -> String? {
        guard let width, let height, width > 0, height > 0 else { return nil }
        return kind == "video" ? "\(Int(min(width, height)))p" : "\(Int(width)) × \(Int(height))"
    }

    /// "Video · 1080p · 9:56"; with a plan, what changes: "1080p → 720p · 30 fps · sound 128 kbps".
    private func describe(_ file: MediaFile, _ plan: ShrinkPlan?) -> String {
        if file.raw["folder"].bool == true { return "Folder" }
        let from = resolution(file.kind, file.raw["width"].number, file.raw["height"].number)
        guard let plan else {
            let kind = ["image": "Picture", "audio": "Sound", "video": "Video"][file.kind] ?? "File"
            return [kind, from, file.duration.map(clock)].compactMap { $0 }.joined(separator: " · ")
        }
        var parts: [String] = []
        if let from, file.kind != "audio" {
            let to = resolution(file.kind, plan.width, plan.height)
            parts.append(to == nil || to == from ? from : "\(from) → \(to ?? "")")
        }
        if file.kind == "video", let fps = plan.fps, let had = file.raw["fps"].number, fps + 0.5 < had {
            parts.append("\(Int(fps.rounded())) fps")
        }
        if let kbps = plan.audioKbps, kbps > 0 { parts.append("sound \(kbps) kbps") }
        if file.kind == "image", plan.ext != file.ext { parts.append(plan.ext.uppercased()) }
        return parts.joined(separator: " · ")
    }

    /// A warning when the result won't be good, else "".
    private func planWarning(_ file: MediaFile, _ plan: ShrinkPlan) -> String {
        let size = "\(targetBytes / 1_000_000) MB"
        let duration = file.duration.map(clock) ?? ""
        switch (plan.verdict, file.kind) {
        case ("tooLong", "image"): return "This picture can't get that small without turning into a thumbnail."
        case ("tooLong", "audio"): return "\(duration) of sound can't fit into \(size). Pick a bigger size."
        case ("tooLong", _): return "\(duration) of video won't fit into \(size) and still be watchable. Pick a bigger size."
        case ("unknown", _): return problemText("unreadable")
        default: break
        }
        guard plan.grade == "low" else { return "" }
        switch file.kind {
        case "video": return "\(duration) of video is a lot for \(size): expect a blurry picture."
        case "audio": return "\(duration) is a lot for \(size): the sound will be thin."
        default: return "The picture gets quite small."
        }
    }
}

/// One job in "Recent": how far it is, then what came of it.
private struct JobRow: View {
    let job: MediaJob
    /// FFmpeg is being downloaded.
    let fetching: Bool

    private var status: String {
        let percent = job.progress.map { $0.formatted(.percent.precision(.fractionLength(0))) } ?? ""
        switch job.state {
        case "queued": return "Waiting…"
        case "preparing": return fetching ? "Getting the converter ready…" : "Reading the file…"
        case "running":
            if job.retrying { return "Trying a little smaller… \(percent)" }
            return (["zip": "Packing…", "shrink": "Making it smaller…"][job.op.type] ?? "Converting…") + " \(percent)"
        case "done": return job.after.map { "\(bytes(job.before)) → \(bytes($0))" } ?? bytes(job.before)
        case "failed": return problemText(job.problem ?? "failed", size: job.op.targetBytes, gif: job.op.target == "gif")
        default: return "Stopped"
        }
    }

    var body: some View {
        // The result's name once it is known.
        let output = ["running", "done"].contains(job.state) ? job.output : nil
        HStack(spacing: 10) {
            switch job.state {
            case "done": Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
            case "failed": Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.red)
            case "cancelled": Image(systemName: "xmark.circle").foregroundStyle(.secondary)
            default: Image(systemName: job.op.type == "zip" ? "doc.zipper" : "arrow.triangle.2.circlepath")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(output.map { ($0 as NSString).lastPathComponent } ?? job.name).lineLimit(1).truncationMode(.middle)
                if job.isActive {
                    ProgressView(value: job.state == "running" ? job.progress.map { min(max($0, 0), 1) } : nil)
                }
                Text(status).font(.caption).monospacedDigit()
                    .foregroundStyle(job.state == "failed" ? Color.red : Color.secondary)
                    .help(job.detail ?? "")
            }
            Spacer()
            if job.isActive {
                Button("Cancel") { Store.shared.invoke("media_cancel", ["id": job.id]) }
            } else if job.state == "done", let path = job.output {
                Button("Open") { NSWorkspace.shared.open(URL(fileURLWithPath: path)) }
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
            }
        }
        .controlSize(.small)
    }
}

/// What the converter couldn't do, in plain words.
private func problemText(_ problem: String, size: Int64? = nil, gif: Bool = false) -> String {
    switch problem {
    case "unreadable": "The converter can't read this file."
    case "heic": "This HEIC photo can't be read by the converter."
    case "noAudio": "This video has no sound."
    case "tooLong":
        gif ? "GIF is for short clips: this video is longer than a minute."
            : "Too long for this size: it would be unwatchable. Pick a bigger size."
    case "alreadySmall": size.map { "Already under \($0 / 1_000_000) MB: nothing to do." } ?? "Already small enough: nothing to do."
    case "overTarget": "Couldn't get it under the size. Try a bigger size."
    case "noSpace": "The disk is full."
    case "access": "Facet can't save next to the original (no permission)."
    case "missing": "The file isn't there any more."
    case "encoder": "This converter can't make this format."
    case "converter": "The converter (FFmpeg) couldn't be downloaded. Check the connection and try again."
    default: "The conversion didn't work."
    }
}

/// "9:56", "1:02:03".
private func clock(_ seconds: Double) -> String {
    Duration.seconds(seconds.rounded()).formatted(.time(pattern: seconds >= 3600 ? .hourMinuteSecond : .minuteSecond))
}
