#!/bin/sh
# Builds Facet's release, signs it for Sparkle and publishes it on GitHub, where the app's
# updater finds it. Needs xcodegen, gh and the Sparkle key in the Keychain (account "facet").
# Usage: scripts/release-mac.sh 1.0.0-beta
set -eu
version=$1
cd "$(dirname "$0")/../mac"
xcodegen
# Sparkle compares the build number: the count of commits only grows.
xcodebuild -project Facet.xcodeproj -scheme Facet -configuration Release -derivedDataPath build \
  MARKETING_VERSION="$version" CURRENT_PROJECT_VERSION="$(git rev-list --count HEAD)" build
out=build/release
rm -rf "$out"
mkdir -p "$out"
ditto -c -k --keepParent build/Build/Products/Release/Facet.app "$out/Facet-$version.zip"
build/SourcePackages/artifacts/sparkle/Sparkle/bin/generate_appcast --account facet \
  --download-url-prefix "https://github.com/jnahian/facet/releases/download/v$version/" "$out"
[ "${2-}" = "--dry-run" ] && exit
gh release create "v$version" "$out/Facet-$version.zip" "$out/appcast.xml" \
  --repo jnahian/facet --title "Facet $version" --generate-notes
