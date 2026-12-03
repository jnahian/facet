import SwiftUI

/// A file in a ZIP that is about to be downloaded (`prism_core::manager::ZipFile`).
struct ZipFile: Decodable, Sendable {
    /// Its number in the archive.
    let index: Int
    /// Path inside the archive, folders separated by "/".
    let path: String
    /// Unpacked size.
    let size: Int64
    let encrypted: Bool
    /// The core can download just this file.
    let extractable: Bool
}

/// A row of the list: a file, or a folder with what is in it.
private struct ZipNode: Identifiable {
    let id: String
    let name: String
    var file: ZipFile?
    var children: [ZipNode]?
    let size: Int64
    let count: Int
}

/// The files as a tree, folders first.
private func zipNodes(_ files: [(parts: ArraySlice<Substring>, file: ZipFile)], under prefix: String = "") -> [ZipNode] {
    var folders: [Substring: [(parts: ArraySlice<Substring>, file: ZipFile)]] = [:]
    var rows: [ZipNode] = []
    for (parts, file) in files {
        guard let name = parts.first else { continue }
        if parts.count == 1 {
            rows.append(ZipNode(id: "\(file.index)", name: String(name), file: file, size: file.size, count: 1))
        } else {
            folders[name, default: []].append((parts.dropFirst(), file))
        }
    }
    let byName: (ZipNode, ZipNode) -> Bool = { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    return folders.map { name, inside in
        ZipNode(
            id: "\(prefix)\(name)/", name: String(name), children: zipNodes(inside, under: "\(prefix)\(name)/"),
            size: inside.reduce(0) { $0 + $1.file.size }, count: inside.count)
    }.sorted(by: byName) + rows.sorted(by: byName)
}

/// "What's inside" a ZIP in the Download File sheet: nothing is read until it is opened, then
/// only the archive's list of files. Any file can be downloaded on its own into `folder`.
struct ZipContents: View {
    let captureId: String
    let folder: String
    private var store = Store.shared
    @State private var open = false
    @State private var rows: [ZipNode]?
    @State private var summary = ""
    /// The core's code for why the list can't be shown.
    @State private var problem: String?
    @State private var saves: [Int: Save] = [:]

    private enum Save {
        case saving
        case saved(String)
        case failed(String)
    }

    init(captureId: String, folder: String) {
        self.captureId = captureId
        self.folder = folder
    }

    /// Every file and folder, so the list is as tall as its rows all opened, up to a limit.
    private func count(_ nodes: [ZipNode]) -> Int {
        nodes.reduce(0) { $0 + 1 + count($1.children ?? []) }
    }

    var body: some View {
        DisclosureGroup(isExpanded: $open) {
            if let problem {
                Text(listProblem(problem)).foregroundStyle(.secondary)
            } else if let rows, rows.isEmpty {
                Text("This archive is empty.").foregroundStyle(.secondary)
            } else if let rows {
                List(rows, children: \.children, rowContent: row)
                    .frame(height: min(200, CGFloat(count(rows)) * 28 + 12))
            } else {
                HStack {
                    ProgressView().controlSize(.small)
                    Text("Reading the list of files…").foregroundStyle(.secondary)
                }
            }
        } label: {
            LabeledContent("What’s inside") { Text(summary) }
        }
        // Opening it again after a problem tries again.
        .onChange(of: open) { if open, rows == nil { load() } }
    }

    private func row(_ node: ZipNode) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Label(node.name, systemImage: node.file == nil ? "folder" : "doc").lineLimit(1).truncationMode(.middle)
                Spacer()
                if let file = node.file {
                    state(of: file)
                } else {
                    Text("\(node.count) files · \(bytes(node.size))").foregroundStyle(.secondary).monospacedDigit()
                }
            }
            if let file = node.file, case .failed(let code) = saves[file.index] {
                Text(fileProblem(code)).font(.caption).foregroundStyle(.red)
            }
        }
    }

    @ViewBuilder private func state(of file: ZipFile) -> some View {
        switch saves[file.index] {
        case .saved(let path):
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)]) }
                .buttonStyle(.link)
            Image(systemName: "checkmark").foregroundStyle(.green)
        case .saving:
            // Small files are done in a moment.
            if file.size >= 4 << 20 {
                ProgressView(value: Double(min(store.zipDone["\(captureId)/\(file.index)"] ?? 0, file.size)), total: Double(file.size))
                    .frame(width: 90)
                Button("Stop", systemImage: "xmark.circle.fill") {
                    store.invoke("cancel_zip_file", ["id": captureId, "index": file.index])
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Stop")
            } else {
                ProgressView().controlSize(.small)
            }
        case .failed, nil:
            Text(bytes(file.size)).foregroundStyle(.secondary).monospacedDigit()
            if file.extractable {
                Button("Download just this file", systemImage: "arrow.down.circle") { save(file) }
                    .labelStyle(.iconOnly).buttonStyle(.borderless).help("Download just this file")
                    .disabled(folder.isEmpty)
            } else if file.encrypted {
                Image(systemName: "lock").foregroundStyle(.secondary).help("Protected with a password")
            }
        }
    }

    private func load() {
        problem = nil
        Task {
            do {
                let files = try await Core.invoke("zip_contents", ["id": captureId], returning: [ZipFile].self)
                rows = zipNodes(files.map { file in
                    (ArraySlice(file.path.split { $0 == "/" || $0 == "\\" }), file)
                })
                summary = "\(files.count) files · \(bytes(files.reduce(0) { $0 + $1.size })) unpacked"
            } catch {
                problem = error.localizedDescription
            }
        }
    }

    private func save(_ file: ZipFile) {
        saves[file.index] = .saving
        store.zipDone["\(captureId)/\(file.index)"] = nil
        Task {
            do {
                saves[file.index] = .saved(try await Core.invoke(
                    "extract_zip_file", ["id": captureId, "index": file.index, "dir": folder], returning: String.self))
            } catch {
                let code = error.localizedDescription
                saves[file.index] = code == "zip:cancelled" ? nil : .failed(code)
            }
        }
    }

    private func commonProblem(_ code: String) -> String {
        switch code {
        case "zip:protected": "The server didn’t let Facet in. The download may need the browser’s sign-in."
        case "zip:changed": "The file on the server has changed. Cancel and add the download again."
        case "zip:network": "Couldn’t reach the server. Check the connection and try again."
        default: "The server didn’t answer as expected. Try again later."
        }
    }

    /// Why the list can't be shown (the download itself still works).
    private func listProblem(_ code: String) -> String {
        switch code {
        case "zip:noRanges": "The server sends this file only as a whole, so its contents can’t be listed before downloading."
        case "zip:notZip": "This doesn’t look like a ZIP archive, so there’s no list of files to show."
        case "zip:split": "This archive is split into parts, and its list of files isn’t in this one."
        case "zip:tooBig": "This archive holds too many files to list here."
        case "zip:damaged": "The archive’s list of files is damaged."
        default: commonProblem(code)
        }
    }

    /// Why a file wasn't saved.
    private func fileProblem(_ code: String) -> String {
        switch code {
        case "zip:damaged": "The file came out damaged, so it wasn’t kept."
        case "zip:disk": "Couldn’t save the file in this folder."
        case "zip:threat": "Your antivirus found a threat in this file, so it wasn’t kept."
        default: commonProblem(code)
        }
    }
}
