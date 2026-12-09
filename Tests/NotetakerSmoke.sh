#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
# No permissions, microphone access, network downloads, or private config reads.
out="${TMPDIR:?TMPDIR must point to the Hermes scratch directory}/justsay-notetaker-tests"
mkdir -p "$out"
arch="${NOTETAKER_TEST_ARCH:-$(uname -m)}"
flags=(-swift-version 5 -target "$arch-apple-macos13.0" -parse-as-library)
core=(JustSay/Core/Notetaker/LiveNotetakerCore.swift JustSay/Core/Notetaker/LiveSpeechWindows.swift)
swiftc "${flags[@]}" "${core[@]}" Tests/NotetakerCoreTests.swift -o "$out/core-$arch"
"$out/core-$arch"
headers=build/Whisper.xcframework/macos-arm64_x86_64/Headers
library=build/Whisper.xcframework/macos-arm64_x86_64/libwhisper.a
sources=(JustSay/Core/Audio/AudioPCM.swift JustSay/Core/Whisper/WhisperBridge.swift JustSay/Core/Whisper/VietnameseTextNormalizer.swift JustSay/Core/Notetaker/*.swift)
link=(-I "$headers" "$library" -framework Accelerate -framework Metal -framework MetalKit -lc++)
swiftc "${flags[@]}" "${sources[@]}" Tests/NotetakerEngineTests.swift "${link[@]}" -o "$out/engine-$arch"
"$out/engine-$arch"
if [[ $# -eq 2 ]]; then
    swiftc "${flags[@]}" "${sources[@]}" Tests/NotetakerFixtureTests.swift "${link[@]}" -o "$out/fixture-$arch"
    "$out/fixture-$arch" "$1" "$2"
fi
