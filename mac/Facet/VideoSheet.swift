import SwiftUI

/// One row of the quality list (`prism_video::Choice`); it goes back to the core as it came.
struct VideoChoice: Identifiable {
    let json: JSONValue

    var id: String { json["id"].string ?? "" }
    var isAudio: Bool { json["kind"].string == "audio" }
    var label: String { json["label"].string ?? id }
    var subLabel: String { json["subLabel"].string ?? "" }
    var height: Double { json["height"].number ?? 0 }
    var size: Double? { json["estSize"].number }
    /// `1080p60` from `1080p60 · H.264`.
    var quality: String { label.components(separatedBy: " · ")[0] }

    private static func preset(_ id: String, _ label: String, _ subLabel: String, _ extra: [String: JSONValue] = [:]) -> VideoChoice {
        let fields: [String: JSONValue] = [
            "id": .string(id), "kind": .string(extra["audioFormat"] == nil ? "video" : "audio"),
            "label": .string(label), "subLabel": .string(subLabel),
            "hdr": .bool(false), "container": .string("mp4"), "accelerable": .bool(false),
        ]
        return VideoChoice(json: .object(fields.merging(extra) { $1 }))
    }

    /// Qualities applied to every video of a playlist (the core resolves them per video).
    static let playlist = [
        preset("best", "Best available", "Highest resolution per video"),
        preset("v1080", "1080p", "or the closest below", ["height": .number(1080)]),
        preset("v720", "720p", "smaller files", ["height": .number(720)]),
        preset("v480", "480p", "smaller files", ["height": .number(480)]),
        preset("v360", "360p", "smaller files", ["height": .number(360)]),
        preset("a-mp3", "MP3", "320 kbps", ["audioFormat": .string("mp3"), "audioBitrateKbps": .number(320)]),
        preset("a-m4a", "M4A", "", ["audioFormat": .string("m4a")]),
        preset("a-opus", "Opus", "", ["audioFormat": .string("opus")]),
        preset("a-flac", "FLAC", "", ["audioFormat": .string("flac")]),
    ]
}

/// The "Download video" dialog: quality, name, folder and extras for a video page or playlist.
struct VideoSheet: View {
    let capture: VideoCapture
    private var store = Store.shared
    /// `prism_video::Probe`: a video or a playlist, by its `kind`.
    @State private var probe = JSONValue.null
    @State private var error: String?
    @State private var failure: String?
    @State private var busy = false

    @State private var choice = ""
    @State private var audio = false
    /// mp3, m4a, opus or flac, for "Audio only".
    @State private var audioFormat = "mp3"
    /// A playlist's videos go into a folder named after it.
    @State private var playlistFolder = false
    /// Addresses of the playlist's videos to download.
    @State private var selected = Set<String>()
    @State private var oneByOne = false
    @State private var part = false
    @State private var from = ""
    @State private var to = ""
    @State private var name = ""
    /// Empty: the Videos or Music category's folder.
    @State private var folder = ""
    @State private var exists = false
    @State private var overwrite = false

    @State private var more = false
    @State private var subs = false
    @State private var saveSubs = false
    @State private var subFormat = "srt"
    @State private var langs = "en.*"
    @State private var thumb = true
    @State private var meta = true
    @State private var embedChapters = true
    @State private var sponsor = "off"

    init(capture: VideoCapture) {
        self.capture = capture
    }

    private var isVideo: Bool { probe["kind"].string == "video" }
    private var isPlaylist: Bool { probe["kind"].string == "playlist" }
    private var entries: [JSONValue] { probe["entries"].array }
    private var title: String { probe["title"].string ?? capture.title ?? "Video" }
    private var host: String { URL(string: capture.pageUrl)?.host() ?? "" }

    /// The container set in Settings (MP4, MKV or WebM).
    private var container: String {
        ["mp4", "mkv", "webm"].first { $0 == store.settings["video"]["container"].string } ?? "mp4"
    }
    private var containerName: String { container == "webm" ? "WebM" : container.uppercased() }

    /// The simple model: video at a chosen quality, or the audio only in a chosen format.
    private var videoChoices: [VideoChoice] {
        let all = isVideo ? probe["choices"].array.map(VideoChoice.init) : VideoChoice.playlist
        var seen = Set<String>()
        return all.filter {
            !$0.isAudio && seen.insert("\($0.height)-\(($0.json["fps"].number ?? 0).rounded())-\($0.json["hdr"].bool ?? false)").inserted
        }
    }
    private var audioChoices: [VideoChoice] {
        (isVideo ? probe["choices"].array.map(VideoChoice.init) : VideoChoice.playlist).filter(\.isAudio)
    }
    private var audioChoice: VideoChoice? {
        audioChoices.first { $0.json["audioFormat"].string == audioFormat } ?? audioChoices.first
    }
    private var picked: VideoChoice? {
        audio ? audioChoice : videoChoices.first { $0.id == choice } ?? videoChoices.first
    }

    private var stem: String {
        fileStem(template: store.settings["video"]["fileTemplate"].string ?? "", title: title, pageURL: capture.pageUrl)
    }
    private var ext: String { audio ? picked?.json["audioFormat"].string ?? "mp3" : container }
    private var typedName: String { name.trimmingCharacters(in: .whitespaces) }
    private var target: String { isVideo ? "\(typedName.isEmpty ? stem : typedName).\(ext)" : "" }

    /// The video's length in whole seconds, when a part of it can be cut (not a live one).
    private var total: Int {
        let live = probe["isLive"].bool == true
            || ["is_live", "is_upcoming", "post_live"].contains(probe["liveStatus"].string ?? "")
        guard isVideo, !live, let duration = probe["duration"].number else { return 0 }
        return max(1, Int(duration.rounded()))
    }
    private var chapters: [JSONValue] {
        probe["chapters"].array.filter { ($0["end"].number ?? 0) > ($0["start"].number ?? 0) }
    }
    /// The part typed in, cut to the video; nil while a time does not read.
    private var range: (start: Int, end: Int)? {
        guard let start = parseTime(from), let end = parseTime(to) else { return nil }
        let s = min(max(0, start), total - 1)
        return (s, max(min(total, end), s + 1))
    }
    /// The part to download; everything selected is the whole video, a normal download.
    private var section: (start: Int, end: Int)? {
        guard part, total > 1, let range, range.start > 0 || range.end < total else { return nil }
        return range
    }
    /// Languages of the video's subtitles, the written ones before the automatic captions.
    private var subtitleLangs: [String] {
        var seen = Set<String>()
        return probe["subtitles"].array.compactMap { $0["lang"].string }.filter { seen.insert($0).inserted }
    }
    private var wantedLangs: [String] {
        langs.split { $0.isWhitespace || $0 == "," }.map(String.init)
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Form {
                if isVideo || isPlaylist {
                    options
                } else if let error {
                    Label {
                        Text("Couldn’t read this page’s formats").bold()
                        Text(error).font(.callout).textSelection(.enabled)
                    } icon: {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.yellow)
                    }
                } else {
                    HStack {
                        ProgressView().controlSize(.small)
                        Text(fetching ?? "Reading available formats…")
                    }
                }
            }
            .formStyle(.grouped)
            if let failure {
                Text(failure).font(.callout).foregroundStyle(.red).padding(.horizontal, 20).padding(.bottom, 8)
            }
            footer
        }
        .frame(width: 580)
        .frame(maxHeight: 680)
        .task { await load() }
        .task(id: "\(target)|\(folder)|\(audio)|\(audioFormat)") {
            guard !target.isEmpty else { return }
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled else { return }
            let args: [String: Any] = ["saveDir": folder.isEmpty ? NSNull() : folder, "fileName": target, "audio": audio]
            exists = (try? await Core.invoke("video_file_exists", args, returning: Bool.self)) ?? false
        }
    }

    /// "Downloading yt-dlp for videos… 42 %", on first use.
    private var fetching: String? {
        guard let tool = store.fetchingTool else { return nil }
        let name = ["ytdlp": "yt-dlp", "deno": "Deno"][tool.tool] ?? tool.tool
        let progress = tool.total.map { "\(tool.downloaded * 100 / max($0, 1)) %" } ?? bytes(tool.downloaded)
        return "Downloading \(name) for videos… \(progress)"
    }

    private var header: some View {
        HStack(spacing: 12) {
            AsyncImage(url: probe["thumbnail"].string.flatMap(URL.init)) { image in
                image.resizable().aspectRatio(contentMode: .fill)
            } placeholder: {
                Rectangle().fill(.quaternary).overlay { Image(systemName: "film").foregroundStyle(.secondary) }
            }
            .frame(width: 96, height: 54)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline).lineLimit(2)
                Text(subtitle).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding([.horizontal, .top], 20)
    }

    private var subtitle: String {
        if isPlaylist { return "Playlist · \(entries.count) videos" }
        let length = probe["duration"].number.map(clock)
        let live = probe["isLive"].bool == true ? "Live" : nil
        return [probe["uploader"].string ?? probe["channel"].string, live ?? length, host]
            .compactMap { $0 }.joined(separator: " · ")
    }

    @ViewBuilder private var options: some View {
        if isPlaylist {
            Section {
                Toggle("\(selected.count) of \(entries.count) selected", isOn: Binding(
                    get: { selected.count == entries.count },
                    set: { selected = $0 ? Set(entries.compactMap { $0["url"].string }) : [] }))
                    .toggleStyle(.checkbox)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(entries.enumerated()), id: \.offset) { index, entry in
                            let url = entry["url"].string ?? ""
                            Toggle(isOn: Binding(
                                get: { selected.contains(url) },
                                set: { if $0 { selected.insert(url) } else { selected.remove(url) } })
                            ) {
                                HStack {
                                    Text("\(index + 1)").monospacedDigit().foregroundStyle(.secondary)
                                    Text(entry["title"].string ?? url).lineLimit(1)
                                    Spacer()
                                    Text(entry["duration"].number.map(clock) ?? "").monospacedDigit().foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                }
                .frame(height: min(CGFloat(entries.count) * 24, 190))
                Toggle("One at a time", isOn: $oneByOne)
                    .help("Each video starts when the one before it is done.")
                Toggle("In a folder named after the playlist", isOn: $playlistFolder)
            }
        }
        Section {
            Picker("Format", selection: $audio) {
                Text("\(containerName) video").tag(false)
                Text("Audio only").tag(true)
            }
            .pickerStyle(.segmented)
            if total > 1 {
                Picker("Part of the video", selection: $part) {
                    Text("Whole video").tag(false)
                    Text("Only a part").tag(true)
                }
                .pickerStyle(.segmented)
                .onChange(of: part) {
                    // Starts with the first chapter, else the first minute.
                    guard part, from.isEmpty, to.isEmpty else { return }
                    from = clock(chapters.first?["start"].number ?? 0)
                    to = clock(chapters.first?["end"].number ?? Double(min(60, total)))
                }
                if part { partFields }
            }
        }
        Section {
            if audio {
                Picker("Audio format", selection: Binding { audioChoice?.json["audioFormat"].string ?? audioFormat } set: { audioFormat = $0 }) {
                    ForEach(audioChoices) { c in
                        // "Audio · MP3 320 kbps" in a video's list; the playlist's are named as they are.
                        let label = c.label.replacingOccurrences(of: "Audio · ", with: "")
                        let size = c.size.flatMap { c.subLabel.contains("~") ? nil : " · ~\(bytes(Int64($0)))" } ?? ""
                        Text("\(label)  \(Text(c.subLabel + size).foregroundStyle(.secondary))").tag(c.json["audioFormat"].string ?? "")
                    }
                }
                .pickerStyle(.radioGroup)
            } else {
                Picker(isPlaylist ? "Quality for every video" : "Quality", selection: $choice) {
                    ForEach(videoChoices) { c in
                        let size = c.size.flatMap { c.subLabel.contains("~") ? nil : " · ~\(bytes(Int64($0)))" } ?? ""
                        Text("\(c.label)  \(Text(c.subLabel + size).foregroundStyle(.secondary))").tag(c.id)
                    }
                }
                .pickerStyle(.radioGroup)
            }
        }
        Section {
            if isVideo {
                LabeledContent("File name") {
                    TextField("File name", text: $name, prompt: Text(stem)).labelsHidden()
                    Text(".\(ext)").foregroundStyle(.secondary)
                }
            }
            LabeledContent("Save to") {
                Text(folder.isEmpty ? (audio ? "Music folder (default)" : "Video folder (default)") : (folder as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(1).truncationMode(.head)
                Button("Choose…") { folder = chooseFolder(from: folder) ?? folder }
            }
            if exists, section == nil {
                Picker(selection: $overwrite) {
                    Text("Keep both").tag(false)
                    Text("Overwrite").tag(true)
                } label: {
                    Label("A file with this name already exists.", systemImage: "exclamationmark.triangle")
                }
            }
        }
        Section {
            DisclosureGroup("More options", isExpanded: $more) {
                if section != nil {
                    Text("A part is saved without subtitles, chapters and SponsorBlock — they follow the whole video’s timing.")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Group {
                    Toggle("Embed subtitles", isOn: $subs)
                    Toggle("Save subtitles as files", isOn: $saveSubs)
                    if saveSubs {
                        Picker("Subtitle files", selection: $subFormat) {
                            Text("SRT").tag("srt")
                            Text("Original").tag("original")
                        }
                    }
                    if subs || saveSubs {
                        TextField("Subtitle languages", text: $langs)
                        if isVideo, !hasWantedSubtitles {
                            Text(subtitleLangs.isEmpty
                                ? "This video has no subtitles."
                                : "This video has no subtitles in \(wantedLangs.joined(separator: ", ")), only in \(subtitleLangs.prefix(8).joined(separator: ", ")).")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(section != nil)
                Toggle("Embed thumbnail", isOn: $thumb)
                Toggle("Embed metadata", isOn: $meta)
                Toggle("Embed chapters", isOn: $embedChapters).disabled(section != nil)
                Picker("SponsorBlock", selection: $sponsor) {
                    Text("Off").tag("off")
                    Text("Mark").tag("mark")
                    Text("Remove").tag("remove")
                }
                .pickerStyle(.segmented)
                .disabled(section != nil)
            }
        }
    }

    private var partFields: some View {
        LabeledContent("From – to") {
            TextField("From", text: $from).labelsHidden().frame(width: 70)
            Text("–")
            TextField("To", text: $to).labelsHidden().frame(width: 70)
            if !chapters.isEmpty {
                Menu("Chapter") {
                    ForEach(Array(chapters.enumerated()), id: \.offset) { index, chapter in
                        let start = chapter["start"].number ?? 0
                        Button("\(clock(start))  \(chapter["title"].string ?? "Chapter \(index + 1)")") {
                            from = clock(start)
                            to = clock(chapter["end"].number ?? 0)
                        }
                    }
                }
                .fixedSize()
            }
            if range == nil {
                Text("1:23 or 1:02:03").foregroundStyle(.red)
            } else if let section, let size = picked?.size {
                Text("~" + bytes(Int64(size * Double(section.end - section.start) / Double(total)))).foregroundStyle(.secondary)
            }
        }
    }

    /// One of the video's subtitles is in the languages asked for (`prism_video::plan::lang_matches`).
    private var hasWantedSubtitles: Bool {
        subtitleLangs.contains { lang in
            wantedLangs.contains { pattern in
                if pattern.hasPrefix("-") { return false }
                if pattern == "all" { return true }
                if pattern.hasSuffix(".*") { return lang.hasPrefix(pattern.dropLast(2)) }
                let (l, p) = (lang.lowercased(), pattern.lowercased())
                return l == p || l.hasPrefix(p + "-")
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Cancel", role: .cancel) {
                store.invoke("cancel_video", ["id": capture.id])
                close()
            }
            .keyboardShortcut(.cancelAction)
            Spacer()
            Group {
                Menu("Later") {
                    Section("Add to queue") {
                        ForEach(store.queues) { queue in
                            Button(queue.name) { confirm(["type": "queue", "queueId": queue.id]) }
                        }
                    }
                } primaryAction: {
                    confirm(["type": "later"])
                }
                .fixedSize()
                Button(downloadTitle) { confirm(["type": "now"]) }
                    .keyboardShortcut(.defaultAction).prominentGlassButton()
            }
            .disabled(picked == nil || busy || (isPlaylist && selected.isEmpty) || (part && range == nil))
        }
        .padding([.horizontal, .bottom], 20)
    }

    private var downloadTitle: String {
        guard let picked else { return "Download" }
        let format = audioFormat == "opus" ? "Opus" : audioFormat.uppercased()
        if isPlaylist { return audio ? "Download \(selected.count) as \(format)" : "Download \(selected.count) Videos" }
        let what = audio ? format : "\(picked.quality) \(containerName)"
        if let section { return "Download \(clock(Double(section.start)))–\(clock(Double(section.end))) · \(what)" }
        return "Download \(what)"
    }

    private func close() {
        store.videos.removeAll { $0.id == capture.id }
    }

    private func load() async {
        let video = store.settings["video"]
        subs = video["embedSubtitles"].bool ?? false
        saveSubs = video["writeSubtitles"].bool ?? false
        subFormat = video["subtitleFormat"].string ?? "srt"
        langs = video["subtitleLangs"].string ?? "en.*"
        thumb = video["embedThumbnail"].bool ?? true
        meta = video["embedMetadata"].bool ?? true
        embedChapters = video["embedChapters"].bool ?? true
        sponsor = video["sponsorblock"].string ?? "off"
        overwrite = store.settings["downloads"]["conflict"].string == "overwrite"
        audioFormat = video["audioFormat"].string ?? "mp3"
        playlistFolder = video["playlistFolder"].bool ?? false
        do {
            probe = try await Core.invoke("probe_video", ["url": capture.pageUrl], returning: JSONValue.self)
        } catch {
            self.error = error.localizedDescription
            return
        }
        // The preferred quality from Settings, or the closest below it.
        let preferred = video["preferredHeight"].number ?? 1080
        if isVideo {
            // A quality picked in the browser's menu comes picked here, an audio format too.
            let pre = probe["choices"].array.map(VideoChoice.init).first { $0.id == capture.preselected }
            audio = pre?.isAudio == true
            if audio, let format = pre?.json["audioFormat"].string { audioFormat = format }
            choice = videoChoices.first { $0.id == pre?.id }?.id
                ?? videoChoices.first { $0.height <= preferred }?.id ?? videoChoices.first?.id ?? ""
        } else {
            choice = videoChoices.first { $0.height > 0 && $0.height <= preferred }?.id ?? "v1080"
            selected = Set(entries.compactMap { $0["url"].string })
        }
    }

    private func confirm(_ mode: [String: Any]) {
        guard let picked else { return }
        let options: [String: Any] = [
            "container": container, "audioFormat": audioFormat,
            "embedSubtitles": subs, "writeSubtitles": saveSubs, "subtitleFormat": subFormat, "subLangs": wantedLangs,
            "embedThumbnail": thumb, "embedMetadata": meta, "embedChapters": embedChapters,
            "sponsorblock": ["mode": sponsor, "categories": ["sponsor", "selfpromo", "interaction"]] as [String: Any],
        ]
        var decision: [String: Any] = [
            "captureId": capture.id, "pageUrl": capture.pageUrl, "choice": picked.json.any, "options": options,
            // The English fallback goes to the core.
            "title": title,
            "entries": entries.enumerated().compactMap { index, entry -> [String: Any]? in
                guard let url = entry["url"].string, selected.contains(url) else { return nil }
                return ["url": url, "title": entry["title"].any, "index": index + 1]
            },
            "oneAtATime": isPlaylist && oneByOne,
            "playlistFolder": playlistFolder,
            "mode": mode,
        ]
        if !folder.isEmpty { decision["saveDir"] = folder }
        if let thumbnail = probe["thumbnail"].string { decision["thumbnail"] = thumbnail }
        if let duration = probe["duration"].number { decision["duration"] = duration }
        if let section { decision["section"] = ["start": section.start, "end": section.end] }
        // An unchanged name isn't sent, so the core still decides it.
        if isVideo, !typedName.isEmpty, typedName != stem { decision["fileName"] = typedName }
        if exists { decision["conflict"] = overwrite ? "overwrite" : "rename" }
        busy = true
        Task {
            do {
                try await Core.invoke("confirm_video", ["decision": decision])
                close()
            } catch {
                failure = error.localizedDescription
            }
            busy = false
        }
    }
}

/// `1:23`, or `1:02:03` from an hour on.
private func clock(_ seconds: Double) -> String {
    let s = Int(seconds.rounded())
    return s >= 3600
        ? String(format: "%d:%02d:%02d", s / 3600, s % 3600 / 60, s % 60)
        : String(format: "%d:%02d", s / 60, s % 60)
}

/// Whole seconds from a typed time: `83`, `1:23`, `1:02:03`.
private func parseTime(_ text: String) -> Int? {
    let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ":", omittingEmptySubsequences: false)
        .map { $0.allSatisfy(\.isNumber) ? Int($0) : nil }
    guard (1...3).contains(parts.count), !parts.contains(nil), parts.dropFirst().allSatisfy({ $0! < 60 }) else { return nil }
    return parts.reduce(0) { $0 * 60 + $1! }
}

/// The video's id where its address has it (prism-core `video_id`: YouTube links).
private func videoID(_ pageURL: String) -> String? {
    guard let url = URLComponents(string: pageURL), var host = url.host else { return nil }
    for prefix in ["www.", "m."] where host.hasPrefix(prefix) { host.removeFirst(prefix.count) }
    let path = url.path.split(separator: "/").map(String.init)
    switch host {
    case "youtube.com", "music.youtube.com":
        if let v = url.queryItems?.first(where: { $0.name == "v" })?.value { return v }
        return path.count > 1 && ["shorts", "live", "embed"].contains(path[0]) ? path[1] : nil
    case "youtu.be": return path.first
    default: return nil
    }
}

/// The name a single video gets without one typed, minus the extension: the name template from
/// Settings (prism-core `render_name_template` and `sanitize_name`). Only shown in the name field.
private func fileStem(template: String, title: String, pageURL: String) -> String {
    var template = template.trimmingCharacters(in: .whitespaces)
    if template.hasSuffix(".%(ext)s") { template.removeLast(".%(ext)s".count) }
    var out = title
    if !template.isEmpty {
        out = template.replacingOccurrences(of: "%(title)s", with: title)
            .replacingOccurrences(of: "%(id)s", with: videoID(pageURL) ?? "")
            // Fields Facet doesn't know, and the brackets they leave empty.
            .replacingOccurrences(of: #"%\(.*?\)s"#, with: "", options: .regularExpression)
        for empty in ["[]", "()", "{}"] { out = out.replacingOccurrences(of: empty, with: "") }
        out = out.split(whereSeparator: \.isWhitespace).joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: "-_ "))
        if out.isEmpty { out = title }
    }
    let last = out.components(separatedBy: CharacterSet(charactersIn: "/\\")).last ?? ""
    var safe = last.replacingOccurrences(of: #"[<>:"|?*\x00-\x1f]"#, with: "_", options: .regularExpression)
        .trimmingCharacters(in: .whitespaces)
    while let end = safe.last, end == "." || end == " " { safe.removeLast() }
    return safe.isEmpty ? "download" : safe
}
