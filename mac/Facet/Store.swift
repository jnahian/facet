import AppKit
import Observation
import UserNotifications

enum Filter: Hashable {
    case all, unfinished, finished, trash
    case category(String)
    case queue(String)
    case grabber(String)
}

@MainActor @Observable
final class Store {
    static let shared = Store()

    var items: [String: DownloadItem] = [:]
    var progress: [String: Progress] = [:]
    var categories: [Category] = []
    var queues: [Queue] = []
    var settings = JSONValue.null
    /// The queue in the editor sheet (a new one has no id yet).
    var editingQueue: Queue?
    /// The download in the properties sheet.
    var editingItem: DownloadItem?
    /// What a finished queue is about to do to the Mac, for the alert that can cancel it.
    var pendingAction: String?
    /// What happens once every download is done: none, sleep, shutdown or exit. Not kept when Facet quits.
    var whenDone = "none"
    /// Downloads waiting for an answer in the Download File sheet, oldest first.
    var captures: [CaptureInfo] = []
    /// Video pages waiting for a quality in the Download Video sheet, oldest first.
    var videos: [VideoCapture] = []
    /// Torrents waiting in the Add Torrent sheet, oldest first.
    var torrents: [TorrentRequest] = []
    var batches: [BatchInfo] = []
    /// Hugging Face models waiting in the Download a Model sheet, oldest first.
    var models: [ModelRequest] = []
    /// The site grabber's saved projects, its crawls going on by project, and its open sheet.
    var grabberProjects: [GrabberProject] = []
    var crawls: [String: Crawl] = [:]
    var grabber: GrabberRequest?
    /// The tool the core is downloading for the video sheet.
    var fetchingTool: ToolProgress?
    /// Bytes written of each ZIP file being downloaded on its own, by "capture id/file number".
    var zipDone: [String: Int64] = [:]
    var showAddURL = false
    var error: String?
    /// Opens the main window and brings Facet forward (set by the menu bar icon).
    @ObservationIgnored var showMain: () -> Void = {}
    /// Opens the Tools window, for the panels that are no SwiftUI scene.
    @ObservationIgnored var showTools: () -> Void = {}
    /// Open and close a download's Details window (set with `showMain`).
    @ObservationIgnored var showDetails: ((String) -> Void)?
    @ObservationIgnored var closeDetails: ((String) -> Void)?
    /// The downloads whose window opened by itself when they started.
    @ObservationIgnored var shownDetails: Set<String> = []
    /// The downloads with a Details window on screen, or about to be.
    @ObservationIgnored var openDetails: Set<String> = []
    @ObservationIgnored private var sound: NSSound?
    /// When the current burst of "Download complete" / "Download failed" notifications began,
    /// and how many it has: at most three in ten seconds, as hundreds of files can finish at once.
    private var burst = (since: Date.distantPast, count: 0)

    var isDownloading: Bool {
        items.values.contains { (progress[$0.id]?.status ?? $0.status).isActive }
    }

    func start() {
        #if DEBUG
        // Debug builds keep their list apart from the real one.
        let dir = URL.applicationSupportDirectory.appendingPathComponent("Facet-Dev").path
        setenv("PRISM_DATA_DIR", dir, 1)
        #endif
        do {
            try Core.start { [self] event in apply(event) }
        } catch {
            self.error = "Facet failed to start: \(error.localizedDescription)"
            return
        }
        run {
            let boot = try await Core.invoke("bootstrap", returning: Bootstrap.self)
            self.categories = boot.categories
            self.queues = boot.queues
            self.settings = boot.settings
            self.grabberProjects = boot.grabberProjects
            self.upsert(boot.items)
            // "Keep yt-dlp up to date": Facet's own copy, once there is one. Videos work without the check.
            if boot.settings["video"]["autoUpdate"].bool == true,
                (try? await Core.invoke("tool_status", returning: JSONValue.self))?["ytDlp"]["source"].string == "managed" {
                _ = try? await Core.invoke("update_ytdlp")
            }
        }
        #if !DEBUG
        // Self-heal browser integration on every start (cheap, idempotent).
        invoke("register_integration")
        #endif
    }

    /// Runs a core command and shows its error, if any.
    func run(_ work: @escaping @MainActor () async throws -> Void) {
        Task {
            do { try await work() } catch { self.error = error.localizedDescription }
        }
    }

    func invoke(_ command: String, _ args: [String: Any] = [:]) {
        run { try await Core.invoke(command, args) }
    }

    func addCapture(_ info: CaptureInfo) {
        if let i = captures.firstIndex(where: { $0.id == info.id }) {
            captures[i] = info
        } else {
            captures.append(info)
        }
    }

    /// Where a category's files go when no folder was picked.
    func folder(for category: String) -> String {
        let downloads = settings["downloads"]
        let base = downloads["defaultDir"].string ?? ""
        guard let category = categories.first(where: { $0.id == category }) else { return base }
        if let own = category.saveDir { return own }
        return downloads["useCategoryFolders"].bool ?? true ? (base as NSString).appendingPathComponent(category.name) : base
    }

    private func upsert(_ list: [DownloadItem]) {
        for item in list {
            items[item.id] = item
            // Live progress belongs to a running download only.
            if !item.status.isActive { progress[item.id] = nil }
            showDetailsWhenStarted(item)
        }
    }

    /// Plays the sound for "complete", "failed", "queue" or "added": the user's own file, or one
    /// of the app's. The core only asks for sounds that are switched on.
    func play(_ kind: String, completeSound: String? = nil) {
        let sounds = settings["sounds"]
        let chosen = completeSound ?? sounds["completeSound"].string ?? "classic"
        let own = switch kind {
        case "failed": sounds["customFailed"].string
        case "queue": sounds["customQueue"].string
        case "added": sounds["customAdded"].string
        default: chosen == "custom" ? sounds["customComplete"].string : nil
        }
        let url: URL? = if let own, !own.isEmpty {
            URL(fileURLWithPath: own)
        } else {
            Bundle.main.url(
                // A download added sounds like Pop, as in Prism.
                forResource: kind == "added" ? "complete-pop"
                    : kind == "complete" && chosen != "classic" && chosen != "custom" ? "complete-\(chosen)" : kind,
                withExtension: "wav", subdirectory: "sounds")
        }
        guard let url, let sound = NSSound(contentsOf: url, byReference: true) else { return }
        sound.volume = Float(sounds["volume"].number ?? 1)
        sound.play()
        self.sound = sound
    }

    /// Changes one setting; the core answers with all of them.
    func set(_ section: String, _ key: String, _ value: Any) {
        run {
            self.settings = try await Core.invoke(
                "update_settings", ["patch": [section: [key: value]]], returning: JSONValue.self)
        }
    }

    private func notifyFinished(_ title: String, _ body: String) {
        if Date.now.timeIntervalSince(burst.since) > 10 { burst = (.now, 0) }
        burst.count += 1
        if burst.count <= 3 { notify(title, body) }
    }

    /// "Open when finished". Checked again here, as in Prism: a folder, or a file of a type that
    /// is shown and not run. The core's own list of types never opened decides.
    private func openFinished(_ path: String) {
        var folder: ObjCBool = false
        guard FileManager.default.fileExists(atPath: path, isDirectory: &folder) else { return }
        let url = URL(fileURLWithPath: path)
        if folder.boolValue {
            // A folder that is an app (from "Some.app.zip") is shown, not started.
            if NSWorkspace.shared.isFilePackage(atPath: path) { return NSWorkspace.shared.activateFileViewerSelecting([url]) }
        } else {
            // A file with no type runs in Terminal, and so does a program.
            guard !url.pathExtension.isEmpty, !FileManager.default.isExecutableFile(atPath: path) else { return }
        }
        NSWorkspace.shared.open(url)
    }

    func notify(_ title: String, _ body: String) {
        guard settings["general"]["notifications"].bool ?? true else { return }
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    private func apply(_ event: CoreEvent) {
        switch event {
        case .items(let list): upsert(list)
        case .itemsRemoved(let ids):
            for id in ids {
                items[id] = nil
                progress[id] = nil
                if shownDetails.remove(id) != nil { closeDetails?(id) }
            }
        case .progress(let list):
            for p in list where items[p.id] != nil { progress[p.id] = p }
        case .categories(let list): categories = list
        case .capture(let info):
            addCapture(info)
            showMain()
        case .video(let video):
            videos.append(video)
            showMain()
        case .batch(let batch):
            batches.append(batch)
            showMain()
        case .torrent(let source):
            torrents.append(TorrentRequest(source: source))
            showMain()
        case .model(let source):
            models.append(ModelRequest(source: source))
            showMain()
        case .clipboard(let urls): copied(urls)
        case .grabber(let project, let event): applyGrabber(project, event)
        case .toolsProgress(let p):
            fetchingTool = p.total.map { p.downloaded >= $0 } == true ? nil : p
        case .mediaJob(let job): Tools.shared.update(job)
        case .zipProgress(let p): zipDone["\(p.captureId)/\(p.index)"] = p.done
        case .settings(let settings): self.settings = settings
        case .queues(let list): queues = list
        case .playSound(let kind): play(kind)
        case .postAction(let action, let seconds):
            let what = ["sleep": "go to sleep", "hibernate": "go to sleep", "shutdown": "shut down", "lock": "lock"][action] ?? action
            pendingAction = "The downloads have finished. This Mac will \(what) in \(seconds) seconds."
            showMain()
        case .exit: NSApp.terminate(nil)
        case .completed(let item):
            upsert([item])
            if !CompleteWindow.show(item, mainInView: mainInView) { notifyFinished("Download complete", item.fileName) }
        case .failed(let item):
            upsert([item])
            notifyFinished("Download failed", [item.fileName, item.error].compactMap { $0 }.joined(separator: "\n"))
        case .notify(let title, let body): notify(title, body)
        case .showMain: showMain()
        case .openFile(let path): openFinished(path)
        case .whenDone(let action): whenDone = action
        case .other: break
        }
    }
}
