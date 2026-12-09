#!/bin/bash
# No microphone permission or paid API. Optional --integration fetches ~190 MB once.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
cd "$ROOT"
mkdir -p build
swiftc -swift-version 6 -strict-concurrency=complete -parse-as-library \
  Tests/VietnameseTests.swift JustSay/Core/Whisper/VietnameseTextNormalizer.swift -o build/vietnamese-tests
build/vietnamese-tests
python3 Tests/VietnameseDownloadTests.py
python3 Tests/VietnameseConversionTests.py
if [[ "${1:-}" != --integration ]]; then exit 0; fi
command -v espeak-ng >/dev/null || { echo 'Install espeak-ng to synthesize the Vietnamese fixture.' >&2; exit 1; }
command -v ffmpeg >/dev/null || { echo 'Install ffmpeg to resample the fixture.' >&2; exit 1; }
if [[ ! -d build/Whisper.xcframework ]]; then bash scripts/setup_whisper.sh; fi
ARCH="${ARCH:-$(uname -m)}"
BINARY="build/vietnamese-offline-tests-$ARCH"
swiftc -swift-version 6 -strict-concurrency=complete -parse-as-library -target "$ARCH-apple-macos13.0" \
  -I build/Whisper.xcframework/macos-arm64_x86_64/Headers \
  -L build/Whisper.xcframework/macos-arm64_x86_64 -lWhisper \
  Tests/VietnameseOfflineTests.swift JustSay/Core/Audio/*.swift JustSay/Core/Whisper/*.swift -o "$BINARY"
"$BINARY" --prepare "$ROOT/build/models"
espeak-ng -v vi -s 135 -w build/vietnamese-generated.wav \
  'Xin chào các bạn. Tôi là người Việt Nam. Hôm nay chúng ta học tiếng Việt ở Hà Nội. Cảm ơn các bạn đã lắng nghe.'
ffmpeg -y -loglevel error -i build/vietnamese-generated.wav -ar 16000 -ac 1 build/vietnamese-16k.wav
# The inference process, unlike --prepare, is denied ALL network access.
sandbox-exec -p '(version 1)(allow default)(deny network*)' "$BINARY" --offline \
  "$ROOT/build/models" "$ROOT/build/vietnamese-16k.wav" ${CONVERTED_MODEL:+"$CONVERTED_MODEL"}
