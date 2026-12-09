import SwiftUI

/// The engine belongs to AppState, not this view: sidebar navigation cannot stop capture.
struct RealWorldNotetakerView: View {
    @ObservedObject var state: AppState
    @ObservedObject private var live: LiveNotetakerEngine
    @Environment(\.locale) private var locale
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var follow = true
    init(state: AppState) { self.state = state; self.live = state.live }
    private func tr(_ en: String, _ vi: String) -> String { UIStrings.pair(en, vi, locale: locale) }
    var body: some View {
        VStack(spacing: 16) {
            header.fixedSize(horizontal: false, vertical: true)
            controls.fixedSize(horizontal: false, vertical: true)
            if live.unsaved {
                Text(tr("This session is not saved. Export Markdown to keep your work.", "Bản ghi chưa được lưu. Hãy xuất Markdown để giữ nội dung."))
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let error = live.error {
                HStack {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    Text(UIStrings.message(error, locale: locale)).font(.callout).textSelection(.enabled)
                    Spacer()
                    Button { live.error = nil } label: { Image(systemName: "xmark") }
                        .help(tr("Dismiss", "Đóng"))
                }.padding(10).background(.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
            }
            GeometryReader { proxy in
                HStack(alignment: .top, spacing: 9) {
                    transcript.frame(width: max(0, (proxy.size.width - 19) * 0.51))
                    Divider()
                    ScrollView { scratchpad }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }.clipped()
            }.frame(minHeight: 215)
            playback
        }
        .padding(22)
        .background(Color(nsColor: .windowBackgroundColor))
        .onAppear { live.refreshDevices() }
    }
    private var header: some View {
        HStack(alignment: .top) {
            VStack(alignment: .leading, spacing: 5) {
                Text(tr("Real-World Notetaker", "Ghi chú trực tiếp")).font(.title2.bold())
                Text(tr("Capture the room. Keep the important moments.", "Ghi lại cuộc trò chuyện, giữ trọn những ý quan trọng."))
                    .font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            Menu {
                Button(tr("New session", "Bản ghi mới")) { live.newSession() }
                Divider()
                ForEach(live.sessions) { session in
                    Button(session.title.isEmpty ? session.date.formatted(date: .abbreviated, time: .shortened) : session.title) { live.open(session) }
                }
            } label: { Label(tr("Sessions", "Bản ghi"), systemImage: "clock.arrow.circlepath") }
                .disabled(!live.canStart)
            Button { live.export(vietnamese: locale.language.languageCode?.identifier == "vi") } label: {
                Label(tr("Export", "Xuất tệp"), systemImage: "square.and.arrow.up")
            }
        }
    }
    private var controls: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Picker(tr("Microphone", "Micro"), selection: $live.selectedDevice) {
                    Text(tr("System default", "Theo hệ thống")).tag(UInt32(0))
                    ForEach(live.devices) { device in Text(device.name).tag(device.id) }
                }.frame(maxWidth: 320).disabled(live.active)
                Button { live.refreshDevices() } label: { Image(systemName: "arrow.clockwise") }
                    .help(tr("Refresh microphones", "Tìm lại Micro")).disabled(live.active)
                Spacer()
                Text(LiveSession.time(live.session.duration)).monospacedDigit().font(.title3.weight(.medium))
                Button(action: toggleRecording) {
                    Label(live.phase == .recording ? tr("Stop", "Dừng") : live.active ? tr("Please wait…", "Vui lòng đợi…") : tr("Record", "Ghi âm"), systemImage: live.phase == .recording ? "stop.fill" : "mic.fill")
                }
                .buttonStyle(.borderedProminent)
                .tint(live.phase == .recording ? .red : .accentColor)
                .disabled((live.active && live.phase != .recording) || live.isSummarizing)
            }
            HStack {
                Toggle(tr("Room Boost", "Lọc ồn & khuếch đại giọng"), isOn: $live.roomBoost).toggleStyle(.switch)
                    .help(tr("80 Hz high-pass filter and automatic voice gain", "Lọc âm trầm dưới 80 Hz và tự cân bằng âm lượng giọng nói"))
                Spacer()
                ProgressView(value: Double(live.level), total: 0.3).frame(width: 68)
                    .accessibilityLabel(tr("Microphone level", "Âm lượng Micro"))
            }
            HStack(alignment: .center, spacing: 9) {
                SpeechLanguageControl(language: $state.language).labelsHidden().controlSize(.small)
                    .fixedSize().disabled(live.active || state.selectedModel.hasSuffix(".en.bin"))
                Spacer(minLength: 0)
                Text(state.selectedModel).font(.caption.monospaced()).lineLimit(1).help(state.selectedModel)
            }
            Text(tr("Speaker labels follow pauses; edit them freely. They do not identify voices.", "Nhãn người nói được gợi ý theo khoảng ngừng, không nhận diện giọng. Bạn có thể sửa tên."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }.padding(14).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 14))
    }
    private var transcript: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(tr("Live transcript", "Chép lời trực tiếp"), systemImage: "text.bubble").font(.headline)
                Spacer()
                Toggle(tr("Follow", "Cuộn theo"), isOn: $follow).toggleStyle(.checkbox).font(.caption)
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        if live.session.turns.isEmpty && live.interim.isEmpty {
                            VStack(spacing: 12) {
                                Image(systemName: "waveform.and.mic").font(.largeTitle).foregroundStyle(.teal)
                                Text(tr("Your conversation appears here", "Cuộc trò chuyện sẽ hiện ở đây")).font(.headline)
                                Text(tr("Audio stays on this Mac. Silence is skipped before recognition.", "Âm thanh được lưu trên máy. Khoảng lặng được bỏ qua trước khi chép lời."))
                                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                            }.frame(maxWidth: .infinity).padding(.vertical, 60)
                        }
                        ForEach(live.session.turns) { turn in bubble(turn) }
                        if !live.interim.isEmpty {
                            TimelineView(.animation(minimumInterval: 0.1, paused: reduceMotion)) { context in
                                Text(live.interim).italic().foregroundStyle(.secondary).padding(12)
                                    .opacity(reduceMotion ? 1 : 0.7 + 0.25 * sin(context.date.timeIntervalSinceReferenceDate * 4))
                            }
                            .transition(.opacity)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }.padding(.trailing, 8)
                }
                .onChange(of: live.session.turns) { _ in
                    guard follow else { return }
                    withAnimation(reduceMotion ? nil : .easeOut(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: live.interim) { _ in if follow { proxy.scrollTo("bottom", anchor: .bottom) } }
            }
        }.padding(12)
    }
    private func bubble(_ turn: LiveTurn) -> some View {
        let highlighted = live.isPlaying && live.playbackTime >= turn.start && live.playbackTime < turn.end
        return VStack(alignment: .leading, spacing: 7) {
            HStack {
                TextField(tr("Speaker \(turn.speaker + 1)", "Người nói \(turn.speaker + 1)"), text: Binding(get: { live.session.speakerNames[turn.speaker] ?? "" }, set: { live.rename(speaker: turn.speaker, name: $0) }))
                    .textFieldStyle(.plain).font(.caption.weight(.semibold)).foregroundStyle(turn.speaker == 0 ? .teal : .purple)
                Spacer()
                Button { live.play(at: turn.start) } label: {
                    Label(LiveSession.time(turn.start), systemImage: "play.circle").font(.caption.monospacedDigit())
                }.buttonStyle(.plain).disabled(live.active)
                    .help(tr("Play from this moment", "Nghe từ mốc này"))
            }
            Text(turn.text).frame(maxWidth: .infinity, alignment: .leading).textSelection(.enabled)
                .onTapGesture { if !live.active { live.play(at: turn.start) } }
        }
        .padding(12)
        .background(highlighted ? Color.teal.opacity(0.16) : Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(highlighted ? Color.teal : Color.clear, lineWidth: 1))
        .tactileCard()
        .id(turn.id)
    }
    private var scratchpad: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(tr("Scratchpad", "Ghi chú nhanh"), systemImage: "square.and.pencil").font(.headline)
                Spacer()
                Button { live.pin(text: tr("Bookmark", "Mốc đánh dấu")) } label: {
                    Label(tr("Pin Moment", "Đánh dấu mốc"), systemImage: "bookmark.fill")
                }.keyboardShortcut("m", modifiers: .command).tint(.orange)
            }
            TextField(tr("Session title", "Tên bản ghi"), text: Binding(get: { live.session.title }, set: { live.session.title = $0; live.save() }))
                .textFieldStyle(.roundedBorder)
            TextEditor(text: Binding(get: { live.session.notes }, set: { value in
                live.updateNotes(live.phase == .recording ? LiveNoteStamp.edit(old: live.session.notes, new: value, time: live.session.duration) : value)
            }))
            .font(.body.monospaced()).frame(height: 97)
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(.quaternary))
            Text(tr("New lines receive a recording timestamp. Click a timestamp below to listen.", "Dòng mới được gắn mốc thời gian khi ghi âm. Bấm mốc bên dưới để nghe lại."))
                .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Array(live.session.notes.components(separatedBy: "\n").enumerated()), id: \.offset) { _, line in
                        if let time = noteTime(line) {
                            Button { live.play(at: time) } label: { Text(line).lineLimit(2).font(.caption) }
                                .buttonStyle(.plain).foregroundStyle(.teal).disabled(live.active)
                        }
                    }
                    ForEach(live.session.bookmarks) { pin in
                        HStack {
                            Button { live.play(at: pin.time) } label: {
                                Label(LiveSession.time(pin.time), systemImage: "bookmark.fill").foregroundStyle(.orange)
                            }.buttonStyle(.plain).disabled(live.active)
                            TextField(tr("Bookmark note", "Nội dung mốc"), text: Binding(get: { live.session.bookmarks.first(where: { $0.id == pin.id })?.text ?? "" }, set: { text in
                                if let i = live.session.bookmarks.firstIndex(where: { $0.id == pin.id }) { live.session.bookmarks[i].text = text; live.save() }
                            })).textFieldStyle(.plain)
                        }
                    }
                }.frame(maxWidth: .infinity, alignment: .leading)
            }.frame(maxHeight: 120)
            Divider()
            HStack {
                Label(tr("AI Summary", "Tóm tắt AI"), systemImage: "sparkles").font(.headline)
                Spacer()
                if live.isSummarizing { ProgressView().controlSize(.small) }
                Button(tr("Summarize", "Tóm tắt")) { Task { await live.summarize(using: state.summarizeLive) } }
                    .disabled(live.active || live.isSummarizing || !state.aiEnabled || live.session.turns.isEmpty)
            }
            ScrollView {
                Text(live.session.summary.isEmpty ? tr("Enable AI to create a summary after recording. The transcript is kept if AI fails.", "Bật AI để tóm tắt sau khi ghi âm. Bản chép lời vẫn được giữ nếu AI gặp lỗi.") : live.session.summary)
                    .font(.callout).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).foregroundStyle(live.session.summary.isEmpty ? .secondary : .primary)
            }.frame(minHeight: 70, maxHeight: 180)
        }.padding(12)
    }
    private var playback: some View {
        HStack(spacing: 14) {
            Button { live.isPlaying ? live.stopPlayback() : live.play() } label: {
                Image(systemName: live.isPlaying ? "pause.fill" : "play.fill")
            }.disabled(live.active || live.session.duration == 0)
                .help(tr("Play / Pause", "Phát / Tạm dừng"))
            LiveWaveform(peaks: live.session.waveform, progress: live.session.duration > 0 ? live.playbackTime / live.session.duration : 0) { fraction in
                live.seek(fraction * live.session.duration)
            }.frame(height: 44).disabled(live.active)
                .accessibilityLabel(tr("Audio timeline", "Dòng thời gian âm thanh"))
            Text("\(LiveSession.time(live.playbackTime)) / \(LiveSession.time(live.session.duration))")
                .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }.padding(12).background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 12))
    }
    private func noteTime(_ line: String) -> Double? {
        guard line.first == "[", let end = line.firstIndex(of: "]") else { return nil }
        let parts = line[line.index(after: line.startIndex)..<end].split(separator: ":").compactMap { Double($0) }
        guard parts.count == 2 else { return nil }
        return parts[0] * 60 + parts[1]
    }
    private func toggleRecording() {
        if live.phase == .recording {
            Task {
                await live.stop()
                if state.aiEnabled { await live.summarize(using: state.summarizeLive) }
            }
        } else {
            guard state.models.installed(state.selectedModel) else {
                live.error = tr("Download and select a model in Settings → Models.", "Tải và chọn mô hình trong Cài đặt → Mô hình."); return
            }
            guard state.beginLiveCapture() else {
                live.error = tr("Another audio operation is active.", "Một tác vụ âm thanh khác đang chạy."); return
            }
            let model = state.models.url(for: state.selectedModel)
            let language = state.languageForModel
            let prompt = DictionarySnippetEngine.prompt(vocabulary: state.vocabulary)
            Task { await live.start(model: model, language: language, prompt: prompt, release: { state.endLiveCapture() }) }
        }
    }
}

private struct LiveWaveform: View {
    let peaks: [Float]
    let progress: Double
    let seek: (Double) -> Void
    var body: some View {
        GeometryReader { geometry in
            Canvas { context, size in
                let count = max(1, min(peaks.count, Int(size.width / 3)))
                for index in 0..<count {
                    let lower = index * peaks.count / count
                    let upper = max(lower + 1, (index + 1) * peaks.count / count)
                    let peak = peaks.isEmpty ? Float(0) : peaks[lower..<min(upper, peaks.count)].max() ?? 0
                    let height = max(2, CGFloat(min(1, peak * 3)) * size.height)
                    let x = CGFloat(index) / CGFloat(count) * size.width
                    let rect = CGRect(x: x, y: (size.height - height) / 2, width: max(1, size.width / CGFloat(count) - 1), height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: 1), with: .color(Double(index) / Double(count) <= progress ? .teal : .secondary.opacity(0.35)))
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in seek(max(0, min(1, value.location.x / max(1, geometry.size.width)))) })
            .accessibilityElement().accessibilityValue("\(Int(progress * 100))%")
            .accessibilityAdjustableAction { direction in seek(max(0, min(1, progress + (direction == .increment ? 0.05 : -0.05)))) }
        }
    }
}
