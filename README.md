<p align="center">
  <img src="docs/assets/hero-banner.svg" width="1200" height="340" alt="JustSay! — Offline macOS Voice Dictation &amp; Real-World AI Notetaker. Built by Nguyen Thai Huy." />
</p>

<p align="center">
  <a href="#start-here">Start here</a> ·
  <a href="#the-workflow">The workflow</a> ·
  <a href="#under-the-hood">Architecture</a> ·
  <a href="#field-guide">Field guide / Hướng dẫn</a> ·
  <a href="#build--verify">Build &amp; verify</a>
</p>

<p align="center">
  <img src="https://img.shields.io/badge/macOS-13.0%2B-18282d?logo=apple&amp;logoColor=white" alt="Targets macOS 13.0 and later" />
  <img src="https://img.shields.io/badge/Apple_Silicon-Metal_%7C_Intel-263b40" alt="Apple Silicon Metal and Intel CPU" />
  <img src="https://img.shields.io/badge/Swift-5.10%2B-e5a575?logo=swift&amp;logoColor=18282d" alt="Swift 5.10 or later toolchain" />
  <img src="https://img.shields.io/badge/ASR-100%25_Free_%26_Offline-65ddb9?labelColor=18282d" alt="Speech recognition is free and offline after model download" />
  <a href="LICENSE"><img src="https://img.shields.io/badge/License-MIT-263b40" alt="MIT License" /></a>
  <a href="https://github.com/huy100408"><img src="https://img.shields.io/badge/Built_by-Nguyen_Thai_Huy-263b40" alt="Built by Nguyen Thai Huy" /></a>
</p>

# Your voice. Your words. Your Mac.

**JustSay!** is a native macOS menu-bar dictation app and microphone-first notetaker. Speak into the app you're already using, or keep a timestamped record of a conversation without handing your audio to a transcription service.

**No account. No JustSay server. No API key for speech recognition.** Download a model once, then transcribe on-device with whisper.cpp. Optional AI cleanup and summaries can use local Ollama or LM Studio; a remote provider receives transcript text only when you enable AI and select it, and may charge for usage. Audio is not sent to AI providers.

> **Read the boundary, not just the badge.** “Free & offline” describes local speech recognition after the initial model download, not every optional AI provider. Illustrations below are editorial previews, not screenshots, measured latency, or a promise of 120 fps. Speaker labels mark pause-based turns; they do not identify people.

## Start here

1. **Install.** Build the Public edition using the commands below, or obtain `JustSay-Public.dmg` from a trusted [published release](https://github.com/huy100408/JustSay/releases) when available. Drag **JustSay!** to Applications. Local builds are ad-hoc signed by default, not automatically notarized; see the first-launch guide below.
2. **Allow only what you need.** Grant **Microphone** for recording and **Accessibility** for global shortcuts and cross-app insertion. If macOS requests **Input Monitoring**, grant it for global shortcuts. Screen Recording / system audio permission is separate and only needed for online meeting capture.
3. **Choose your speech engine.** Open **Settings → Models**, download a model, and select it. Use **Auto**, **Tiếng Việt (VI)**, or **English (EN)** for recognition. English-only `.en` models cannot transcribe Vietnamese. UI language and recognition language are separate choices.
4. **Say it.** Focus an editable field, hold **Fn**, speak, then release. Or press **⌥ Space** once to start hands-free dictation and again to finish. If the destination changes or rejects insertion, recover your text from **Dashboard**.
5. **Keep a conversation.** Open **Ghi chú trực tiếp / Real-World Notetaker** for an in-person session, or **Meetings** for microphone plus system audio. Ask participants for consent before recording.

## The workflow

<table>
  <tr>
    <td width="33%" valign="top"><h3>01 · Speak → paste</h3><p><b>Push-to-Talk Auto-Paste</b><br/>Hold Fn or use hands-free mode. Text goes to the focused editor through Accessibility insertion or a PID-scoped clipboard paste.</p></td>
    <td width="33%" valign="top"><h3>02 · A quieter interface</h3><p><b>Dynamic Island HUD</b><br/>A floating pill keeps listening, transcription, and optional AI cleanup visible without taking over your workspace.</p></td>
    <td width="33%" valign="top"><h3>03 · Stay in the room</h3><p><b>Real-World Microphone Notetaker</b><br/>Follow timestamped turns, take quick notes, bookmark a moment, and return to the recording.</p></td>
  </tr>
  <tr>
    <td valign="top"><h3>04 · Tiếng Việt, tại máy</h3><p><b>Free Local Vietnamese</b><br/>Choose PhoWhisper or EraX alongside multilingual Whisper. NFC normalization keeps Vietnamese diacritics consistent.</p></td>
    <td valign="top"><h3>05 · AI on your terms</h3><p><b>Auto-Detecting AI Provider Engine</b><br/>Discover local models, or test OpenAI- and Anthropic-compatible endpoints. Remote processing is optional.</p></td>
    <td valign="top"><h3>06 · EN ⇄ VI</h3><p><b>Instant bilingual UI</b><br/>Switch between English and natural Tiếng Việt without restarting. Choose the spoken language separately.</p></td>
  </tr>
</table>

<p align="center">
  <img src="docs/assets/hud-preview.svg" width="1200" height="320" alt="Illustrated HUD sequence: Listening; Vietnamese PhoWhisper Transcribing; optional AI Polishing. Not a screenshot." />
</p>

*The SVGs include reduced-motion alternatives. GitHub's README supports links and expandable sections, not arbitrary JavaScript controls; app controls are documented below.*

## Under the hood

```mermaid
flowchart TD
  Mic[Microphone · AVAudioEngine] --> VAD[VAD silence gate · live microphone windows]
  Screen[ScreenCaptureKit · online meetings] --> Recording[Local meeting recording]
  VAD --> Whisper[whisper.cpp · Apple Silicon Metal / Intel CPU]
  Recording --> Whisper
  Whisper --> NFC[Unicode NFC Vietnamese normalizer]
  NFC --> Rules[Custom dictionary · snippets]
  Rules --> Deliver[AXUIElement insertion / PID-scoped paste & HUD]
  Rules --> Store[Local history · timestamped notes · Markdown]
  NFC -. opt-in transcript text only .-> AI[Optional AI summarizer · local or remote]
  AI --> Rules
  Mic --> Sessions[Local microphone session audio & bookmarks]
  Sessions --> Store
```

The VAD gate belongs to the live microphone path; the diagram does not imply that every system-audio recording passes through it. Silence filtering reduces unnecessary decoding, but cannot guarantee hallucination-free output. Check names, numbers, and decisions before sharing a transcript or summary.

History, recordings, and model assets live under `~/Library/Application Support/JustSay/`. Company history and meeting recordings use the `Company` subdirectory. Microphone sessions use `~/Library/Application Support/JustSay/RealWorldNotes/` (Public) or `~/Library/Application Support/JustSay/Company/RealWorldNotes/` (Company). History is written atomically as JSON. Settings use the app's local defaults domain. Optional dictation audio retention is off by default; meeting/session recordings are retained. Delete recordings you no longer need.

## Field guide

<details>
<summary><b>01 · Vietnamese Speech-to-Text &amp; Local Model Benchmarks</b></summary>

### Pick a model for your workload

These are **expected trade-offs, not measured rankings**. Hardware, quantization, background load, accents, microphone placement, noise, and code-switching change the result. No cross-model speed, memory, or accuracy measurements are claimed here.

| Local model | Good starting point for | Trade-off to measure on your Mac |
| :--- | :--- | :--- |
| **PhoWhisper-Medium** | Vietnamese-first dictation and longer sessions | Expected to need more memory and compute than Small; test whether recognition quality justifies the cost. |
| **PhoWhisper-Small** | A lighter Vietnamese-first workflow | Expected to have a smaller footprint; compare errors on distant voices and regional accents. |
| **EraX-WoW-Turbo V1.1** | Vietnamese with English names and code-switching | Compare mixed-language recognition rather than assuming the model wins every Vietnamese task. |
| **Large-v3-Turbo** | A multilingual fallback | Compare broader language coverage against Vietnamese-specialized models on your own recordings. |

Download through **Settings → Models** and wait for integrity verification to finish. Model files have their own licenses; the app's MIT license does not relicense those weights. Only install model files from a source you trust. For a custom PhoWhisper conversion, match the converter to the pinned whisper.cpp revision and verify that the resulting GGML file loads before using it for a session.

Choose **VI** to force Vietnamese recognition and the Vietnamese spelling prompt. **Auto** is useful for multilingual material but is not a guarantee of correct code-switching. **Từ điển riêng / Custom Dictionary** supplies names and `heard => preferred` replacements. NFC normalization composes diacritics; it cannot restore words that the recognizer got wrong.

### Make the comparison reproducible

Use the same consented, manually transcribed recording, the same language setting, and the same decoding options for every model. Measure cold and warm runs separately; do not present CLI timing as app streaming latency.

The [manual benchmark guide](docs/model-benchmarks.md) contains copy-paste commands to build the pinned whisper.cpp CLI, log **wall time and peak resident memory**, hash the inputs, and record a comparison. It also covers silence, accents, overlap, and mixed-language checks. No fabricated benchmark numbers are included.

</details>

<details>
<summary><b>02 · Default Hotkeys &amp; Real-World Notetaker Workflows</b></summary>

### Controls at a glance

| Control | What it does |
| :--- | :--- |
| Hold **Fn** → release | Start → finish push-to-talk dictation. |
| **⌥ Space** | Start / stop **Hands-free / Chế độ rảnh tay**. |
| **Settings → Shortcuts** | Capture a new hold/toggle shortcut or restore defaults. Hold and toggle must differ. |
| **Esc** while capturing a shortcut | Cancel shortcut capture, not a universal recording-stop shortcut. |
| **EN / VI** | Change UI language without restarting; does not force the recognition language. |
| **Auto / VI / EN** | Change recognition language for speech. |
| Microphone picker | Choose the live session's input device before recording. |
| **Room Boost / Lọc ồn & khuếch đại giọng** | Apply voice-oriented filtering and level adjustment; it cannot recover inaudible speech. |
| **⌘ M** in the notetaker | **Pin Moment / Đánh dấu mốc** at the current recording time. |
| Transcript timestamp / playback scrubber | Seek to that point in the saved session audio. |

**A field note, not a second meeting.** Start a microphone session, keep the transcript on the left, and type **Ghi chú nhanh / Scratchpad** notes on the right. New notes carry recording timestamps. Bookmark a decision, stop the recording, then review the audio before exporting Markdown or generating an optional summary.

Live text is provisional until a segment is finalized. A pause of roughly 1.2 seconds splits a turn; alternating **Speaker 1 / Speaker 2** labels are a navigation heuristic, **not voice identification, true diarization, or proof of speaker count**. Rename labels after checking the recording. Overlapping speech and several people talking without pauses require manual correction.

For online meetings, use **Meetings**, grant system-capture permission only when needed, and record microphone plus system audio with participant consent. Protected system streams may not be capturable. You can keep a local recording even without an installed Whisper model, then use **Transcribe Recording** later. The Dashboard also accepts typed and voice scratchpad notes.

</details>

<details>
<summary><b>03 · Auto-Detecting AI Summarizer Setup</b></summary>

AI is optional; ordinary local transcription does not need it.

1. Open **Settings → AI Providers**. Start Ollama (`localhost:11434`) or LM Studio (`localhost:1234`) with a local model loaded, then choose **Find Local Models**.
2. Select a discovered model, or enter an HTTPS endpoint, model ID, and API-platform key for a remote provider. Typed model IDs are accepted when a model catalog is unavailable.
3. Choose **Test & Auto-Detect / Thử kết nối**. The probe uses a synthetic request, not your recording. The engine recognizes Anthropic Messages, OpenAI Chat Completions, or OpenAI Responses; compatibility still depends on the server.
4. Confirm the active provider before enabling AI cleanup and meeting summaries. Keys go into this Mac's Keychain by provider origin, not into source, exported settings, or a DMG.

For local-only use, keep a loopback provider selected. With a remote provider selected and AI enabled, transcript text leaves the Mac for formatting or summarization. Review that provider's retention and billing policy. A ChatGPT consumer subscription or browser session token is not an API key; OpenAI API usage uses a separate API-platform key.

Review generated **Summary / Tóm tắt**, **Key Takeaways / Ý chính**, **Action Items / Việc cần làm**, and **Bookmarks / Mốc đánh dấu** against the source recording. AI can omit or invent details; a generated task is not automatically an agreed commitment.

</details>

<details>
<summary><b>04 · First-Launch Gatekeeper Guide for Ad-Hoc Signed Free Builds</b></summary>

The default build uses an **ad-hoc signature**. This is not an identified Developer ID signature, Apple notarization, an App Store review, or a malware-safety guarantee. Choosing `JUSTSAY_SIGN_IDENTITY` can select an installed Developer ID Application identity; signing alone still does not notarize a download.

For an app you have verified and trust, follow [Apple's “Safely open apps on your Mac” guidance](https://support.apple.com/en-us/102445):

1. Download only the **Public** DMG from the intended source. If the publisher supplies a SHA-256 digest, compare it with `shasum -a 256 dist/JustSay-Public.dmg`. A checksum only establishes identity relative to the trusted digest, not safety.
2. Drag the app into **Applications** and try opening it once.
3. If macOS blocks an unidentified or unnotarized app, open **System Settings → Privacy & Security**, scroll to the security message, and choose **Open Anyway**, if offered.
4. Read the warning and choose **Open** only if you are certain you trust the app. This creates an exception for that app, not permission for every app.

Do not disable Gatekeeper or remove quarantine attributes as a default installation step. If macOS says the app **will damage your computer**, identifies malware, or reports a damaged/modified download, stop and investigate or obtain a fresh trusted copy; do not force it open. Managed Macs may require your administrator's approval.

Grant Microphone, Accessibility, and optional system-capture permissions separately after launch. Approving first launch does not grant those permissions.

</details>

<details>
<summary><b>05 · Hướng dẫn sử dụng bằng Tiếng Việt</b></summary>

### Nói tự nhiên. Giữ dữ liệu trên máy.

**JustSay!** giúp bạn đọc cho máy gõ và ghi lại nội dung trao đổi trực tiếp. Sau khi tải mô hình lần đầu, tính năng chép lời chạy ngay trên Mac, không cần tài khoản hay khóa API. **Tóm tắt AI** là tùy chọn riêng: nếu chọn nhà cung cấp từ xa và bật AI, nội dung văn bản sẽ được gửi đến nhà cung cấp đó và có thể phát sinh phí.

**Bắt đầu trong vài bước**

1. Cài bản **Public**, mở ứng dụng rồi cấp **Quyền dùng Micro**. Bật **Quyền Trợ năng (Accessibility)** để dùng phím tắt toàn hệ thống và dán vào ứng dụng khác. Chỉ cấp **Quyền ghi âm hệ thống** khi cần ghi âm họp online.
2. Vào **Cài đặt → Mô hình**, tải và chọn mô hình phù hợp. Chọn **VI** khi chủ yếu nói tiếng Việt; dùng **Auto** nếu cần tự nhận diện ngôn ngữ. Mô hình có đuôi `.en` chỉ hỗ trợ tiếng Anh.
3. Đặt con trỏ vào ô nhập, **nhấn giữ Fn để nói**, rồi thả phím để chép lời và dán. Muốn dùng **Chế độ rảnh tay**, nhấn **⌥ Space** để bắt đầu và nhấn lại để kết thúc. Nếu chưa dán được, lấy lại văn bản trong **Dashboard**.
4. Chuyển **EN / VI** để đổi ngôn ngữ giao diện ngay, không cần mở lại ứng dụng. Đây là lựa chọn riêng, không thay cho ngôn ngữ nhận diện giọng nói.

**Ghi chú trực tiếp**

Chọn Micro trước khi ghi âm. Nếu giọng nói ở xa, thử **Lọc ồn & khuếch đại giọng**, nhưng vẫn nên đặt Micro gần người nói và nghe thử trước. Nhập ý cần nhớ vào **Ghi chú nhanh**; nhấn **⌘ M** để **Đánh dấu mốc**. Sau buổi trao đổi, bấm mốc thời gian để nghe lại, sửa nội dung rồi xuất Markdown. Hãy xin phép người tham gia trước khi ghi âm.

Nhãn **Người nói 1 / Người nói 2** chỉ được chia theo khoảng ngừng, không phải tính năng nhận diện giọng từng người. Kiểm tra bản ghi và đổi tên khi cần, nhất là khi có người nói chồng lên nhau.

**Tên riêng và câu chữ**

Thêm tên người, thuật ngữ và quy tắc `từ nghe được => từ mong muốn` vào **Từ điển riêng**. Dùng **Lệnh gõ tắt** cho các đoạn thường nhập. Chữ tiếng Việt được chuẩn hóa NFC để dấu hiển thị nhất quán; bạn vẫn cần soát lại tên riêng, con số và nội dung quan trọng.

**AI là lựa chọn của bạn**

Muốn giữ toàn bộ quy trình trên máy, chọn mô hình Ollama hoặc LM Studio chạy cục bộ. Chọn **Thử kết nối** trước khi bật AI. Đọc lại **Tóm tắt AI**, **Ý chính**, **Việc cần làm** và **Mốc đánh dấu**; không coi mọi việc AI đề xuất là nội dung đã thống nhất.

Nếu macOS chặn bản dựng chưa được công chứng, chỉ với bản tải đáng tin cậy: thử mở một lần, vào **Cài đặt hệ thống → Quyền riêng tư & Bảo mật (Privacy & Security) → Vẫn mở (Open Anyway)** nếu có, rồi xác nhận. Không tắt Gatekeeper. Nếu máy cảnh báo phần mềm độc hại hoặc ứng dụng bị hỏng, hãy dừng lại để kiểm tra.

*Phát triển bởi Nguyễn Thái Huy.*

</details>

## Build & verify

Install Xcode with the macOS SDK, CMake, and XcodeGen (`brew install cmake xcodegen`). Xcode 15.3 or later provides Swift 5.10 or later; the project uses Swift 5 language mode.

```sh
./scripts/setup_whisper.sh
./scripts/build_dmg.sh public     # dist/JustSay-Public.dmg
./scripts/build_dmg.sh company    # dist/JustSay-Company.dmg — local/internal only
./scripts/verify_dmgs.sh          # inspect the exact packaged Public and Company apps
```

The build script regenerates the Xcode project from `project.yml`. Both schemes target macOS 13 and request `arm64` and `x86_64`. whisper.cpp is statically linked; end users do not need CMake, Python, or a separate Whisper executable. Apple Silicon uses Metal where available, with CPU fallback; the Intel path uses CPU. A universal binary does not establish that every hardware/OS combination was physically tested.

The package verifier checks both architectures, minimum OS, bundle identifiers, required resources, signatures, and a credential-pattern scan. **A passing package check is not notarization or a complete security audit.** No published release, notarization, or passing live-device test is implied by this README or a local build. Only `dist/JustSay-Public.dmg` is intended for public release; never upload the Company DMG.

### Tests and acceptance checks

```sh
bash Tests/AudioCoreTests.sh --integration
ARCH=x86_64 bash Tests/AudioCoreTests.sh --integration  # Intel execution or Rosetta required
bash Tests/InteractionCheck.sh                        # logged-in graphical session required
python3 Tests/AIRunTests.py                           # local HTTP fixtures only
python3 docs/validate_readme.py                       # README structure, local links, SVG checks
mkdir -p build
swiftc -parse-as-library JustSay/Core/Storage/LocalStore.swift Tests/StorageSmoke.swift -o build/storage-smoke
./build/storage-smoke
```

These tests do not grant macOS permissions, record live audio, send a real API key, or paste into arbitrary apps. Before a release, separately verify live dictation into a disposable editor; microphone-only sessions and timestamp seeking; system audio plus microphone capture; UI language switching; silence/noise behavior; and launch on a physical Intel Mac and an actual macOS 13 installation. Measure motion on the target display rather than asserting a fixed frame rate.

### Company edition · local configuration only

Copy `Config/Company.xcconfig.template` to the ignored `Config/Company.xcconfig`. Set the gateway endpoint/model and optional company vocabulary/summary template. `JUSTSAY_COMPANY_POLICY_LOCK = YES` restricts remote requests to that gateway while retaining loopback models. Public builds do not include those local overrides.

Public and Company editions have separate app identifiers, preference domains, history, and Keychain services; downloaded models can be shared. The Company provider is preselected on first launch; AI remains off until enabled. Provision a fresh key in the Company's Settings using **Paste Key**, then **Test & Auto-Detect**.

**Never put an API key in xcconfig, Info.plist, source, screenshots, or a DMG.** A distributed binary is not a secret store. Keep Company configuration and `JustSay-Company.dmg` local; publish only the Public DMG after verification.

---

<p align="center">
  <b>Built by <a href="https://github.com/huy100408">Nguyen Thai Huy</a></b><br/>
  Phát triển bởi Nguyễn Thái Huy<br/>
  <a href="LICENSE">MIT License</a> · Local speech, optional AI, explicit choices.
</p>
