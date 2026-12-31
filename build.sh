#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
root="${1:-$PWD/build}"
mkdir -p "$root"
cache="${SWIFT_MODULE_CACHE:-$root/modules}"
flags=(-swift-version 5 -target arm64-apple-macosx14.0 -module-cache-path "$cache" -warnings-as-errors)
name="Mandoo Chat"
if [[ "${2:-}" == "--check" ]]; then
  name=MandooChecks
  flags+=(-D CHECK Tests.swift TypingChecks.swift LatencyChecks.swift LinkChecks.swift)
else
  flags+=(-O -whole-module-optimization)
fi
bundle="$root/$name.app/Contents"
mkdir -p "$bundle"/{MacOS,Resources}
cp Info.plist "$bundle/Info.plist"
if [[ "$name" == MandooChecks ]]; then
  /usr/libexec/PlistBuddy -c 'Set :CFBundleIdentifier local.personal.MandooChat.Tests' "$bundle/Info.plist"
fi
cp Composer.js ChatMode.js "$bundle/Resources/"
mkdir -p "$bundle/Resources/Logos"
# Service artwork is optional. SF Symbols are available on a clean checkout.
for mark in chatgpt grok gemini claude codex gena; do
  if [[ -f "Logos/$mark.png" ]]; then
    cp "Logos/$mark.png" "$bundle/Resources/Logos/"
  fi
done
/usr/bin/xcrun swiftc "${flags[@]}" main.swift Service.swift Website.swift SitePicker.swift WebPane.swift ExternalLinks.swift UI.swift InputTiming.swift BackgroundDrag.swift BottomBar.swift HotKey.swift TabOrder.swift TabDrag.swift -o "$bundle/MacOS/MandooChat"
if [[ "$name" == "Mandoo Chat" ]]; then
  /usr/bin/swift -module-cache-path "$cache" Icon.swift "$bundle/Resources/MandooChat.icns"
fi
/usr/bin/plutil -lint "$bundle/Info.plist"
/usr/bin/codesign -f -s - --timestamp=none --options runtime "$root/$name.app"
/usr/bin/codesign --verify --strict --deep "$root/$name.app"
