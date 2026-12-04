import SwiftUI

/// What the Downloads menu acts on: the rows selected in the list while it has the keyboard,
/// or the download in a Details window.
struct DownloadsTarget {
    var ids: Set<String>
    /// The list's view; nil in a Details window.
    var filter: Filter?
    /// Delete takes them off the list for good (from the trash, or with the trash turned off).
    var permanent = false
    /// Asks before deleting them, `true` with their files; nil in a Details window.
    var delete: ((Bool) -> Void)?
    /// Shows or hides Quick Look; nil in a Details window.
    var quickLook: (() -> Void)?
}

extension FocusedValues {
    @Entry var downloads: DownloadsTarget?
    /// The main window's sidebar, for ⌘1 to ⌘4.
    @Entry var sidebar: Binding<Filter?>?
}

/// Edit › Find…: the keyboard to the search field of the window in front. (`searchFocused` does
/// this from macOS 15.)
struct FindCommand: View {
    var body: some View {
        Divider()
        Button("Find…") {
            let field = NSApp.keyWindow?.toolbar?.items.lazy.compactMap { $0 as? NSSearchToolbarItem }.first
            field?.beginSearchInteraction()
        }
        .keyboardShortcut("f")
    }
}

/// The Downloads menu: the list's actions, on Finder's keys where Finder has one.
struct DownloadsMenu: View {
    @FocusedValue(\.downloads) private var target
    @Environment(\.openWindow) private var openWindow
    private var store = Store.shared

    var body: some View {
        let ids = Array(target?.ids ?? [])
        let items = ids.compactMap { store.items[$0] }
        let files = items.filter { status($0) == .completed }.map(\.fileURL)
        let trash = target?.filter == .trash
        let queue = if case .queue = target?.filter { true } else { false }
        Button("Resume") { store.invoke("start_items", ["ids": ids]) }
            .keyboardShortcut("r")
            .disabled(!items.contains { status($0).canResume && !$0.trashed })
        Button("Pause") { store.invoke("pause_items", ["ids": ids]) }
            .keyboardShortcut(".")
            .disabled(!items.contains { status($0).canPause })
        // ⌥: all of them.
        Button("Resume All") { store.invoke("resume_all") }
            .keyboardShortcut("r", modifiers: [.command, .option])
        Button("Pause All") { store.invoke("pause_all") }
            .keyboardShortcut(".", modifiers: [.command, .option])
        Divider()
        Button("Open") { files.forEach { NSWorkspace.shared.open($0) } }
            .keyboardShortcut(.downArrow)
            .disabled(files.isEmpty || trash)
        // Space too, in the list.
        Button("Quick Look") { target?.quickLook?() }
            .keyboardShortcut("y")
            .disabled(files.isEmpty || target?.quickLook == nil)
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(files) }
            .keyboardShortcut("r", modifiers: [.command, .shift])
            .disabled(files.isEmpty)
        Button("Details") { if let first = items.first { openWindow(id: "details", value: first.id) } }
            .keyboardShortcut("i", modifiers: [.command, .option])
            .disabled(items.isEmpty)
        Button("Properties…") {
            store.showMain()  // its sheet is on the main window
            store.editingItem = items.first
        }
        .keyboardShortcut("i")
        .disabled(items.isEmpty || trash)
        Divider()
        Button("Move Up") { store.invoke("move_in_queue", ["ids": ids, "delta": -1]) }
            .keyboardShortcut(.upArrow, modifiers: [.command, .option])
            .disabled(items.isEmpty || !queue)
        Button("Move Down") { store.invoke("move_in_queue", ["ids": ids, "delta": 1]) }
            .keyboardShortcut(.downArrow, modifiers: [.command, .option])
            .disabled(items.isEmpty || !queue)
        Divider()
        Button(trash ? "Delete from List…" : target?.permanent == true ? "Delete" : "Move to Trash") { target?.delete?(false) }
            .keyboardShortcut(.delete)
            .disabled(items.isEmpty || target?.delete == nil)
        Button("Delete with Files…") { target?.delete?(true) }
            .keyboardShortcut(.delete, modifiers: [.command, .option])
            .disabled(items.isEmpty || target?.delete == nil)
        // It doesn't ask, so only with the trash in view.
        Button("Empty Trash") { store.invoke("empty_trash") }
            .keyboardShortcut(.delete, modifiers: [.command, .shift])
            .disabled(!trash || !store.items.values.contains(where: \.trashed))
    }

    private func status(_ item: DownloadItem) -> Status {
        store.progress[item.id]?.status ?? item.status
    }
}

/// View menu: the sidebar's first places, as Mail has its mailboxes.
struct SidebarPlaces: View {
    @FocusedValue(\.sidebar) private var filter

    var body: some View {
        Group {
            Button("All Downloads") { filter?.wrappedValue = .all }.keyboardShortcut("1")
            Button("Unfinished") { filter?.wrappedValue = .unfinished }.keyboardShortcut("2")
            Button("Finished") { filter?.wrappedValue = .finished }.keyboardShortcut("3")
            Button("Trash") { filter?.wrappedValue = .trash }.keyboardShortcut("4")
        }
        .disabled(filter == nil)
        Divider()
    }
}
