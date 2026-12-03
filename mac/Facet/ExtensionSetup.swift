import SwiftUI

/// "Set Up Browser Extension…" in the app menu.
struct SetUpExtensionButton: View {
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        Button("Set Up Browser Extension…") { openWindow(id: "extension") }
    }
}

/// How to add Facet's extension, which ships inside the app (Resources/Extension): a browser
/// takes an extension from outside its store only by hand.
struct ExtensionSetupView: View {
    var body: some View {
        Form {
            Section("Chrome, Edge, Brave, Opera, Vivaldi") {
                Text("1. Open **chrome://extensions** in the browser and turn on **Developer mode**.")
                Text("2. Drag the **chromium** folder onto that page, or choose **Load unpacked** and pick it.")
                Button("Show the Folder in Finder") { reveal("chromium") }
            }
            Section("Firefox") {
                Text("1. Open **about:debugging#/runtime/this-firefox**.")
                Text("2. Choose **Load Temporary Add-on…** and pick **manifest.json** in the **firefox** folder.")
                Text("Firefox keeps an add-on that Mozilla has not signed only until it quits.")
                    .foregroundStyle(.secondary)
                Button("Show the Folder in Finder") { reveal("firefox") }
            }
            Section {
                Text("Facet updates the extension with itself: reload it on the browser's extensions page after an update. Prism's extension works with Facet too; use one of the two.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .textSelection(.enabled)
    }

    private func reveal(_ browser: String) {
        guard let folder = Bundle.main.resourceURL?.appendingPathComponent("Extension/\(browser)") else { return }
        NSWorkspace.shared.selectFile(folder.path, inFileViewerRootedAtPath: "")
    }
}
