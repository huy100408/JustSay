import AVFoundation
import AudioToolbox
import CoreAudio
import Foundation

enum LiveAudioProcessing {
    static func roomEQ(enabled: Bool) -> AVAudioUnitEQ {
        let eq = AVAudioUnitEQ(numberOfBands: 1)
        eq.bands[0].filterType = .highPass
        eq.bands[0].frequency = 80
        eq.bands[0].bypass = false
        eq.bypass = !enabled
        return eq
    }
}

struct LiveInputDevice: Identifiable, Hashable {
    let id: AudioDeviceID
    let name: String
    static func available() -> [LiveInputDevice] {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDevices, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size) == noErr else { return [] }
        var devices = [AudioDeviceID](repeating: 0, count: Int(size) / MemoryLayout<AudioDeviceID>.size)
        let status = devices.withUnsafeMutableBytes { AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, $0.baseAddress!) }
        guard status == noErr else { return [] }
        return devices.compactMap { device in
            var streams = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyStreams, mScope: kAudioDevicePropertyScopeInput, mElement: kAudioObjectPropertyElementMain)
            var streamSize: UInt32 = 0
            guard AudioObjectGetPropertyDataSize(device, &streams, 0, nil, &streamSize) == noErr, streamSize > 0 else { return nil }
            var nameAddress = AudioObjectPropertyAddress(mSelector: kAudioObjectPropertyName, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            var name: CFString = "Microphone" as CFString
            var nameSize = UInt32(MemoryLayout<CFString>.size)
            let nameStatus = withUnsafeMutablePointer(to: &name) { pointer in
                AudioObjectGetPropertyData(device, &nameAddress, 0, nil, &nameSize, pointer)
            }
            guard nameStatus == noErr else { return nil }
            return LiveInputDevice(id: device, name: name as String)
        }
    }
}

struct LiveAudioSnapshot {
    var windows: [LiveSpeechWindow]
    var duration: Double
    var level: Float
    var waveform: [Float]
    var error: Error?
}

/// Serializes conversion / AAC writing outside the main actor. Never retains full-session PCM.
final class LiveAudioSink: @unchecked Sendable {
    private let lock = NSLock()
    private let converter: AudioResampler
    private var file: AVAudioFile?
    private let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
    private var gate = LiveSpeechWindows()
    private var pending: [LiveSpeechWindow] = []
    private var frames = 0
    private var level: Float = 0
    private var peaks: [Float] = []
    private var peakStride = 1600
    private var peakSamples = 0
    private var peak: Float = 0
    private var gain: Float = 1
    private var boost: Bool
    private var ended = false
    private var error: Error?
    init(format: AVAudioFormat, destination: URL, boost: Bool) throws {
        converter = try AudioResampler(format: format)
        self.boost = boost
        file = try AVAudioFile(forWriting: destination, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32000], commonFormat: .pcmFormatFloat32, interleaved: false)
    }
    func setBoost(_ enabled: Bool) { lock.lock(); boost = enabled; lock.unlock() }
    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock(); defer { lock.unlock() }
        guard !ended, error == nil else { return }
        do {
            var values = try converter.convert(buffer)
            guard !values.isEmpty else { return }
            // Gate on unamplified signal: gain must not turn room noise into speech.
            pending += gate.append(values)
            guard pending.count <= 20 else { throw LiveCaptureError.backlog }
            let rms = sqrt(values.reduce(Float(0)) { $0 + $1 * $1 } / Float(values.count))
            let target: Float = boost && rms > 0.003 ? min(8, 0.12 / max(0.003, rms)) : 1
            gain = gain * 0.8 + target * 0.2
            if boost { values = values.map { max(-0.98, min(0.98, $0 * gain)) } }
            level = min(1, rms * (boost ? gain : 1))
            for value in values {
                peak = max(peak, abs(value)); peakSamples += 1
                if peakSamples >= peakStride {
                    peaks.append(peak); peak = 0; peakSamples = 0
                    if peaks.count >= 1200 {
                        peaks = stride(from: 0, to: peaks.count, by: 2).map { max(peaks[$0], peaks[$0 + 1]) }
                        peakStride *= 2
                    }
                }
            }
            let pcm = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(values.count))!
            pcm.frameLength = pcm.frameCapacity
            values.withUnsafeBufferPointer { pcm.floatChannelData![0].update(from: $0.baseAddress!, count: $0.count) }
            try file?.write(from: pcm)
            frames += values.count
        } catch { self.error = error }
    }
    func snapshot() -> LiveAudioSnapshot {
        lock.lock(); defer { lock.unlock() }
        return takeSnapshot()
    }
    private func takeSnapshot() -> LiveAudioSnapshot {
        defer { pending = [] }
        let windows = pending.map { window -> LiveSpeechWindow in
            guard boost else { return window }
            var amplified = window
            amplified.samples = window.samples.map { max(-0.98, min(0.98, $0 * gain)) }
            return amplified
        }
        return LiveAudioSnapshot(windows: windows, duration: Double(frames) / 16000, level: level, waveform: peaks + (peakSamples > 0 ? [peak] : []), error: error)
    }
    func finish() -> LiveAudioSnapshot {
        lock.lock(); defer { lock.unlock() }
        if !ended { pending += gate.finish(); ended = true; file = nil }
        return takeSnapshot()
    }
}

enum LiveCaptureError: LocalizedError {
    case permission, input, device(OSStatus), backlog, busy
    var errorDescription: String? {
        switch self {
        case .permission: return "Microphone access is required. / Cần cấp quyền dùng Micro."
        case .input: return "Microphone unavailable. / Không tìm thấy Micro."
        case .device(let code): return "Microphone selection failed (\(code)). / Không chọn được Micro."
        case .backlog: return "Transcription cannot keep up. Recording stopped safely; select a faster model. / Chép lời không theo kịp. Đã dừng ghi âm an toàn; hãy chọn mô hình nhẹ hơn."
        case .busy: return "A recording is already active. / Đang có bản ghi âm khác."
        }
    }
}
