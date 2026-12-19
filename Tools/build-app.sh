#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
swift build -c release --product VolumeControl
app="$PWD/.build/Volume Control.app"
mkdir -p "$app/Contents/MacOS"
mkdir -p "$app/Contents/Resources" .build/AppIcon.iconset
cat Sources/VolumeControl/Mark.swift Tools/AppIcon.swift | swift - .build/AppIcon.iconset
iconutil -c icns .build/AppIcon.iconset -o "$app/Contents/Resources/AppIcon.icns"
cp Tools/App.plist "$app/Contents/Info.plist"
cp .build/release/VolumeControl "$app/Contents/MacOS/Volume Control"
codesign --force --sign "${SIGN_IDENTITY:--}" --timestamp=none "$app"
codesign --verify --strict "$app"
printf '%s\n' "$app"
