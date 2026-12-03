import Sparkle
import SwiftUI

/// Sparkle: looks at the feed named in Info.plist, and downloads, verifies and installs a new
/// version. Made at launch, so the scheduled checks run.
@MainActor let updates = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)

/// "Check for Updates…" in the app menu.
struct CheckForUpdatesButton: View {
    @State private var canCheck = false

    var body: some View {
        Button("Check for Updates…") { updates.checkForUpdates(nil) }
            .disabled(!canCheck)
            .onReceive(updates.updater.publisher(for: \.canCheckForUpdates)) { canCheck = $0 }
    }
}

/// The switch in Settings › General.
struct AutomaticUpdatesToggle: View {
    @State private var on = updates.updater.automaticallyChecksForUpdates

    var body: some View {
        Toggle("Check for updates automatically", isOn: $on)
            .onChange(of: on) { updates.updater.automaticallyChecksForUpdates = on }
    }
}
