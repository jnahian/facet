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
        .shortcut(.find)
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
            .shortcut(.resume)
            .disabled(!items.contains { status($0).canResume && !$0.trashed })
        Button("Pause") { store.invoke("pause_items", ["ids": ids]) }
            .shortcut(.pause)
            .disabled(!items.contains { status($0).canPause })
        // ⌥: all of them.
        Button("Resume All") { store.invoke("resume_all") }
            .shortcut(.resumeAll)
        Button("Pause All") { store.invoke("pause_all") }
            .shortcut(.pauseAll)
        Divider()
        Button("Open") { files.forEach { NSWorkspace.shared.open($0) } }
            .shortcut(.open)
            .disabled(files.isEmpty || trash)
        // Space too, in the list.
        Button("Quick Look") { target?.quickLook?() }
            .shortcut(.quickLook)
            .disabled(files.isEmpty || target?.quickLook == nil)
        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(files) }
            .shortcut(.showInFinder)
            .disabled(files.isEmpty)
        Button("Details") { if let first = items.first { openWindow(id: "details", value: first.id) } }
            .shortcut(.details)
            .disabled(items.isEmpty)
        Button("Properties…") {
            store.showMain()  // its sheet is on the main window
            store.editingItem = items.first
        }
        .shortcut(.properties)
        .disabled(items.isEmpty || trash)
        Divider()
        Button("Move Up") { store.invoke("move_in_queue", ["ids": ids, "delta": -1]) }
            .shortcut(.moveUp)
            .disabled(items.isEmpty || !queue)
        Button("Move Down") { store.invoke("move_in_queue", ["ids": ids, "delta": 1]) }
            .shortcut(.moveDown)
            .disabled(items.isEmpty || !queue)
        Divider()
        Button(trash ? "Delete from List…" : target?.permanent == true ? "Delete" : "Move to Trash") { target?.delete?(false) }
            .shortcut(.moveToTrash)
            .disabled(items.isEmpty || target?.delete == nil)
        Button("Delete with Files…") { target?.delete?(true) }
            .shortcut(.deleteWithFiles)
            .disabled(items.isEmpty || target?.delete == nil)
        // It doesn't ask, so only with the trash in view.
        Button("Empty Trash") { store.invoke("empty_trash") }
            .shortcut(.emptyTrash)
            .disabled(!trash || !store.items.values.contains(where: \.trashed))
        Divider()
        WhenDoneMenu()
    }

    private func status(_ item: DownloadItem) -> Status {
        store.progress[item.id]?.status ?? item.status
    }
}

/// "When Downloads Finish": once, after the downloads that run and wait now. Facet starts without it.
struct WhenDoneMenu: View {
    private var store = Store.shared

    var body: some View {
        Picker("When Downloads Finish", selection: Binding { store.whenDone } set: { action in
            store.run {
                try await Core.invoke("set_when_done", ["action": ["type": action]])
                // The core says so in an event too; a menu left open shows it at once.
                store.whenDone = action
            }
        }) {
            Text("Do Nothing").tag("none")
            Divider()
            Text("Sleep").tag("sleep")
            Text("Shut Down").tag("shutdown")
            Text("Quit Facet").tag("exit")
        }
    }
}

/// View menu: the sidebar's first places, as Mail has its mailboxes.
struct SidebarPlaces: View {
    @FocusedValue(\.sidebar) private var filter

    var body: some View {
        Group {
            Button("All Downloads") { filter?.wrappedValue = .all }.shortcut(.allDownloads)
            Button("Unfinished") { filter?.wrappedValue = .unfinished }.shortcut(.unfinished)
            Button("Finished") { filter?.wrappedValue = .finished }.shortcut(.finished)
            Button("Trash") { filter?.wrappedValue = .trash }.shortcut(.trash)
        }
        .disabled(filter == nil)
        Divider()
    }
}
