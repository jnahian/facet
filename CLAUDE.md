# CLAUDE.md

Facet is a native macOS download manager: a SwiftUI app over the Rust engine of
[Prism Download Manager](https://github.com/FortoGraphy/prism-download-manager). This repo is a
fork of Prism. macOS 14 or later, Apple Silicon only.

## Fork rules

- `origin` is `jnahian/facet`; `upstream` is Prism. Prism's releases are merged in, so keep
  Prism's files close to upstream: small diffs, no renames, no reformatting.
- Shared code keeps Prism's names (`prism-core`, `prismMark`, `PRISM_*`, the `Prism` in strings).
  The extension's build turns "Prism" into "Facet" in the strings and HTML (`extension/build.mjs`);
  do not rename in the source.
- Facet's own code is `mac/`, `crates/prism-ffi`, `scripts/release-mac.sh` and the Facet parts of
  `extension/` (its build, its look). `app/` (Tauri and React) is Prism's and is not shipped by
  Facet: leave it alone unless asked. It stays because the app bundles `app/public/sounds`, and
  `packaging/` stays because the workspace build checks the files `tauri.conf.json` names there.
- Facet removed Prism's `site/`, `marketing/`, `design/`, `fuzz/` and most of `docs/` (it keeps
  `docs/screenshots/facet/` and `docs/guide/browser-extension.md`). A Prism merge brings them back:
  changed files as modify/delete conflicts, new files without a word. Before committing a merge,
  delete what came back:
  `git rm -r -q --ignore-unmatch site marketing design fuzz && git ls-files docs | grep -vE '^docs/(screenshots/facet/|guide/browser-extension\.md$)' | xargs git rm -q`
- `BUILD.md`, `CONTRIBUTING.md` and `ARCHITECTURE.md` are Prism's and describe Windows, Linux and
  the Tauri app. For Facet, `README.md` is the guide.
- `gh` picks the upstream repo by default here: pass `--repo jnahian/facet`.

## Layout

```text
mac/Facet/                the app (SwiftUI); mac/project.yml is the Xcode project, as XcodeGen reads it
crates/prism-ffi          the bridge: the app sends JSON commands to the core and gets events back
crates/prism-core         app logic: manager, SQLite, queues, scheduler, grabber, browser IPC
crates/prism-engine       download engine: segmented HTTP/FTP, HLS/DASH, resume, speed limiter
crates/prism-video        yt-dlp and ffmpeg
crates/prism-torrent      BitTorrent and magnet links
crates/prism-native-host  browser to app bridge (native messaging), browser registration
crates/prism-testserver   local HTTP server for engine tests
extension/                browser extension, one TypeScript source for Chromium and Firefox
```

`mac/Facet.xcodeproj`, `mac/build`, `target` and `extension/build` are generated and ignored.

Settings that are Facet's own (the keyboard shortcuts, the Tools preset) go in `UserDefaults`: the
core's settings drop keys they don't know.

## Build and run

```bash
cd mac && xcodegen
xcodebuild -project Facet.xcodeproj -scheme Facet -configuration Debug -derivedDataPath build build
open build/Build/Products/Debug/Facet.app
```

The Xcode build runs `cargo build --release -p prism-ffi -p prism-native-host` itself. A Debug
build keeps its data in `~/Library/Application Support/Facet-Dev` and does not register with the
browsers. A Release build shares `~/Library/Application Support/Prism` with Prism.

Releases: `scripts/release-mac.sh <version>` builds, signs for Sparkle and publishes on GitHub.
Add `--dry-run` to stop before publishing. Never run it without `--dry-run` unless asked.

## Tests

```bash
cargo test --workspace --exclude prism-app
cargo clippy --workspace --all-targets -- -D warnings

cd extension
npm run typecheck && npm test      # vitest
npm run build                      # build/chromium, build/firefox and their zips
npm run e2e                        # real Chromium, real native host, mock app
npm run e2e:video-overlay          # the button over videos; needs no native host
```

The e2e tests need `npm run build`, `cargo build -p prism-native-host --release` and
`npx playwright install chromium` first. `npm run e2e` saves popup and video-button screenshots in
`extension/e2e/artifacts/`. The Swift app has no tests: build it and look.

## Extension

- Details, the protocol with the app and the test setup are in `extension/README.md`.
- The look is Liquid Glass, to match the app: tokens in `src/shared/ui.css`, the popup in
  `src/popup/`, the options page in `src/options/`, the button over videos in
  `src/content/styles.ts` (a shadow root, always dark so that it reads over any video).
- The e2e tests find things by id, `data-act` and class (`#conn`, `#fix`, `#media-count`, `.media`,
  `.pill`, `.item`): keep those when changing markup.
- After a UI change, look at it in light and dark.

## Commits

Facet's commits are titled `Facet: <what it now does>`, as in `git log`, with a short body that
says why. Prism's own commits are `Prism <version>`.
