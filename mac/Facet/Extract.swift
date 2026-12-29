import AppKit

extension DownloadItem {
    /// An archive the core extracts, by its name, as `prism_core::archive::detect` reads it:
    /// ZIP, 7z, RAR and tar, and the parts of a split one.
    var isArchive: Bool {
        guard !["video", "hls", "dash"].contains(kind) else { return false }
        let name = fileName.lowercased()
        let endings = [
            ".zip", ".7z", ".rar", ".tar", ".tar.gz", ".tgz", ".tar.xz", ".txz", ".tar.bz2", ".tbz2", ".tbz",
            ".tar.zst", ".tar.zstd", ".tzst",
        ]
        // name.7z.001, name.zip.002 and name.r00.
        return endings.contains(where: name.hasSuffix)
            || name.wholeMatch(of: /.+\.(7z|zip)\.\d{3,}/) != nil || name.wholeMatch(of: /.+\.r\d\d/) != nil
    }
}

extension Store {
    /// "Extract": a finished archive goes into a new folder beside it, which then opens. An
    /// encrypted one asks for its password, again while the password does not fit.
    func extract(_ item: DownloadItem, password: String? = nil, remember: Bool = false) {
        run {
            let args: [String: Any] = ["id": item.id, "password": password ?? NSNull(), "remember": remember]
            let outcome = try await Core.invoke("extract_item", args, returning: JSONValue.self)
            if let folder = outcome["folder"].string {
                NSWorkspace.shared.open(URL(fileURLWithPath: folder))
                return
            }
            switch outcome["reason"].string {
            case "needsPassword":
                if let typed = self.askPassword(for: item, wrong: password != nil) {
                    self.extract(item, password: typed.password, remember: typed.remember)
                }
            case "missingParts": self.error = "A part of \(item.fileName) is missing. \(outcome["detail"].string ?? "")"
            case "damaged": self.error = "\(item.fileName) is damaged and can't be extracted."
            case "noSpace": self.error = "There is not enough free space to extract \(item.fileName)."
            case "tooBig": self.error = "\(item.fileName) unpacks to more than Facet extracts by itself. Open it with another app."
            case "unsupported": self.error = "Facet can't extract this kind of archive."
            case "busy": break  // already being extracted
            default: self.error = outcome["detail"].string ?? "\(item.fileName) could not be extracted."
            }
        }
    }

    private func askPassword(for item: DownloadItem, wrong: Bool) -> (password: String, remember: Bool)? {
        let alert = NSAlert()
        alert.messageText = wrong ? "That password doesn't fit" : "This archive needs a password"
        alert.informativeText = item.fileName
        let field = NSSecureTextField(frame: NSRect(x: 0, y: 26, width: 260, height: 22))
        let remember = NSButton(checkboxWithTitle: "Try it for other archives too", target: nil, action: nil)
        remember.frame = NSRect(x: 0, y: 0, width: 260, height: 18)
        let box = NSView(frame: NSRect(x: 0, y: 0, width: 260, height: 48))
        box.addSubview(field)
        box.addSubview(remember)
        alert.accessoryView = box
        alert.addButton(withTitle: "Extract")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn, !field.stringValue.isEmpty else { return nil }
        return (field.stringValue, remember.state == .on)
    }
}
