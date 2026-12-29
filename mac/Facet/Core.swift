import Foundation

/// The Rust core (crates/prism-ffi): commands and events as JSON, as in the Tauri shell.
enum Core {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    /// A command's answer nobody reads.
    struct Ignored: Decodable, Sendable {}

    private struct Reply<T: Decodable>: Decodable {
        let ok: T?
        let err: String?
    }

    private static let queue = DispatchQueue(label: "prism.core", attributes: .concurrent)

    /// Starts the core; `onEvent` runs on the main thread, in the order the core sent them.
    @MainActor static func start(onEvent: @escaping @MainActor (CoreEvent) -> Void) throws {
        handler = onEvent
        let error = prism_start(receive)
        if let error {
            defer { prism_free(error) }
            throw Failure(errorDescription: String(cString: error))
        }
    }

    @MainActor private static var handler: (@MainActor (CoreEvent) -> Void)?

    /// Called by the core on one of its own threads.
    private static let receive: @convention(c) (UnsafePointer<CChar>?) -> Void = { json in
        guard let json else { return }
        let data = Data(bytes: json, count: strlen(json))
        guard let event = try? JSONDecoder().decode(CoreEvent.self, from: data) else { return }
        DispatchQueue.main.async { MainActor.assumeIsolated { Core.handler?(event) } }
    }

    /// A command's answer at once, for what the app must know before its first window shows.
    /// It blocks, so only for a command that reads what the core has in memory.
    static func now(_ command: String) -> JSONValue? {
        let raw = prism_invoke(command, "{}")!
        defer { prism_free(raw) }
        return try? JSONDecoder().decode(Reply<JSONValue>.self, from: Data(bytes: raw, count: strlen(raw))).ok
    }

    @MainActor @discardableResult
    static func invoke<T: Decodable & Sendable>(
        _ command: String, _ args: [String: Any] = [:], returning: T.Type = Ignored.self
    ) async throws -> T {
        let json = String(decoding: try JSONSerialization.data(withJSONObject: args), as: UTF8.self)
        return try await withCheckedThrowingContinuation { continuation in
            queue.async {
                let raw = prism_invoke(command, json)!
                defer { prism_free(raw) }
                let data = Data(bytes: raw, count: strlen(raw))
                continuation.resume(with: Result {
                    let reply = try JSONDecoder().decode(Reply<T>.self, from: data)
                    if let err = reply.err { throw Failure(errorDescription: err) }
                    guard let value = reply.ok ?? (Ignored() as? T) else {
                        throw Failure(errorDescription: "\(command): empty answer")
                    }
                    return value
                })
            }
        }
    }
}

/// A value as command arguments take it.
func jsonObject(_ value: some Encodable) -> Any {
    (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(value))) ?? NSNull()
}

// Mirrors of crates/prism-core/src/model.rs and events.rs: only the fields the app shows.

enum Status: String, Decodable, Sendable {
    case idle, queued, connecting, downloading, retrying, paused, processing, completed, failed

    var isActive: Bool { [.connecting, .downloading, .retrying, .processing].contains(self) }
    var canPause: Bool { self == .queued || isActive }
    var canResume: Bool { [.idle, .paused, .failed].contains(self) }

    var label: String {
        switch self {
        case .idle: "Stopped"
        case .queued: "Queued"
        case .connecting: "Connecting…"
        case .downloading: "Downloading"
        case .retrying: "Retrying"
        case .paused: "Paused"
        case .processing: "Processing"
        case .completed: "Completed"
        case .failed: "Failed"
        }
    }
}

/// Any JSON: the settings travel whole, and the app reads the ones it has a control for.
enum JSONValue: Decodable, Sendable {
    case null
    case bool(Bool)
    case number(Double)
    case string(String)
    case array([JSONValue])
    case object([String: JSONValue])

    init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer()
        if c.decodeNil() {
            self = .null
        } else if let v = try? c.decode(Bool.self) {
            self = .bool(v)
        } else if let v = try? c.decode(Double.self) {
            self = .number(v)
        } else if let v = try? c.decode(String.self) {
            self = .string(v)
        } else if let v = try? c.decode([JSONValue].self) {
            self = .array(v)
        } else {
            self = .object(try c.decode([String: JSONValue].self))
        }
    }

    subscript(key: String) -> JSONValue {
        if case .object(let fields) = self { fields[key] ?? .null } else { .null }
    }

    var bool: Bool? { if case .bool(let v) = self { v } else { nil } }
    var number: Double? { if case .number(let v) = self { v } else { nil } }
    var string: String? { if case .string(let v) = self { v } else { nil } }
    var strings: [String] { if case .array(let v) = self { v.compactMap(\.string) } else { [] } }
    var array: [JSONValue] { if case .array(let v) = self { v } else { [] } }

    /// The value as command arguments take it, to send back what the core gave.
    var any: Any {
        switch self {
        case .null: NSNull()
        case .bool(let v): v
        case .number(let v): v
        case .string(let v): v
        case .array(let v): v.map(\.any)
        case .object(let v): v.mapValues(\.any)
        }
    }
}

struct Queue: Codable, Identifiable, Sendable {
    var id = ""
    var name = ""
    var maxConcurrent = 3
    /// Bytes per second; 0 is no limit.
    var speedLimit: Int64 = 0
    var position: Int64 = 0
    var builtin = false
    var schedule = Schedule()
    var running = false
}

struct Schedule: Codable, Sendable {
    var enabled = false
    /// "HH:MM", local time.
    var startTime: String?
    var stopTime: String?
    /// 1 is Monday, 7 Sunday; none is every day.
    var days: [Int] = []
    var onceDate: String?
    var retryFailed = false
    var onComplete = PostAction()
    var wake = false
}

/// What a queue does when it has finished: none, sound, exit, sleep, hibernate, shutdown, lock,
/// or command with its text in `value`.
struct PostAction: Codable, Sendable {
    var type = "none"
    var value: String?
}

struct DownloadItem: Decodable, Identifiable, Sendable {
    let id: String
    /// http, ftp, hls, dash, video or torrent.
    let kind: String
    let url: String
    let finalUrl: String?
    /// The server takes up a stopped download where it was; nil until it has answered.
    let resumable: Bool?
    let connections: Int
    /// Bytes per second; 0 is no limit of its own.
    let speedLimit: Int64
    let fileName: String
    let saveDir: String
    let size: Int64?
    let downloaded: Int64
    let status: Status
    let error: String?
    let category: String
    let description: String
    /// "sha256:…", checked when the download finishes.
    let checksum: String?
    let queueId: String?
    /// Order inside its queue.
    let position: Int64
    let addedAt: Int64
    /// Milliseconds, as `addedAt`: when it last started, and when it finished.
    let lastTryAt: Int64?
    let finishedAt: Int64?
    let trashed: Bool
    /// The site grabber project it was added from.
    let grabberProject: String?

    var fileURL: URL { URL(fileURLWithPath: saveDir).appendingPathComponent(fileName) }
}

struct Progress: Decodable, Sendable {
    let id: String
    let status: Status
    let downloaded: Int64
    let size: Int64?
    let speed: Int64
    let etaSecs: Int64?
    let connections: Int
    let detail: String?
    let fraction: Double?
}

/// What the details window polls for (`prism_core::manager::ItemDetails`).
struct ItemDetails: Decodable, Sendable {
    /// A part of the file one connection downloads (HLS and DASH: one media segment, counted
    /// instead of bytes).
    struct Segment: Decodable, Sendable {
        let start: Int64
        let pos: Int64
        let end: Int64
        let speed: Int64
        let state: String

        var isActive: Bool { state == "active" && pos < end }
        var fraction: Double { min(1, Double(pos - start) / Double(max(1, end - start))) }
    }
    struct Torrent: Decodable, Sendable {
        struct Pieces: Decodable, Sendable {
            let total: Int
            let done: Int
            /// The pieces in equal runs, in order: the share of each already downloaded.
            let map: [Double]
        }
        struct Peer: Decodable, Sendable {
            let address: String
            let client: String?
            let speed: Int64
        }
        let pieces: Pieces?
        let peers: [Peer]
    }
    let segments: [Segment]
    /// Bytes per second, one a second, oldest first.
    let speedHistory: [Int64]
    let torrent: Torrent?
}

struct Category: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
    let extensions: [String]
    /// Its own folder; without one, a folder named after it in the downloads folder.
    let saveDir: String?
}

/// A torrent's name and files (`prism_torrent::TorrentMeta`).
struct TorrentMeta: Decodable, Sendable {
    struct File: Decodable, Sendable {
        let index: Int
        let path: String
        let size: Int64
    }
    let infoHash: String
    let name: String
    let totalSize: Int64
    let files: [File]
}

/// A torrent waiting in the Add Torrent sheet: a magnet link, a link to a .torrent file, or
/// the path of a .torrent file.
struct TorrentRequest: Identifiable, Sendable {
    let id = UUID()
    let source: String
    /// A torrent already in the list, to choose its files again; `source` is empty then.
    var item: DownloadItem?
}

struct CaptureInfo: Decodable, Identifiable, Sendable {
    let id: String
    /// "video" and "torrent" have a window of their own; the core asks for it in an event.
    let kind: String
    let url: String
    let fileName: String
    let size: Int64?
    let mime: String?
    /// Nil until the server has answered.
    let resumable: Bool?
    let category: String
    let saveDir: String
    let description: String
    let probing: Bool
    let probeError: String?
    /// A file of this name is already in the folder.
    let exists: Bool
    /// The server wants a user name and a password.
    let needsAuth: Bool
    /// The item in the list that already has this address.
    let already: String?
}

/// How far a file of a ZIP downloaded on its own has come (the Download File sheet).
struct ZipProgress: Decodable, Sendable {
    let captureId: String
    let index: Int
    /// Unpacked bytes written.
    let done: Int64
}

/// Several links to choose from: a range of addresses, a pasted list or a page's links.
struct BatchInfo: Decodable, Identifiable, Sendable {
    struct Entry: Decodable, Identifiable, Sendable {
        let url: String
        let fileName: String
        let size: Int64?
        let category: String
        /// The link's text on its page.
        let text: String?
        var id: String { url }
    }

    let id: String
    let title: String
    let entries: [Entry]
}

/// A video page waiting for its quality to be chosen.
struct VideoCapture: Decodable, Identifiable, Sendable {
    let id: String
    let pageUrl: String
    let title: String?
    /// The quality picked in the browser's menu.
    let preselected: String?
}

/// A tool (yt-dlp, ffmpeg) being downloaded before its first use.
struct ToolProgress: Decodable, Sendable {
    let tool: String
    let downloaded: Int64
    let total: Int64?
}

struct Bootstrap: Decodable, Sendable {
    let items: [DownloadItem]
    let categories: [Category]
    let queues: [Queue]
    let settings: JSONValue
    let grabberProjects: [GrabberProject]
}

enum CoreEvent: Decodable, Sendable {
    case items([DownloadItem])
    case itemsRemoved([String])
    case progress([Progress])
    case categories([Category])
    case capture(CaptureInfo)
    case video(VideoCapture)
    case batch(BatchInfo)
    case toolsProgress(ToolProgress)
    case mediaJob(MediaJob)
    case zipProgress(ZipProgress)
    case torrent(String)
    /// A Hugging Face model's name or link ("": search), for the Download a Model sheet.
    case model(String)
    case clipboard([String])
    /// What a crawl of the site grabber did, by its project.
    case grabber(String, GrabberEvent)
    case queues([Queue])
    case settings(JSONValue)
    case playSound(String)
    /// A finished queue will sleep, shut down or lock the Mac after these seconds.
    case postAction(String, seconds: Int)
    case exit
    case completed(DownloadItem)
    case failed(DownloadItem)
    case notify(title: String, body: String)
    case showMain
    /// "Open when finished": a finished file, or the folder its archive was extracted into.
    case openFile(String)
    /// What happens once every download is done ("none" is nothing).
    case whenDone(String)
    case other

    private enum Keys: CodingKey { case type, payload }
    private struct Note: Decodable {
        let title: String
        let body: String
    }
    private struct Finished: Decodable {
        let name: String
    }
    private struct Sound: Decodable {
        let kind: String
    }
    private struct Torrent: Decodable {
        let source: String
    }
    private struct Grab: Decodable {
        let project_id: String
        let event: GrabberEvent
    }
    private struct Opened: Decodable {
        let path: String
    }
    private struct Pending: Decodable {
        let action: PostAction
        let seconds: Int
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        func payload<T: Decodable>() throws -> T { try c.decode(T.self, forKey: .payload) }
        switch try c.decode(String.self, forKey: .type) {
        case "itemsAdded": self = .items(try payload())
        case "itemUpdated": self = .items([try payload()])
        case "completed": self = .completed(try payload())
        case "failed": self = .failed(try payload())
        case "settingsChanged": self = .settings(try payload())
        case "queuesChanged": self = .queues(try payload())
        case "playSound": self = .playSound((try payload() as Sound).kind)
        case "postActionPending":
            let pending: Pending = try payload()
            self = .postAction(pending.action.type, seconds: pending.seconds)
        case "exitRequested": self = .exit
        case "notify":
            let note: Note = try payload()
            self = .notify(title: note.title, body: note.body)
        case "queueFinished":
            let queue: Finished = try payload()
            self = .notify(title: "Queue finished", body: "\(queue.name) has no more downloads.")
        case "itemsRemoved": self = .itemsRemoved(try payload())
        case "progress": self = .progress(try payload())
        case "categoriesChanged": self = .categories(try payload())
        case "captureRequested", "captureUpdated": self = .capture(try payload())
        case "videoRequested": self = .video(try payload())
        case "batchRequested": self = .batch(try payload())
        case "toolsProgress": self = .toolsProgress(try payload())
        case "mediaJob": self = .mediaJob(try payload())
        case "zipProgress": self = .zipProgress(try payload())
        case "openTorrent": self = .torrent((try payload() as Torrent).source)
        case "openModel": self = .model((try payload() as Torrent).source)
        case "clipboardUrls": self = .clipboard(try payload())
        case "grabber":
            let grab: Grab = try payload()
            self = .grabber(grab.project_id, grab.event)
        case "showMain": self = .showMain
        case "openFile": self = .openFile((try payload() as Opened).path)
        case "whenDoneChanged": self = .whenDone((try payload() as PostAction).type)
        default: self = .other
        }
    }
}
