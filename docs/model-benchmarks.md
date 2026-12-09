# Local model comparison · measure before choosing

This is a manual protocol, **not a table of measured results**. No PhoWhisper, EraX, or Large-v3-Turbo timing, memory, or accuracy numbers have been verified for this README. The CLI below measures batch inference, not JustSay!'s end-to-end live latency or its complete text-normalization pipeline.

## 1. Fix the inputs

Use a consented **16 kHz, mono, PCM WAV** clip and a manually corrected reference transcript. Use the identical clip for every model. Include separate clips for Northern, Central, and Southern Vietnamese; Vietnamese/English code-switching; room noise; silence; and overlapping speakers. Do not record or distribute anyone's voice without permission.

Record:

- Mac model, chip, RAM, macOS version, power mode, and whether plugged in.
- whisper.cpp commit, compiler/build flags, model filename, quantization and SHA-256.
- Clip filename, duration, SHA-256, and reference-transcript SHA-256.
- Language (`vi` or `auto`), thread count, prompt, and GPU/CPU selection.

From the repository root, after `./scripts/setup_whisper.sh` has fetched the pinned dependency:

```sh
sw_vers
system_profiler SPHardwareDataType
git -C build/whisper-src rev-parse HEAD
shasum -a 256 /absolute/path/to/sample-16k-mono.wav /absolute/path/to/reference.txt
```

Do not paste hardware serial numbers or private recordings into public issue reports.

## 2. Build the pinned CLI separately

The app dependency intentionally omits CLI examples. Build a separate native test executable without changing the packaged library:

```sh
cmake -S build/whisper-src -B build/whisper-benchmark \
  -DCMAKE_BUILD_TYPE=Release \
  -DWHISPER_BUILD_EXAMPLES=ON -DWHISPER_BUILD_TESTS=OFF \
  -DGGML_METAL=ON -DGGML_METAL_EMBED_LIBRARY=ON
cmake --build build/whisper-benchmark --config Release --target whisper-cli -j 4
build/whisper-benchmark/bin/whisper-cli --help
```

Read that executable's help before changing decoding flags. On Intel, add `-ng` to the command below to match the app's CPU path. On Apple Silicon, compare Metal and CPU separately if useful; do not combine them in one results column.

## 3. Run one model at a time

Replace the two absolute paths with your own files. Use the exact installed file, including any quantization suffix; do not silently compare a full-precision model to a different file under the same label.

```sh
MODEL='/absolute/path/to/ggml-phowhisper-small.bin'
AUDIO='/absolute/path/to/sample-16k-mono.wav'
OUT='build/benchmark-results/phowhisper-small'
mkdir -p "$OUT"
shasum -a 256 "$MODEL" "$AUDIO" > "$OUT/inputs.sha256"

# First pass: model loading and cold filesystem cache may dominate.
/usr/bin/time -l build/whisper-benchmark/bin/whisper-cli \
  -m "$MODEL" -f "$AUDIO" -l vi -t 4 -otxt -of "$OUT/cold" \
  > "$OUT/cold.stdout.log" 2> "$OUT/cold.timing.log"

# Subsequent processes: warm filesystem cache, but the model still reloads.
for run in 1 2 3; do
  /usr/bin/time -l build/whisper-benchmark/bin/whisper-cli \
    -m "$MODEL" -f "$AUDIO" -l vi -t 4 -otxt -of "$OUT/warm-$run" \
    > "$OUT/warm-$run.stdout.log" 2> "$OUT/warm-$run.timing.log"
done
```

Repeat with **PhoWhisper-Medium**, **EraX-WoW-Turbo V1.1**, and **Large-v3-Turbo**, giving each its own `OUT` directory. The commands intentionally use a fixed thread count and no model-specific prompt. If testing the app's Vietnamese initial prompt or custom dictionary, apply the same prompt to all models and label that as a separate experiment. Keep `-l vi` fixed for the Vietnamese comparison; run another series with `-l auto` for multilingual material.

`/usr/bin/time -l` on macOS reports elapsed `real` time and `maximum resident set size` in bytes. Save both CLI diagnostics and the transcript; a failed process is not a benchmark sample. Compare the median of the three warm elapsed times, but report the cold pass separately. These warm runs are **not** persistent-context app measurements.

## 4. Judge recognition as well as speed

For each output:

1. Normalize both reference and hypothesis to Unicode NFC.
2. State your casing, punctuation, number, and tokenization rules. Vietnamese whitespace-separated tokens are not necessarily linguistic words; do not label an unspecified token-error score as a standardized Vietnamese WER.
3. Count substitutions, deletions, and insertions using one consistently documented alignment method. Preserve the reference so another person can reproduce the result.
4. Manually check proper names, diacritics, numbers, negation, and English technical terms. A fluent sentence can still be wrong.
5. On silence, count spurious output. On overlap, record omissions and incorrect speaker labels rather than claiming diarization accuracy.

Real-time factor is **elapsed seconds / clip duration in seconds**; lower is faster. Report model load time and peak memory separately. Do not infer supported live session length, battery life, guaranteed real-time operation, or a frame rate from batch inference.

| Model + exact quantization | Chip / RAM | Clip + duration | Language / backend / threads | Cold elapsed | Warm median | Peak RSS | Recognition findings |
| :--- | :--- | :--- | :--- | :--- | :--- | :--- | :--- |
| _Fill only after a successful local run_ | — | — | — | — | — | — | — |

## 5. Check the actual app

With the same microphone, position, and spoken script, test each model in JustSay!. Record time from release/stop to final usable text separately from CLI timing. Check the live session during long pauses, a device change, interruption, noisy room, and overlapping speech. Verify timestamp seeking and saved audio after stopping.

Pause-based alternating speaker turns are a review aid, not speaker identification. For UI motion, inspect with Instruments on the target display and record observed frame times and dropped frames; neither an SVG animation nor a spring constant establishes 120 fps.

[Back to README](../README.md#field-guide)
