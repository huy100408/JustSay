#!/bin/bash
# Reproducible native macOS 13 universal whisper.cpp static XCFramework.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
BUILD="$ROOT/build"
SRC="$BUILD/whisper-src"
PIN=a8d002cfd879315632a579e73f0148d06959de36 # v1.7.6
for tool in cmake git xcodebuild xcrun; do command -v "$tool" >/dev/null; done
mkdir -p "$BUILD"
if [[ ! -d "$SRC/.git" ]]; then
  git clone --depth 1 --branch v1.7.6 https://github.com/ggml-org/whisper.cpp.git "$SRC"
fi
[[ "$(git -C "$SRC" rev-parse HEAD)" == "$PIN" ]] || { echo 'Unexpected whisper.cpp revision' >&2; exit 1; }
cmake -S "$SRC" -B "$BUILD/whisper-native" \
  -DCMAKE_BUILD_TYPE=Release '-DCMAKE_OSX_ARCHITECTURES=arm64;x86_64' \
  -DCMAKE_OSX_DEPLOYMENT_TARGET=13.0 -DBUILD_SHARED_LIBS=OFF \
  -DWHISPER_BUILD_TESTS=OFF -DWHISPER_BUILD_EXAMPLES=OFF \
  -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON -DGGML_METAL_USE_BF16=OFF \
  -DGGML_BLAS=ON -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF
cmake --build "$BUILD/whisper-native" --config Release -j "${JOBS:-8}"
STAGE="$BUILD/whisper-package"
mkdir -p "$STAGE/Headers" "$BUILD/licenses"
cp "$SRC/include/whisper.h" "$STAGE/Headers/"
cp "$SRC"/ggml/include/*.h "$STAGE/Headers/"
cat > "$STAGE/Headers/module.modulemap" <<'MODULE'
module Whisper {
  header "whisper.h"
  export *
  link "c++"
  link framework "Accelerate"
  link framework "Metal"
  link framework "Foundation"
}
MODULE
archives=("$BUILD/whisper-native/src/libwhisper.a" "$BUILD/whisper-native/ggml/src/libggml.a" "$BUILD/whisper-native/ggml/src/libggml-base.a" "$BUILD/whisper-native/ggml/src/libggml-cpu.a" "$BUILD/whisper-native/ggml/src/ggml-metal/libggml-metal.a" "$BUILD/whisper-native/ggml/src/ggml-blas/libggml-blas.a")
xcrun libtool -static -o "$STAGE/libWhisper.a" "${archives[@]}"
ARCHS="$(xcrun lipo -archs "$STAGE/libWhisper.a")"
[[ "$ARCHS" == *arm64* && "$ARCHS" == *x86_64* ]] || { echo "Missing universal architecture: $ARCHS" >&2; exit 1; }
cp "$SRC/LICENSE" "$BUILD/licenses/whisper.cpp-LICENSE"
cp "$SRC/LICENSE" "$STAGE/Headers/whisper.cpp-LICENSE"
if [[ -f "$SRC/ggml/LICENSE" ]]; then cp "$SRC/ggml/LICENSE" "$BUILD/licenses/ggml-LICENSE"; fi
rm -rf "$BUILD/Whisper.xcframework"
xcodebuild -create-xcframework -library "$STAGE/libWhisper.a" -headers "$STAGE/Headers" -output "$BUILD/Whisper.xcframework"
echo 'Ready: build/Whisper.xcframework (module Whisper); link, do not embed.'
