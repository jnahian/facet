#!/bin/sh
# Renders Facet's icons into mac/Facet: `sh icon/make.sh` from mac/.
set -e
out=$(mktemp -d)
swift icon/make.swift "$out"
set=$out/Facet.iconset
mkdir "$set"
for s in 16 32 128 256 512; do
  sips -z $s $s "$out/app.png" --out "$set/icon_${s}x${s}.png" >/dev/null
  sips -z $((s * 2)) $((s * 2)) "$out/app.png" --out "$set/icon_${s}x${s}@2x.png" >/dev/null
done
iconutil -c icns "$set" -o Facet/Facet.icns
cp "$out"/menubar-*.png Facet/
cp "$out/app.png" icon/preview.png
rm -r "$out"
