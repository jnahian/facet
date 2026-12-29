import SwiftUI

/// What the rest of macOS hands to Facet (opened files and links, drops, copied links) and how
/// Facet shows itself there (appearance, menu bar item, Dock icon).
extension Store {
    private var mainIsOpen: Bool {
        NSApp.windows.contains { $0.isVisible && $0.identifier?.rawValue.hasPrefix("main") == true }
    }

    /// Lets `showMain` open the main window. The menu bar icon gives the action, and so does
    /// the window itself, as the icon may be hidden.
    func openMain(with openWindow: OpenWindowAction, _ dismissWindow: DismissWindowAction) {
        showDetails = {
            let before = NSApp.windows
            openWindow(id: "details", value: $0)
            // It opens by itself, maybe while the user is in another app (a download sent from
            // the browser): in front of that app too, without taking the keyboard.
            DispatchQueue.main.async {
                for window in NSApp.windows
                where window.identifier?.rawValue.hasPrefix("details") == true && !before.contains(window) {
                    window.orderFrontRegardless()
                }
            }
        }
        closeDetails = { id in
            // Facet quits with its last window when it does not stay in the menu bar: a window
            // that closes by itself is never that one.
            let stays = self.settings["general"]["closeToTray"].bool ?? true
            guard stays || NSApp.windows.count(where: { $0.isVisible && $0.canBecomeMain }) > 1 else { return }
            dismissWindow(id: "details", value: id)
        }
        showTools = {
            openWindow(id: "tools")
            NSApp.activate()
        }
        showMain = {
            openWindow(id: "main")
            NSApp.activate()
            // macOS may refuse to activate an app the user is not in (a download sent
            // from the browser): the window still comes to the front.
            DispatchQueue.main.async {
                NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?
                    .orderFrontRegardless()
            }
        }
    }

    /// "Start without the window": Facet waits in the menu bar. With the menu bar icon hidden the
    /// window is the only way back to Facet, so it opens; so it does when Facet quits with its
    /// last window, which closing this one would be. A .torrent file or a link Facet was started
    /// with has its sheet on this window, so it stays.
    func closeMainAtStart() {
        guard torrents.isEmpty, captures.isEmpty, videos.isEmpty, batches.isEmpty, models.isEmpty,
            let general = Core.now("settings")?["general"], general["startMinimized"].bool == true,
            general["hideTrayIcon"].bool != true, general["closeToTray"].bool != false
        else { return }
        NSApp.windows.first { $0.identifier?.rawValue.hasPrefix("main") == true }?.close()
    }

    /// "Show a download's window when it starts", as Prism does it: once for each time it starts,
    /// so a window the user closed stays closed, at most three at once, and none for a model's
    /// files, which have their own window. A finished or deleted download's window closes; one
    /// the user opened is the user's to close.
    func showDetailsWhenStarted(_ item: DownloadItem) {
        guard item.status.isActive else {
            if shownDetails.remove(item.id) != nil, item.status == .completed || item.trashed { closeDetails?(item.id) }
            return
        }
        let general = settings["general"]
        guard let showDetails, general["showProgressWindow"].bool == true, !shownDetails.contains(item.id),
            !openDetails.contains(item.id),
            item.queueId != "huggingface",
            !(general["progressWindowInBackgroundOnly"].bool == true && mainInView),
            openDetails.count < 3
        else { return }
        shownDetails.insert(item.id)
        // Counted from now on: many downloads start in one moment, before a window is on screen.
        openDetails.insert(item.id)
        showDetails(item.id)
    }

    /// The main window is open and not minimized: the list is on screen.
    var mainInView: Bool {
        NSApp.windows.contains { $0.isVisible && !$0.isMiniaturized && $0.identifier?.rawValue.hasPrefix("main") == true }
    }

    /// Starts addresses the way the New Download field does: one gets the Download File sheet,
    /// several a list to choose from.
    func open(_ text: String) {
        showMain()
        run {
            if text.split(whereSeparator: \.isWhitespace).count > 1 {
                try await Core.invoke("batch_from_text", ["text": text])
            } else {
                let info = try await Core.invoke("add_url", ["url": text], returning: CaptureInfo.self)
                // A video page and a torrent get a sheet of their own, which the core asks for.
                if info.kind != "video", info.kind != "torrent" { self.addCapture(info) }
            }
        }
    }

    /// Files and links opened with Facet or dropped on it: .torrent files and magnet links go
    /// to the Add Torrent sheet, other links to `open(_:)`; other files are not for Facet.
    func open(_ urls: [URL]) {
        let torrents = urls.filter { $0.isFileURL ? $0.pathExtension.lowercased() == "torrent" : $0.scheme == "magnet" }
        self.torrents += torrents.map { TorrentRequest(source: $0.isFileURL ? $0.path : $0.absoluteString) }
        let links = urls.filter { !$0.isFileURL && $0.scheme != "magnet" }.map(\.absoluteString)
        if !links.isEmpty {
            open(links.joined(separator: "\n"))
        } else if !torrents.isEmpty {
            showMain()
        }
    }

    /// Download links the core saw copied ("Watch the clipboard for links").
    func copied(_ urls: [String]) {
        if settings["clipboard"]["ask"].bool ?? true {
            open(urls.joined(separator: "\n"))
        } else {
            run {
                let added = try await Core.invoke("add_copied_links", ["urls": urls], returning: [DownloadItem].self)
                if added.isEmpty { return }
                self.notify("Added to the list", (added.prefix(3).map(\.fileName) + (added.count > 3 ? ["…"] : [])).joined(separator: "\n"))
            }
        }
    }

    /// Keeps the appearance and the Dock icon as the settings say, from now on.
    func followSettings() {
        withObservationTracking {
            NSApp.appearance = switch settings["appearance"]["theme"].string {
            case "light": NSAppearance(named: .aqua)
            case "dark": NSAppearance(named: .darkAqua)
            default: nil
            }
            syncDock(mainOpen: mainIsOpen)
        } onChange: {
            Task { @MainActor in self.followSettings() }
        }
    }

    /// "Remove finished downloads as soon as they finish": the core takes them off the list when
    /// asked, a few seconds after they finish, but for the ones a Download Complete window shows.
    func removeFinishedAtOnce() {
        Task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                guard settings["general"]["removeFinishedAtOnce"].bool == true else { continue }
                _ = try? await Core.invoke("remove_just_finished", ["shown": CompleteWindow.shown])
            }
        }
    }

    /// "Hide the Dock icon": no icon while Facet waits with its main window closed.
    func syncDock(mainOpen: Bool) {
        let hide = !mainOpen && settings["general"]["hideDockIcon"].bool ?? false
        let policy: NSApplication.ActivationPolicy = hide ? .accessory : .regular
        if NSApp.activationPolicy() != policy { NSApp.setActivationPolicy(policy) }
    }

    /// macOS 26 and later show a menu over another app's full screen only for an app without a
    /// Dock icon: while the menu bar icon's menu is open, Facet has none. Not while Facet is in
    /// front, which would take its menus away.
    func followMenuBarMenu() {
        guard #available(macOS 26, *) else { return }
        let center = NotificationCenter.default
        center.addObserver(forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                let fromMenuBar = NSApp.windows.contains { $0.level == .statusBar && $0.frame.contains(NSEvent.mouseLocation) }
                guard !NSApp.isActive, fromMenuBar else { return }
                NSApp.setActivationPolicy(.accessory)
            }
        }
        center.addObserver(forName: NSMenu.didEndTrackingNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                self.syncDock(mainOpen: self.mainIsOpen)
            }
        }
    }

    /// Whether the menu bar item is there. Dragging it out of the menu bar hides it too.
    var menuBarItem: Binding<Bool> {
        Binding {
            !(self.settings["general"]["hideTrayIcon"].bool ?? false)
        } set: { shown in
            // The menu bar item sets this on every update, not only when it changes: saving each
            // time redraws it, which sets it again, and Facet never rests.
            guard shown != self.menuBarItem.wrappedValue else { return }
            self.set("general", "hideTrayIcon", !shown)
            // The menu that opened the window is gone: Facet is not left with nothing to click.
            if !shown, !self.mainIsOpen { self.showMain() }
        }
    }
}

extension View {
    /// For the main window: it takes dropped links, text and .torrent files, and the Dock icon
    /// is there while it is open.
    func systemIntegration() -> some View { modifier(MainWindowIntegration()) }
}

private struct MainWindowIntegration: ViewModifier {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    private var store = Store.shared

    func body(content: Content) -> some View {
        content
            .onDrop(of: [.fileURL, .url, .plainText], isTargeted: nil) { _ in
                let dragged = NSPasteboard(name: .drag)
                if let urls = dragged.readObjects(forClasses: [NSURL.self]) as? [URL], !urls.isEmpty {
                    store.open(urls)
                } else if let text = dragged.string(forType: .string) {
                    store.open(text)
                } else {
                    return false
                }
                return true
            }
            .onAppear {
                store.openMain(with: openWindow, dismissWindow)
                store.syncDock(mainOpen: true)
            }
            .onDisappear { store.syncDock(mainOpen: false) }
    }
}

/// The settings of this file, for the General tab.
struct SystemSettings: View {
    private var store = Store.shared

    var body: some View {
        Section {
            Picker("Appearance", selection: store.string("appearance", "theme")) {
                Text("Same as the system").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            Toggle(isOn: Binding { !store.menuBarItem.wrappedValue } set: { store.menuBarItem.wrappedValue = !$0 }) {
                Text("Hide the menu bar icon")
                Text("Open Facet again to get its window back")
            }
            Toggle(isOn: store.bool("general", "hideDockIcon")) {
                Text("Hide the Dock icon")
                Text("While Facet waits with its window closed. The icon is back while the window is open")
            }
        }
        Section("Clipboard") {
            Toggle("Watch the clipboard for links", isOn: store.bool("clipboard", "monitor"))
            Toggle(isOn: store.bool("clipboard", "ask")) {
                Text("Ask before adding copied links")
                Text("Off: copied links go straight into the list, to start whenever you want")
            }
        }
    }
}
