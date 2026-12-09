#!/bin/bash
# Inspect the exact packaged artifacts, not just the Xcode products.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
for edition in Public Company; do
  (
    dmg="$root/dist/JustSay-$edition.dmg"
    mount=$(mktemp -d "$root/build/check-$edition.XXXXXX")
    trap 'hdiutil detach "$mount" >/dev/null 2>&1 || true; rmdir "$mount" 2>/dev/null || true' EXIT
    hdiutil attach "$dmg" -readonly -nobrowse -mountpoint "$mount" >/dev/null
    file='JustSay!.app'
    expected=dev.justsay.public
    if [[ $edition == Company ]]; then file='JustSay! Company.app'; expected=dev.justsay.company; fi
    app="$mount/$file"
    plist="$app/Contents/Info.plist"
    exe="$app/Contents/MacOS/JustSay!"
    test -f "$app/Contents/Resources/whisper.cpp-LICENSE"
    test "$(readlink "$mount/Applications")" = /Applications
    test "$(/usr/libexec/PlistBuddy -c 'Print :CFBundleIdentifier' "$plist")" = "$expected"
    test "$(/usr/libexec/PlistBuddy -c 'Print :LSMinimumSystemVersion' "$plist")" = 13.0
    archs=$(lipo -archs "$exe")
    [[ "$archs" == 'arm64 x86_64' || "$archs" == 'x86_64 arm64' ]]
    for arch in arm64 x86_64; do
      build_info=$(vtool -arch "$arch" -show-build "$exe")
      minima=$(awk '$1 == "minos" { print $2 }' <<<"$build_info")
      test "$minima" = 13.0
    done
    codesign --verify --deep --strict "$app"
    endpoint=$(/usr/libexec/PlistBuddy -c 'Print :JustSayCompanyEndpoint' "$plist")
    if [[ $edition == Public ]]; then test -z "$endpoint"; fi
    # Report only the affected edition, never a possible credential value.
    if LC_ALL=C grep -aEq 'sk-ant-api[0-9]+-[A-Za-z0-9_-]{30,}|sk-proj-[A-Za-z0-9_-]{30,}' "$exe" "$plist"; then
      echo "$edition: possible hardcoded credential" >&2; exit 1
    fi
    echo "$edition: verified both architectures, macOS 13.0, bundle ID, resources, signature, and credential scan"
    shasum -a 256 "$dmg"
  )
done
