import SwiftUI
import UniformTypeIdentifiers
import UserNotifications

@main
struct FacetApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private var store = Store.shared

    var body: some Scene {
        Window("Facet", id: "main") {
            MainView().systemIntegration()
        }
        .defaultSize(width: 1000, height: 600)
        .shortcut(.mainWindow)
        .commands {
            CommandGroup(after: .appInfo) {
                CheckForUpdatesButton()
                SetUpExtensionButton()
            }
            CommandGroup(replacing: .newItem) {
                Button("New Download…") {
                    store.showMain()
                    store.showAddURL = true
                }
                .shortcut(.newDownload)
                Button("Open Torrent File…") {
                    let panel = NSOpenPanel()
                    panel.allowedContentTypes = [UTType(filenameExtension: "torrent") ?? .data]
                    guard panel.runModal() == .OK, let path = panel.url?.path else { return }
                    store.showMain()
                    store.torrents.append(TorrentRequest(source: path))
                }
                .shortcut(.openTorrent)
                Button("Download a Model from Hugging Face…") {
                    store.showMain()
                    store.models.append(ModelRequest(source: ""))
                }
                Button("New Queue…") {
                    store.showMain()
                    store.editingQueue = Queue()
                }
                ToolsCommands()
                Button("Site Grabber…") {
                    store.showMain()
                    store.grabber = GrabberRequest()
                }
            }
            CommandGroup(after: .pasteboard) { FindCommand() }
            CommandMenu("Downloads") { DownloadsMenu() }
            CommandGroup(before: .sidebar) { SidebarPlaces() }
            SidebarCommands()
            CommandGroup(before: .windowArrangement) {
                Button("Mini Window") { MiniWindow.toggle() }
                    .shortcut(.miniWindow)
                Button("Drop Zone") { DropzoneWindow.toggle() }
                    .shortcut(.dropZone)
            }
        }
        WindowGroup("Download Details", id: "details", for: String.self) { $id in
            if let id { DetailsView(id: id) }
        }
        .defaultSize(width: 640, height: 600)
        .handlesExternalEvents(matching: [])  // an opened .torrent or magnet link is not for this window
        // The system lists it in the Window menu.
        Window("Statistics", id: "statistics") {
            StatisticsView().glassButtons()
        }
        .defaultSize(width: 520, height: 700)
        .shortcut(.statistics)
        Window("Tools", id: "tools") {
            ToolsView().glassButtons()
        }
        .defaultSize(width: 620, height: 600)
        .shortcut(.tools)
        Window("Browser Extension", id: "extension") {
            ExtensionSetupView().glassButtons()
        }
        .defaultSize(width: 520, height: 580)
        Settings {
            SettingsView().glassButtons()
        }
        MenuBarExtra(isInserted: store.menuBarItem) {
            MenuBarMenu()
        } label: {
            MenuBarLabel()
        }
    }
}

private func menuBarIcon(_ name: String) -> NSImage {
    let image = Bundle.main.image(forResource: name) ?? NSImage()
    image.size = NSSize(width: 18, height: 18)
    image.isTemplate = true
    return image
}

/// The menu bar icon. It is there for as long as Facet runs, so it is also what opens the main
/// window for the store (a download from the browser arrives with the window closed).
private struct MenuBarLabel: View {
    @Environment(\.openWindow) private var openWindow
    @Environment(\.dismissWindow) private var dismissWindow
    private var store = Store.shared

    var body: some View {
        Image(nsImage: menuBarIcon(store.isDownloading ? "menubar-downloading" : "menubar-idle"))
            .onAppear { store.openMain(with: openWindow, dismissWindow) }
    }
}

private struct MenuBarMenu: View {
    private var store = Store.shared

    var body: some View {
        Button("Open Facet") { store.showMain() }.shortcut(.mainWindow)
        Button("New Download…") {
            store.showMain()
            store.showAddURL = true
        }
        .shortcut(.newDownload)
        Divider()
        Button("Resume All") { store.invoke("resume_all") }.shortcut(.resumeAll)
        Button("Pause All") { store.invoke("pause_all") }.shortcut(.pauseAll)
        WhenDoneMenu()
        Divider()
        Button("Quit Facet") { NSApp.terminate(nil) }.keyboardShortcut("q")
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self
        Store.shared.start()
        Store.shared.closeMainAtStart()
        Store.shared.followSettings()
        Store.shared.followMenuBarMenu()
        Store.shared.removeFinishedAtOnce()
        _ = updates
    }

    // A .torrent file or a magnet link opened with Facet.
    func application(_ application: NSApplication, open urls: [URL]) {
        Store.shared.open(urls)
    }

    // Facet started again, or its Dock icon clicked: the way back with the menu bar icon hidden.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        if !hasVisibleWindows { Store.shared.showMain() }
        return true
    }

    // Downloads go on with the window closed, unless "Keep running in the menu bar" is off.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        !(Store.shared.settings["general"]["closeToTray"].bool ?? true)
    }

    func applicationWillTerminate(_ notification: Notification) {
        prism_shutdown()
    }

    // Notifications show with Facet in front too.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}

extension View {
    /// Liquid Glass buttons on macOS 26 and later; before that, the system's own.
    @ViewBuilder func glassButtons() -> some View {
        if #available(macOS 26, *) { buttonStyle(.glass).buttonBorderShape(.capsule) } else { self }
    }

    /// The same for the button Return presses.
    @ViewBuilder func prominentGlassButton() -> some View {
        if #available(macOS 26, *) { buttonStyle(.glassProminent).buttonBorderShape(.capsule) } else { self }
    }
}
