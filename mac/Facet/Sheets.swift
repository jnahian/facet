import SwiftUI

/// Asks for an address; the core then opens the Download File sheet for it.
struct AddURLSheet: View {
    private var store = Store.shared
    @State private var url = ""
    @State private var error: String?
    @State private var busy = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("New Download").font(.headline)
            TextField("Address", text: $url, prompt: Text("https://, ftp:// or magnet:"))
                .textFieldStyle(.roundedBorder)
                .onSubmit(add)
            if let error {
                Text(error).font(.callout).foregroundStyle(.red)
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { store.showAddURL = false }
                    .keyboardShortcut(.cancelAction)
                Button("Continue", action: add)
                    .keyboardShortcut(.defaultAction)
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
    }

    private func add() {
        busy = true
        Task {
            do {
                let info = try await Core.invoke("add_url", ["url": url], returning: CaptureInfo.self)
                // A video page and a torrent get sheets of their own, which the core asks for.
                if info.kind != "video", info.kind != "torrent" { store.addCapture(info) }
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
    @State private var name = ""
    @State private var folder = ""

    init(info: CaptureInfo) {
        self.info = info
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
                }
                LabeledContent("Save to") {
                    Text((folder as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.head)
                    Button("Choose…") { folder = chooseFolder(from: folder) ?? folder }
                }
                if let problem = info.probeError {
                    Text(problem).foregroundStyle(.red)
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
                Button("Download Later") { confirm(mode: "later") }
                Button("Download") { confirm(mode: "now") }
                    .keyboardShortcut(.defaultAction)
            }
            .disabled(name.isEmpty)
            .padding([.horizontal, .bottom], 20)
        }
        .frame(width: 520)
        .onAppear {
            name = info.fileName
            folder = info.saveDir
        }
        // The server's answer may bring a better name and with it another category's folder:
        // they replace what the user has not changed.
        .onChange(of: info.fileName) { old, new in if name == old { name = new } }
        .onChange(of: info.saveDir) { old, new in if folder == old { folder = new } }
    }


    private func confirm(mode: String) {
        let decision: [String: Any] = ["id": info.id, "fileName": name, "saveDir": folder, "mode": ["type": mode]]
        store.run {
            try await Core.invoke("confirm_capture", ["decision": decision])
            store.captures.removeAll { $0.id == info.id }
        }
    }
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
