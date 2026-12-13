#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

xcrun swift-format lint --strict --recursive Package.swift Sources Tests scripts/Icon.swift
plutil -lint Resources/Info.plist Resources/*.lproj/*.strings
swift build -c release -Xswiftc -warnings-as-errors
bin="$(swift build -c release --show-bin-path)"
mkdir -p dist
staging="$(mktemp -d "$PWD/dist/build.XXXXXX")"
trap 'rm -rf "$staging"' EXIT
app="$staging/Cadence.app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$staging/Cadence.iconset"
cp "$bin/Cadence" "$bin/CadenceAudio" "$app/Contents/MacOS/"
cp -R "$bin/YouTubeKit_YouTubeKit.bundle" "$app/Contents/Resources/"
codesign --force --sign - "$app/Contents/MacOS/CadenceAudio"
cp Resources/Info.plist "$app/Contents/"
cp -R Resources/*.lproj Resources/Licenses "$app/Contents/Resources/"
xcrun swift -warnings-as-errors scripts/Icon.swift "$staging/Cadence.iconset"
iconutil -c icns "$staging/Cadence.iconset" -o "$app/Contents/Resources/Cadence.icns"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
if [[ -e dist/Cadence.app ]]; then
  mv dist/Cadence.app "$staging/previous.app"
fi
mv "$app" dist/
printf '%s\n' "$PWD/dist/Cadence.app"
