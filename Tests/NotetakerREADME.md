# Live Notetaker smoke tests

Run from repository root (or `cd '/Users/br1annguyen/Documents/Workspace/JustSay!'`).

```bash
bash Tests/NotetakerSmoke.sh
NOTETAKER_TEST_ARCH=x86_64 bash Tests/NotetakerSmoke.sh
# Optional real inference: uses existing files only; never downloads models.
bash Tests/NotetakerSmoke.sh build/models/ggml-base.en.bin build/whisper-src/samples/jfk.wav
# Whole-app compile-time integration without requesting any permissions:
swiftc -swift-version 5 -target arm64-apple-macos13.0 -typecheck \
  -I build/Whisper.xcframework/macos-arm64_x86_64/Headers \
  JustSay/App/*.swift JustSay/Core/*/*.swift JustSay/UI/*/*.swift
```

The runner compiles into `$TMPDIR/justsay-notetaker-tests`, never changes permissions or touches private configuration. It exercises actual Foundation persistence and AVFoundation AAC encoding. The decoder is injected for deterministic engine orchestration tests; the optional fixture runner invokes real whisper.cpp with the existing model.

## Integration contract

- AppState retains `let live = LiveNotetakerEngine()`; render `RealWorldNotetakerView(state: state)`. The view observes the retained engine directly, so navigating away does not terminate recording or discard notes.
- Existing `selectedModel`, `models`, `language`, `vocabulary`, `aiEnabled` are read from AppState.
- `beginLiveCapture() -> Bool` acquires an exclusive audio-operation lease. The view obtains it before calling engine `start`. Engine invokes the supplied `endLiveCapture()` release exactly once after startup failure or capture stop + pending inference + save. AppState must refuse dictation/system-meeting starts while the lease is held.
- `summarizeLive(_ text: String) async throws -> String` provides structured language-matched summaries through the configured provider. Summary errors preserve the transcript and previous summary.
- `UIStrings.pair(_:_:locale:)` localizes new visible UI labels immediately.
- Regenerate the Xcode project using the existing `project.yml` source discovery to include the new directories before an Xcode app build.

## Scope and limits

Energy-based 20ms RMS/ZCR VAD, 3-second windows and 500ms overlap are bounded. A 1.2-second silence suggests a new alternating speaker label; this is explicitly **not voice identification**. Users can rename each suggested speaker. Very short utterances under 100ms are ignored. Energy VAD cannot reliably distinguish every environmental noise source from speech.

Room Boost uses a real AVAudioUnitEQ 80Hz high-pass and smoothed/clipped gain. VAD runs before gain to avoid turning quiet noise into candidate speech. Mic selection sets only the recording AudioUnit's current device, never the system-wide default input. Device selection is locked while recording; a device configuration change stops and saves rather than silently switching microphones.

PCM is never retained for a whole session. AAC is written incrementally at 16kHz mono; the waveform compacts to bounded peak buckets. Capture stops with an error rather than silently dropping speech if decoding falls substantially behind. Three-second model context can reduce accuracy at word/window boundaries; overlap merging is textual, not word-aligned. The native JFK fixture check verifies real recognition and timing, not verbatim accuracy.

Tests never access microphone hardware or request permissions. Physical microphones, hot-plugging, room acoustics, live permission dialogs, and interactive SwiftUI/playback inspection still require user-approved hardware/UI testing. The view offers waveform scrubbing, whole-turn playback highlighting (not word-level forced alignment), timestamp links, editable bookmarks, timestamped notes, local session history, and Markdown export.
