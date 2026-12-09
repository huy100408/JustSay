#!/bin/bash
# Permission-free regression tests. Optional: --integration downloads base.en (~148 MB).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
if [[ ! -d build/Whisper.xcframework ]]; then scripts/setup_whisper.sh; fi
ARCH="${ARCH:-$(uname -m)}"
swiftc -swift-version 6 -strict-concurrency=complete -parse-as-library \
  -target "$ARCH-apple-macos13.0" \
  -I build/Whisper.xcframework/macos-arm64_x86_64/Headers \
  -L build/Whisper.xcframework/macos-arm64_x86_64 -lWhisper \
  Tests/AudioCoreTests.swift JustSay/Core/Audio/*.swift JustSay/Core/Whisper/*.swift \
  -o "build/audio-core-tests-$ARCH"
if [[ "${1:-}" == --integration ]]; then
  "build/audio-core-tests-$ARCH" --integration "$ROOT/build/models" "$ROOT/build/whisper-src/samples/jfk.wav"
else
  "build/audio-core-tests-$ARCH"
fi
