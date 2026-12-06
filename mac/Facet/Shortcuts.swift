import SwiftUI

/// A command whose keys can be changed in Settings › Shortcuts, in the menus' order.
enum Shortcut: String, CaseIterable {
    case newDownload, openTorrent
    case find
    case resume, pause, resumeAll, pauseAll, open, quickLook, showInFinder, details, properties
    case moveUp, moveDown, moveToTrash, deleteWithFiles, emptyTrash
    case allDownloads, unfinished, finished, trash
    case mainWindow, miniWindow, dropZone, statistics, tools

    var title: String {
        switch self {
        case .newDownload: "New Download…"
        case .openTorrent: "Open Torrent File…"
        case .find: "Find…"
        case .resume: "Resume"
        case .pause: "Pause"
        case .resumeAll: "Resume All"
        case .pauseAll: "Pause All"
        case .open: "Open"
        case .quickLook: "Quick Look"
        case .showInFinder: "Show in Finder"
        case .details: "Details"
        case .properties: "Properties…"
        case .moveUp: "Move Up"
        case .moveDown: "Move Down"
        case .moveToTrash: "Move to Trash"
        case .deleteWithFiles: "Delete with Files…"
        case .emptyTrash: "Empty Trash"
        case .allDownloads: "All Downloads"
        case .unfinished: "Unfinished"
        case .finished: "Finished"
        case .trash: "Trash"
        case .mainWindow: "Facet"
        case .miniWindow: "Mini Window"
        case .dropZone: "Drop Zone"
        case .statistics: "Statistics"
        case .tools: "Tools"
        }
    }

    var menu: String {
        switch self {
        case .newDownload, .openTorrent: "File"
        case .find: "Edit"
        case .allDownloads, .unfinished, .finished, .trash: "View"
        case .mainWindow, .miniWindow, .dropZone, .statistics, .tools: "Window"
        default: "Downloads"
        }
    }

    /// Its keys until changed: Finder's where Finder has the command.
    var standard: KeyboardShortcut {
        switch self {
        case .newDownload: KeyboardShortcut("n")
        case .openTorrent: KeyboardShortcut("o")
        case .find: KeyboardShortcut("f")
        case .resume: KeyboardShortcut("r")
        case .pause: KeyboardShortcut(".")
        case .resumeAll: KeyboardShortcut("r", modifiers: [.command, .option])
        case .pauseAll: KeyboardShortcut(".", modifiers: [.command, .option])
        case .open: KeyboardShortcut(.downArrow)
        case .quickLook: KeyboardShortcut("y")
        case .showInFinder: KeyboardShortcut("r", modifiers: [.command, .shift])
        case .details: KeyboardShortcut("i", modifiers: [.command, .option])
        case .properties: KeyboardShortcut("i")
        case .moveUp: KeyboardShortcut(.upArrow, modifiers: [.command, .option])
        case .moveDown: KeyboardShortcut(.downArrow, modifiers: [.command, .option])
        case .moveToTrash: KeyboardShortcut(.delete)
        case .deleteWithFiles: KeyboardShortcut(.delete, modifiers: [.command, .option])
        case .emptyTrash: KeyboardShortcut(.delete, modifiers: [.command, .shift])
        case .allDownloads: KeyboardShortcut("1")
        case .unfinished: KeyboardShortcut("2")
        case .finished: KeyboardShortcut("3")
        case .trash: KeyboardShortcut("4")
        case .mainWindow: KeyboardShortcut("0")
        case .miniWindow: KeyboardShortcut("m", modifiers: [.command, .shift])
        case .dropZone: KeyboardShortcut("d", modifiers: [.command, .shift])
        case .statistics: KeyboardShortcut("s", modifiers: [.command, .shift])
        case .tools: KeyboardShortcut("t", modifiers: [.command, .shift])
        }
    }
}

/// The keys of each command. They are Facet's own, not the core's, so UserDefaults keeps them.
@MainActor @Observable
final class ShortcutKeys {
    static let shared = ShortcutKeys()

    /// The changed ones by command: "" for none, else the modifiers' raw value, a space, the key.
    private var changed = UserDefaults.standard.dictionary(forKey: "shortcuts") as? [String: String] ?? [:] {
        didSet { UserDefaults.standard.set(changed, forKey: "shortcuts") }
    }

    var isStandard: Bool { changed.isEmpty }

    subscript(command: Shortcut) -> KeyboardShortcut? {
        get {
            guard let saved = changed[command.rawValue] else { return command.standard }
            guard let space = saved.firstIndex(of: " "), let modifiers = Int(saved[..<space]),
                  let key = saved[saved.index(after: space)...].first else { return nil }
            return KeyboardShortcut(KeyEquivalent(key), modifiers: EventModifiers(rawValue: modifiers))
        }
        set {
            // Keys are for one command: the one that had them loses them.
            for other in Shortcut.allCases where other != command && newValue != nil && self[other] == newValue {
                save(nil, for: other)
            }
            save(newValue, for: command)
        }
    }

    func restoreDefaults() { changed = [:] }

    private func save(_ shortcut: KeyboardShortcut?, for command: Shortcut) {
        changed[command.rawValue] = shortcut == command.standard
            ? nil : shortcut.map { "\($0.modifiers.rawValue) \($0.key.character)" } ?? ""
    }
}

extension View {
    /// The keys the user gave `command`.
    @MainActor func shortcut(_ command: Shortcut) -> some View { keyboardShortcut(ShortcutKeys.shared[command]) }
}

extension Scene {
    @MainActor func shortcut(_ command: Shortcut) -> some Scene { keyboardShortcut(ShortcutKeys.shared[command]) }
}

extension KeyboardShortcut {
    /// As menus show it: ⌥⌘R.
    var symbols: String {
        let marks: [(EventModifiers, String)] = [(.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘")]
        let value = key.character.unicodeScalars.first?.value ?? 0
        let name: String = switch key {
        case .upArrow: "↑"
        case .downArrow: "↓"
        case .leftArrow: "←"
        case .rightArrow: "→"
        case .delete: "⌫"
        case .deleteForward: "⌦"
        case .return: "↩"
        case .tab: "⇥"
        case .space: "Space"
        case .home: "↖"
        case .end: "↘"
        case .pageUp: "⇞"
        case .pageDown: "⇟"
        default: (0xF704...0xF71A).contains(value) ? "F\(value - 0xF703)" : String(key.character).uppercased()
        }
        return marks.filter { modifiers.contains($0.0) }.map(\.1).joined() + name
    }
}

/// Settings › Shortcuts.
struct ShortcutSettings: View {
    @State private var recording: Shortcut?
    private var keys = ShortcutKeys.shared

    var body: some View {
        Form {
            ForEach(["File", "Edit", "Downloads", "View", "Window"], id: \.self) { menu in
                Section(menu) {
                    ForEach(Shortcut.allCases.filter { $0.menu == menu }, id: \.self) { command in
                        LabeledContent(command.title) { ShortcutRecorder(command: command, recording: $recording) }
                    }
                }
            }
            Section {
                Button("Restore Defaults") { keys.restoreDefaults() }.disabled(keys.isStandard)
            } footer: {
                Text("Click a shortcut and type the new keys, with ⌘, ⌥ or ⌃: ⌫ removes it, Esc leaves it. Space for Quick Look, Return and Esc in sheets, and the system's keys (⌘Q, ⌘W, ⌘C…) stay as they are.")
            }
        }
        .onDisappear { recording = nil }
    }
}

/// A command's keys, as a button that takes the next keys typed.
private struct ShortcutRecorder: View {
    let command: Shortcut
    @Binding var recording: Shortcut?
    @State private var monitor: Any?
    private var keys = ShortcutKeys.shared

    /// Quit, Close, Settings, Hide, Minimize and the Edit menu's keys.
    private static let reserved = "qw,hmcvxaz".map { KeyboardShortcut(KeyEquivalent($0)) }
        + [KeyboardShortcut("z", modifiers: [.command, .shift])]

    var body: some View {
        Button(recording == command ? "Type the keys…" : keys[command]?.symbols ?? "None") {
            recording = recording == command ? nil : command
        }
        .onChange(of: recording == command) { listen($1) }
        .onDisappear { listen(false) }
    }

    private func listen(_ on: Bool) {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        guard on else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            if event.isARepeat { return nil }
            let flags = event.modifierFlags
            let modifiers = EventModifiers([(NSEvent.ModifierFlags.command, EventModifiers.command),
                                            (.option, .option), (.control, .control), (.shift, .shift)]
                .filter { flags.contains($0.0) }.map(\.1))
            switch event.keyCode {
            case 53:  // Esc
                recording = nil
            case 51 where modifiers.isEmpty:  // ⌫
                keys[command] = nil
                recording = nil
            default:
                // The Delete key types U+007F; menus know it as U+0008.
                let key = event.keyCode == 51 ? .delete : event.characters(byApplyingModifiers: [])?.first.map { KeyEquivalent($0) }
                let shortcut = key.map { KeyboardShortcut($0, modifiers: modifiers) }
                guard let shortcut, !modifiers.isDisjoint(with: [.command, .option, .control]),
                      !Self.reserved.contains(shortcut) else {
                    NSSound.beep()
                    return nil
                }
                keys[command] = shortcut
                recording = nil
            }
            return nil
        }
    }
}
