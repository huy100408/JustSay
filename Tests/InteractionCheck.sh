#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
: "${TMPDIR:?TMPDIR must point to a writable scratch directory}"
OUT="$(mktemp -d "${TMPDIR%/}/justsay-interaction.XXXXXX")"
trap 'rm -rf "$OUT"' EXIT
ARCH="$(uname -m)"
COMMON=(-parse-as-library -swift-version 5 -target "${ARCH}-apple-macos13.0" -warnings-as-errors)
xcrun swiftc "${COMMON[@]}" "$ROOT/JustSay/Core/Hotkey/GlobalHotkeyManager.swift" "$ROOT/Tests/InteractionHotkeyTests.swift" -o "$OUT/hotkeys"
xcrun swiftc "${COMMON[@]}" "$ROOT/JustSay/Core/Hotkey/TextInjector.swift" "$ROOT/Tests/InteractionInjectionTests.swift" -o "$OUT/injection"
xcrun swiftc "${COMMON[@]}" "$ROOT/JustSay/UI/HUD/"*.swift "$ROOT/JustSay/Core/Localization/"*.swift "$ROOT/Tests/InteractionHUDTests.swift" -o "$OUT/hud"
"$OUT/hotkeys"
"$OUT/injection"
"$OUT/hud"
