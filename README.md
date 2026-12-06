<p align="center">
  <img src="assets/facet-icon-256.png" width="120" alt="Facet">
</p>

<h1 align="center">Facet</h1>

<p align="center">
  A native macOS download manager: a SwiftUI app over the Rust engine of
  <a href="https://github.com/FortoGraphy/prism-download-manager">Prism Download Manager</a>.
</p>

<p align="center">
  <a href="https://github.com/jnahian/facet/releases/latest"><b>Download</b></a> ·
  <a href="#build-from-source">Build from source</a> ·
  <a href="LICENSE">MIT License</a>
</p>

---

Facet splits each download into up to 32 parallel connections, resumes after a crash, sleep or a
lost connection, and takes over downloads from your browser. It is Prism's download engine with
a Mac interface in place of Prism's Tauri and React one: native windows, sheets, menus, a menu
bar item and Liquid Glass buttons on macOS 26.

Free, open source, no ads, no accounts, no telemetry.

**Requires** macOS 14 or later on Apple Silicon.

## What it does

| | |
|---|---|
| **Fast downloads** | Up to 32 connections per file over HTTP(S) and FTP, with resume that checks the file on the server hasn't changed. |
| **Video and music** | YouTube and the [other sites yt-dlp supports](https://github.com/yt-dlp/yt-dlp/blob/master/supportedsites.md): pick a quality, or the audio only, with subtitles and SponsorBlock. HLS and DASH streams too. |
| **Torrents** | `.torrent` files and magnet links open in Facet; choose which files to fetch. |
| **AI models** | Download a model from [Hugging Face](https://huggingface.co) by name, link or search, with a file picker and an access token for gated models. |
| **Browser** | Facet's extension for Chrome, Edge, Brave, Opera, Vivaldi and Firefox hands downloads to Facet, and puts a Download button over videos. There is no Safari extension. |
| **Several at once** | Paste several addresses, or a range such as `photo-[001-120].jpg`, and choose from the list. The site grabber crawls a page and lists the files it finds. |
| **Queues** | Queues with schedules and limits, categories with their own folders, and a trash for the list. |
| **Tools** | Convert pictures, music and videos, make them fit under a size limit, or pack files into a ZIP. |
| **Small windows** | A download-finished panel, a mini window with the downloads in progress, and a drop zone to drag links onto. |
| **Keyboard** | Keys for every command, Finder's where Finder has the same one, and Space for Quick Look. Change them in *Settings › Shortcuts*. |
| **The rest** | Download details with a live file map, statistics, a clipboard watcher for copied links, light and dark appearance, and updates through [Sparkle](https://sparkle-project.org). |

Facet's interface is in English only.

## Screenshots

<p align="center">
  <img src="docs/screenshots/facet/main.png" width="820" alt="Facet's main window with a download in progress">
</p>

| | |
|---|---|
| ![Download File sheet](docs/screenshots/facet/download-file.png) | ![Download details](docs/screenshots/facet/details.png) |
| **Download File**: name, folder and category before it starts | **Details**: every connection, the file map and the speed |
| ![Video sheet](docs/screenshots/facet/video.png) | ![Model sheet](docs/screenshots/facet/model.png) |
| **Video**: MP4 in the quality you pick, or the MP3 only | **AI models**: one version of a model from Hugging Face |

<p align="center">
  <img src="docs/screenshots/facet/complete.png" width="500" alt="The Download Complete panel">
</p>

## Keyboard shortcuts

| Menu | Keys |
|---|---|
| **File** | ⌘N new download · ⌘O open a torrent file |
| **Edit** | ⌘F find |
| **Downloads** | ⌘R resume · ⌘. pause · ⌥⌘R resume all · ⌥⌘. pause all · ⌘↓ open · Space or ⌘Y Quick Look · ⇧⌘R show in Finder · ⌥⌘I details · ⌘I properties · ⌥⌘↑ ⌥⌘↓ move up and down · ⌘⌫ move to trash · ⌥⌘⌫ delete with files · ⇧⌘⌫ empty trash |
| **View** | ⌘1 all downloads · ⌘2 unfinished · ⌘3 finished · ⌘4 trash |
| **Window** | ⌘0 Facet · ⇧⌘M mini window · ⇧⌘D drop zone · ⇧⌘S statistics · ⇧⌘T tools |

The Downloads keys act on the selected downloads while the list has the keyboard, so typing in the
search field or a sheet keeps its own keys. The menu bar icon's menu shows its keys too. Every key
here but Space can be changed or removed in *Settings › Shortcuts*, and *Restore Defaults* brings
these back.

## Download

Get `Facet-<version>.dmg` from the **[latest release](https://github.com/jnahian/facet/releases/latest)**,
open it and drag Facet onto Applications.

> **First start:** Facet is not signed with an Apple Developer ID, so macOS refuses to open it
> at first. Run `xattr -dr com.apple.quarantine /Applications/Facet.app` once, or use
> *System Settings → Privacy & Security → Open Anyway*.

After that Facet keeps itself up to date: **Facet → Check for Updates…**, or automatically if
you allow it. Every update is checked against Facet's signing key before it is installed.

## Browser extension

Facet has its own build of Prism's extension, **Facet Download Manager**, inside the app. It is not
in the browser stores yet, so it is added by hand: **Facet → Set Up Browser Extension…** shows the
folder and the steps for Chrome, Edge, Brave, Opera, Vivaldi and Firefox. Facet updates the
extension with itself.

The extension looks like the app: its popup, its options page and the Download button over videos
are Liquid Glass capsules in system blue, in light and dark. The popup lists the media on the page,
each with a download button, and sends all of a page's links, images or videos to Facet.

Prism's own extension works with Facet too:
**[Prism Download Manager in the Chrome Web Store](https://chromewebstore.google.com/detail/prism-download-manager/mmcdeiglkbfbicdjboocmhehodogilfl)**.
Use one of the two, not both: each would catch the same download.

Facet registers itself with the browsers each time it starts. Troubleshooting:
[browser extension guide](docs/guide/browser-extension.md) (written for Prism; the steps are the
same).

Facet and Prism share the data folder (`~/Library/Application Support/Prism`), so run one of them,
not both.

## Build from source

You need Xcode 16 or later, Rust (stable) and [XcodeGen](https://github.com/yonaskolb/XcodeGen):

```bash
brew install xcodegen rustup && rustup default stable

git clone https://github.com/jnahian/facet
cd facet/mac
xcodegen
xcodebuild -project Facet.xcodeproj -scheme Facet -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/Facet.app
```

The build runs `cargo` itself. A Debug build keeps its downloads apart from the real ones, in
`~/Library/Application Support/Facet-Dev`, and does not register with the browsers.

To publish a release (needs `gh` and the Sparkle signing key in the Keychain):

```bash
scripts/release-mac.sh 1.0.0-beta
```

### Layout

```text
mac/Facet/                the macOS app (SwiftUI)
mac/project.yml           the Xcode project, as XcodeGen reads it
crates/prism-ffi          the bridge: the app calls the core with JSON commands and gets events back
crates/prism-core         app logic: manager, SQLite, queues, scheduler, grabber, browser IPC
crates/prism-engine       download engine: segmented HTTP/FTP, HLS/DASH, resume, speed limiter
crates/prism-video        yt-dlp / ffmpeg management, quality choices, muxing
crates/prism-torrent      BitTorrent / magnet
crates/prism-native-host  browser ↔ app bridge (native messaging) and browser registration
extension/               the browser extension: Prism's source, built as Facet Download Manager
app/, site/               Prism's Tauri app and website, kept from upstream
```

How the engine works: [ARCHITECTURE.md](ARCHITECTURE.md). Building and testing the extension:
[extension/README.md](extension/README.md).

## Facet and Prism

Facet is a fork of [Prism Download Manager](https://github.com/FortoGraphy/prism-download-manager)
by FortoGraphy. The download engine, the core and the browser extension are Prism's; Facet adds
the bridge crate and the Mac app. For Windows, Linux or Intel Macs, use Prism.

## License

[MIT](LICENSE), as Prism. Bundled and downloaded components keep their own licenses: see
[THIRD_PARTY.md](THIRD_PARTY.md).
