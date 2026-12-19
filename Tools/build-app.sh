#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
build=(swift build -c release)
out="$PWD/.build"
case "${1:-}" in
  --universal)
    out="$out/universal"
    build+=(--arch arm64 --arch x86_64 --scratch-path "$out")
    ;;
  "") ;;
  *) echo "Usage: $0 [--universal]" >&2; exit 2 ;;
esac
"${build[@]}" --product VolumeControl
bin=$("${build[@]}" --show-bin-path)

app="$out/Volume Control.app"
icons="$out/AppIcon.iconset"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources" "$icons"
cat Tools/Mark.swift Tools/AppIcon.swift | swift - "$icons"
iconutil -c icns "$icons" -o "$app/Contents/Resources/AppIcon.icns"
cp Tools/App.plist "$app/Contents/Info.plist"
cp LICENSE "$app/Contents/Resources/LICENSE"
cp "$bin/VolumeControl" "$app/Contents/MacOS/Volume Control"

identity=${SIGN_IDENTITY:--}
options=(--timestamp=none)
if [[ "$identity" == "Developer ID Application: "* ]]; then
  options=(--options runtime --timestamp)
fi
codesign --force --sign "$identity" "${options[@]}" "$app"
codesign --verify --strict --all-architectures "$app"
printf '%s\n' "$app"
