# Native audio / Whisper core

Build from the repository root:

```sh
scripts/setup_whisper.sh
bash Tests/AudioCoreTests.sh
# Optional: downloads base.en and transcribes the upstream JFK fixture (no permission prompts)
bash Tests/AudioCoreTests.sh --integration
# Cross-architecture regression on Apple Silicon with Rosetta installed:
ARCH=x86_64 bash Tests/AudioCoreTests.sh
```

## Integration

- Add `build/Whisper.xcframework` as a **linked, not embedded**, static XCFramework. C module name: `Whisper`.
- Compile the Swift sources in `Core/Audio` and `Core/Whisper` into the app. The tests are a standalone `@main` executable: exclude `Tests/AudioCoreTests.swift` from the app's sources.
- C dependencies: `libc++`, Accelerate, Metal, Foundation. Their autolink directives are in the module map. The Swift sources additionally import AVFoundation, ScreenCaptureKit, CoreMedia, CoreGraphics, Combine and CryptoKit (SDK frameworks).
- Build pin: whisper.cpp v1.7.6, commit `a8d002cfd879315632a579e73f0148d06959de36`; macOS 13.0, arm64 + x86_64. Metal shader library is embedded; BF16 is disabled for compatibility. Inference defaults to Metal on Apple Silicon when a GPU device is present, with CPU/Accelerate on Intel and a CPU initialization fallback.
- License: `build/licenses/whisper.cpp-LICENSE`, duplicated inside the XCFramework slice's `Headers/whisper.cpp-LICENSE`. Include this MIT notice in app distribution notices/resources.
- No Python or subprocess runtime is used by the app.

## Behavior

`AudioCaptureManager.start` and `MeetingAudioRecorder.start` require permissions already granted; they do not trigger permission dialogs. The app must explicitly request microphone (`AVCaptureDevice.requestAccess`) and screen recording (`CGRequestScreenCaptureAccess`) from an appropriate UI action. Missing authorization throws a localized settings-directed error. The app needs an `NSMicrophoneUsageDescription` and audio-input entitlement if sandboxed; accessibility permission is unrelated to this core.

Microphone capture returns mono Float PCM at 16 kHz, with RMS meter updates on the audio callback queue. Dispatch meter UI updates to the main actor. `lastError` captures conversion errors encountered during microphone capture. Always call `stop()` when done.

Meetings capture system audio with ScreenCaptureKit and microphone with AVAudioEngine. Host-clock timestamps align disk-backed source tracks, silence fills drop-outs/late starts, and `stop()` creates a mono 16 kHz float WAV mixed with equal per-source headroom. Temporary source files are removed after a successful mix or failed start. If mixing fails, the two source tracks are retained for recovery. Own-process playback is excluded from the system track. The recorder must be stopped explicitly before releasing its owner. Live capture is intentionally not exercised by automated tests because it would touch user devices/TCC.

Whisper calls are serialized in an actor. Models and samples are validated, language/prompt are passed to the C API, cancellation is checked, and timestamps are in seconds. File input streams AVFoundation decoding/resampling in bounded two-minute chunks (WAV, M4A and other AVFoundation-supported formats) using one model context and absolute offsets. Both entry points further decode in at-most-30-second windows, reseeding the original prompt on every call. `language: "auto"` performs transcription, not detect-only; English-only models map auto to English.

## Offline Vietnamese integration contract

Existing `ModelManager.catalog`, `url(for:)`, `installed(_:)`, `download(_:)`, published progress/downloading, and both `WhisperBridge.transcribe` signatures are unchanged. New APIs:

```swift
// Nonisolated static API; model choice may suggest a default, but must not override
// an explicit user choice of "auto", "vi", or "en".
let defaultLanguage = ModelManager.preferredLanguage(for: filename)
let descriptors = ModelManager.models // [WhisperModelDescriptor], title/license/size/sources

// Bridge automatically merges the exact Vietnamese seed with this custom dictionary
// prompt when language == "vi". Do not replace dictionary words with the seed.
let segments = try await bridge.transcribe(file: file, model: modelURL,
                                          language: "vi", prompt: dictionaryPrompt)
// Apply the application's existing phonetic/custom-dictionary replacements first.
// After replacements AND optional AI polish, NFC again before paste/storage:
let finalText = VietnameseTextNormalizer.nfc(replacedOrPolishedText)
// Full conservative punctuation/sentence-start normalization is also available:
let cleaned = VietnameseTextNormalizer.normalize(rawText)
```

`preferredLanguage(for:)` returns `vi` for PhoWhisper and EraX, `en` for base.en, and `auto` for other/unknown names. Model metadata does not force a language in the bridge; the caller's language remains authoritative. EraX's upstream and quantization cards list Vietnamese; mixed English/Vietnamese accuracy is **not** established by these tests.

When `vi` is explicit, the seed is `Xin chào, đây là bản ghi âm tiếng Việt chuẩn chính tả, đầy đủ dấu câu và dấu thanh.` followed by the user's dictionary. The bridge passes `no_speech_thold = 0.65`, `logprob_thold = -1.0`, `suppress_blank = true`, `translate = false`, and `detect_language = false`. Tests inspect the actual C parameter struct, not just constants. whisper.cpp **v1.7.6 does not have a `carry_initial_prompt` member**: bounded windows and reseeding implement carry across app-level windows without a nonexistent ABI field. Text generated by previous windows is not fed back. Fixed windows can cut words; this is not a streaming alignment/accuracy benchmark.

Digital silence is rejected at mean-square energy ≤ 1e-10 before decode. This was necessary: the real PhoWhisper fixture test initially produced `1.` from three seconds of zeros despite decoder thresholds. This floor is intentionally low and is not a substitute for the live recorder's VAD. Non-silent anti-hallucination performance remains model/audio dependent.

The postprocessor enforces Unicode NFC, strips horizontal whitespace before `, . ? ! : ;`, and capitalizes sentence starts. It does not invent Vietnamese accents, perform dictionary replacement itself, erase arbitrary repeated speech, or alter decimal points/URLs. Custom Dictionary replacement belongs to the application layer, followed by the explicit `nfc` call above.

## Verified model sources and editions

All eight catalog artifacts were checked against the **official Hugging Face API `?blobs=true` LFS SHA256 and size metadata on December 9, 2026**. The canonical hashes/sizes and full immutable URLs live in `ModelManager.models`; `python3 Tests/VietnameseManifestTests.py` independently rechecks every pinned artifact live. No bearer token/API key is used.

| Artifact | Source repository | Immutable revision | License / notes |
| --- | --- | --- | --- |
| base.en, base, small, large-v3-turbo-q5_0 | `ggerganov/whisper.cpp` | `5359861c739e955e79d9a303bcbc70fb988958b1` | MIT |
| `ggml-phowhisper-medium-q5_0.bin` | `ben7697/phowhisper-ggml` | `f8428dcf139efb71ca8c38015ec3451f11953892` | BSD-3-Clause, 539212484 bytes |
| `ggml-phowhisper-small-q5_1.bin` | same | same | BSD-3-Clause, 190085504 bytes; tested offline |
| `ggml-phowhisper-small.bin` | `craftmann/phowhisper-ggml` | `04090075e10012d4c06e385ca06c255cc2f9fc8c` | 487601984 bytes; **mirror has no license card**; PhoWhisper upstream is BSD-3-Clause |
| `ggml-EraX-WoW-Turbo-V1.1-q5_0.bin` | `JoaoZaokk/EraX-WoW-Turbo-V1.1-ggml` | `1af7ee7fb93d0c325af2289c6e85cc1457a9fea6` | MIT, 574041195 bytes |

The requested `craftmann/.../ggml-phowhisper-medium.bin` **does not exist** in that repository's verified file list. The catalog therefore explicitly names the available **Medium Q5_0** edition from ben7697; it never labels that quantized file as an F16 Medium. Small F16 and Small Q5_1 are separate choices, not silently interchanged downloads. The artifact's exact name, size, and SHA must agree. No same-byte alternate mirror was verified; production source lists currently contain one URL each. The multi-source downloader's identical-artifact fallback is covered by a real HTTP fixture, not a claim of a second live mirror.

Provenance references (public, no credentials):
- `https://huggingface.co/api/models/craftmann/phowhisper-ggml?blobs=true`
- `https://huggingface.co/api/models/ben7697/phowhisper-ggml?blobs=true`
- `https://huggingface.co/api/models/JoaoZaokk/EraX-WoW-Turbo-V1.1-ggml?blobs=true`
- `https://huggingface.co/api/models/ggerganov/whisper.cpp?blobs=true`
- PhoWhisper upstream small/medium cards: `https://huggingface.co/vinai/PhoWhisper-small`, `https://huggingface.co/vinai/PhoWhisper-medium` (BSD-3-Clause).
- EraX base: `erax-ai/EraX-WoW-Turbo-V1.1@1b3a8daa1758490b19b20a63b09cdf8572a88a2c` (MIT).
- PhoWhisper BSD notice: `https://github.com/VinAIResearch/PhoWhisper/blob/b06f1937995cfee75b9e4ad3e2ae0798faf1a562/LICENSE`.

### Download safety and resume

Downloads use disk-backed 8 MiB HTTP Range requests. Successfully written chunks persist in `<filename>.partial` across network errors, cancellation and app restarts. A response must have the exact requested `Content-Range`, total and body length; a server ignoring Range with a complete HTTP 200 response restarts the partial instead of appending duplicate bytes. Range responses cannot install a truncated model. After all chunks, an asynchronous full SHA256 and byte-length check runs before replacement of the destination. A checksum mismatch removes the corrupt partial; a failed attempt never replaces an installed destination. Alternate sources can only describe the **same bytes** under the same descriptor/hash. `installed` remains a fast regular-file/length UI check, **not** verification against later on-disk tampering.

## Tests and generated offline speech fixture

```sh
bash Tests/VietnameseTests.sh                  # NFC/policy + real loopback Range/SHA/fallback/resume + converter CLI
python3 Tests/VietnameseManifestTests.py       # live official HF metadata check, no model download
bash Tests/VietnameseTests.sh --integration    # one-time 190 MB Small Q5_1 preparation, then denied-network inference
ARCH=x86_64 bash Tests/VietnameseTests.sh --integration # Rosetta/CPU on Apple Silicon
```

Integration requires local `espeak-ng` and `ffmpeg`. The script synthesizes our own Vietnamese sentence with eSpeak NG 1.52.0, resamples to 16 kHz mono, and runs inference under `sandbox-exec ... (deny network*)`. No user recordings, microphone/TCC prompts, external speech service, or API key. eSpeak NG is a development-only GPL-3.0-or-later program, not linked or shipped in the app; its generated speech is a test artifact under ignored `build/`. Fixture text: `Xin chào các bạn. Tôi là người Việt Nam. Hôm nay chúng ta học tiếng Việt ở Hà Nội. Cảm ơn các bạn đã lắng nghe.`

Passed real offline recognition on arm64/Metal and x86_64/CPU (Rosetta); the output contained `việt nam`, normalized NFC, valid timestamps, and no text for digital silence. The synthetic output contains recognition errors and is **not** a WER, dialect, mixed-language, or human-speech quality benchmark. Logs: `build/vietnamese-suite.log`, `build/vietnamese-intel.log`.

## Local checkpoint conversion

```sh
uv venv --python python3.12 build/phowhisper-venv
uv pip install --python build/phowhisper-venv/bin/python torch==2.6.0 transformers==4.51.3 numpy==2.2.5
bash scripts/convert_phowhisper.sh vinai/PhoWhisper-small --check
PYTHON=build/phowhisper-venv/bin/python bash scripts/convert_phowhisper.sh \
  vinai/PhoWhisper-small --revision a86b604c346caf7148c37512eafe783a16420adb
```

This uses upstream **`convert-h5-to-ggml.py`**, which accepts Hugging Face Transformers checkpoints, rather than `convert-pt-to-ggml.py`, which expects OpenAI checkpoint format. The converter checkout must match whisper.cpp `a8d002cfd879315632a579e73f0148d06959de36` and its converter file must be unmodified. OpenAI mel assets are pinned at `31243bad24cc746f07d4c8bfdd2d974872cb1803`. HF data are downloaded at the resolved immutable commit, LFS SHA256 (or git blob hash for small metadata) is checked, and source pins/output SHA256 plus licenses are saved beside the converted model. `PYTHONPATH` and user-site injection are disabled to prevent a foreign Python environment leaking into the conversion process. No model-repository Python code is downloaded or executed. Conversion defaults to F16 `ggml-model.bin`; it does not falsely label output Q5. Keep original model license notices when redistributing weights.

A full **Tiny F16 conversion was actually run** from `vinai/PhoWhisper-tiny@cc51d32be916efebde04ff549854fa1741cb5c02`: output size 77691730, SHA256 `d2b4ea6f9d65bf8504701f4a712446d3a25aae391a64166e306e3c8f496d10f2`, under `build/phowhisper/PhoWhisper-tiny/output/`. It loaded and ran in the native bridge with network denied, but recognized only `D.` on this synthetic fixture. This is a **format/load/inference smoke test, not a Vietnamese accuracy pass**. Tiny is intentionally not a recommended/catalog model. Other editions' local conversions have not been run here; the downloaded Small Q5_1 provided the successful Vietnamese recognition test.
