#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."

version=$(plutil -extract CFBundleShortVersionString raw Tools/App.plist)
name="Volume-Control-$version"
case "${1:-}" in
  "") name="$name-local"; export SIGN_IDENTITY=- ;;
  --release)
    if [[ ${SIGN_IDENTITY:-} != "Developer ID Application: "* || -z ${NOTARY_PROFILE:-} ]]; then
      echo "Release builds require SIGN_IDENTITY (Developer ID Application) and NOTARY_PROFILE." >&2
      exit 2
    fi
    ;;
  *) echo "Usage: $0 [--release]" >&2; exit 2 ;;
esac
command -v uvx >/dev/null || { echo "Install uv to package a DMG. See docs/installation.md." >&2; exit 1; }

Tools/build-app.sh --universal
app=".build/universal/Volume Control.app"
lipo "$app/Contents/MacOS/Volume Control" -verify_arch arm64 x86_64
work=$(mktemp -d .build/packaging.XXXXXX)
trap 'rm -rf "$work"' EXIT
dmg="$work/$name.dmg"
swift Tools/InstallerBackground.swift "$work"
uvx dmgbuild==2.0.0 -s Tools/dmg-settings.py -D "app=$app" -D "work=$work" "Volume Control" "$dmg"
hdiutil verify "$dmg" -quiet

# Finder metadata can invalidate an otherwise valid signature during packaging.
(
  mount="$PWD/$work/volume"
  mkdir "$mount"
  hdiutil attach -quiet -readonly -nobrowse -mountpoint "$mount" "$dmg"
  trap 'hdiutil detach -quiet "$mount"' EXIT
  [[ $(readlink "$mount/Applications") == /Applications ]]
  codesign --verify --strict --all-architectures "$mount/Volume Control.app"
)

if [[ ${1:-} == --release ]]; then
  id=$(plutil -extract CFBundleIdentifier raw Tools/App.plist)
  codesign --sign "$SIGN_IDENTITY" --timestamp --identifier "$id.dmg" "$dmg"
  xcrun notarytool submit "$dmg" --keychain-profile "$NOTARY_PROFILE" --wait
  xcrun stapler staple "$dmg"
  xcrun stapler validate "$dmg"
  spctl --assess --type open --context context:primary-signature --verbose "$dmg"
else
  echo "Local preview only. This disk image is not notarized."
fi
mv "$dmg" ".build/$name.dmg"
(cd .build && shasum -a 256 "$name.dmg" > "$name.dmg.sha256")
printf '%s\n' "$PWD/.build/$name.dmg"
