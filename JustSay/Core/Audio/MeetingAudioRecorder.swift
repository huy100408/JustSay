import Foundation
import AVFoundation
import ScreenCaptureKit
import CoreMedia
import CoreGraphics

@MainActor final class MeetingAudioRecorder {
    private var stream: SCStream?
    private var engine: AVAudioEngine?
    private var output: MeetingCaptureOutput?
    private var destination: URL?
    private var scratch: URL?
    private var busy = false
    private(set) var lastWarning: String?
    init() {}

    /// Requires pre-authorized microphone and screen recording; never prompts.
    func start(in directory: URL) async throws {
        guard !busy else { throw AudioError.alreadyRecording }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw AudioError.microphonePermission }
        guard CGPreflightScreenCaptureAccess() else { throw AudioError.screenPermission }
        busy = true
        lastWarning = nil
        var localEngine: AVAudioEngine?
        var localStream: SCStream?
        var localOutput: MeetingCaptureOutput?
        var localScratch: URL?
        var localTapInstalled = false
        do {
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            try Task.checkCancellation()
            guard let display = content.displays.first else { throw AudioError.noDisplay }
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let id = UUID().uuidString
            let scratch = directory.appendingPathComponent(".meeting-\(id)", isDirectory: true)
            try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
            localScratch = scratch
            let engine = AVAudioEngine()
            localEngine = engine
            let inputFormat = engine.inputNode.outputFormat(forBus: 0)
            let epoch = CMClockGetTime(CMClockGetHostTimeClock()).seconds
            let output = try MeetingCaptureOutput(directory: scratch, microphoneFormat: inputFormat, epoch: epoch)
            localOutput = output
            let configuration = SCStreamConfiguration()
            configuration.capturesAudio = true
            configuration.excludesCurrentProcessAudio = true
            configuration.sampleRate = 48000
            configuration.channelCount = 2
            configuration.width = 2
            configuration.height = 2
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: 1)
            let filter = SCContentFilter(display: display, excludingWindows: [])
            let stream = SCStream(filter: filter, configuration: configuration, delegate: output)
            localStream = stream
            try stream.addStreamOutput(output, type: .audio, sampleHandlerQueue: output.queue)
            engine.inputNode.installTap(onBus: 0, bufferSize: 2048, format: inputFormat) { buffer, time in
                output.microphone(buffer, time: time)
            }
            localTapInstalled = true
            engine.prepare()
            try engine.start()
            try await stream.startCapture()
            try Task.checkCancellation()
            self.stream = stream
            self.engine = engine
            self.output = output
            self.scratch = scratch
            self.destination = directory.appendingPathComponent("Meeting-\(id).wav")
        } catch {
            if let localEngine {
                if localTapInstalled { localEngine.inputNode.removeTap(onBus: 0) }
                localEngine.stop()
            }
            if let localStream { try? await localStream.stopCapture() }
            localOutput?.close()
            if let localScratch { try? FileManager.default.removeItem(at: localScratch) }
            busy = false
            throw error
        }
    }

    func stop() async throws -> URL {
        guard let stream, let engine, let output, let scratch, let destination else { throw AudioError.notRecording }
        // Clear first so a second stop cannot race the asynchronous stream shutdown.
        self.stream = nil; self.engine = nil; self.output = nil
        self.scratch = nil; self.destination = nil
        defer { busy = false }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        var stopError: Error?
        do { try await stream.stopCapture() } catch { stopError = error }
        await withCheckedContinuation { continuation in
            output.queue.async { continuation.resume() }
        }
        output.close()
        if let error = output.failure ?? stopError { lastWarning = error.localizedDescription }
        do {
            try await Task.detached(priority: .userInitiated) {
                try MeetingAudioMixer.mix(microphone: scratch.appendingPathComponent("microphone.wav"),
                                          system: scratch.appendingPathComponent("system.wav"), to: destination)
            }.value
            try? FileManager.default.removeItem(at: scratch)
            return destination
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw RecoveryError(tracks: scratch, cause: error)
        }
    }
    private struct RecoveryError: LocalizedError {
        let tracks: URL
        let cause: Error
        var errorDescription: String? { "Could not mix the recording. Source tracks retained at \(tracks.path). \(cause.localizedDescription)" }
    }
}

private final class MeetingCaptureOutput: NSObject, SCStreamOutput, SCStreamDelegate, @unchecked Sendable {
    let queue = DispatchQueue(label: "JustSay.meeting.system-audio")
    private let lock = NSLock()
    private let epoch: Double
    private var microphoneTrack: TimestampedAudioTrack?
    private var systemTrack: TimestampedAudioTrack?
    private var micConverter: AudioResampler
    private var systemConverter: AudioResampler?
    private var systemFormat: AVAudioFormat?
    private var storedFailure: Error?
    private var closed = false
    var failure: Error? { lock.lock(); defer { lock.unlock() }; return storedFailure }
    init(directory: URL, microphoneFormat: AVAudioFormat, epoch: Double) throws {
        self.epoch = epoch
        micConverter = try AudioResampler(format: microphoneFormat)
        microphoneTrack = try TimestampedAudioTrack(url: directory.appendingPathComponent("microphone.wav"))
        systemTrack = try TimestampedAudioTrack(url: directory.appendingPathComponent("system.wav"))
    }
    func microphone(_ buffer: AVAudioPCMBuffer, time: AVAudioTime) {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        do {
            let timestamp = time.isHostTimeValid ? AVAudioTime.seconds(forHostTime: time.hostTime) : CMClockGetTime(CMClockGetHostTimeClock()).seconds
            try microphoneTrack?.append(try micConverter.convert(buffer), at: timestamp - epoch)
        } catch { storedFailure = error }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer, of type: SCStreamOutputType) {
        guard type == .audio, CMSampleBufferDataIsReady(sampleBuffer),
              let description = CMSampleBufferGetFormatDescription(sampleBuffer) else { return }
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        do {
            let format = AVAudioFormat(cmAudioFormatDescription: description)
            let count = CMSampleBufferGetNumSamples(sampleBuffer)
            guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(count)) else { return }
            buffer.frameLength = AVAudioFrameCount(count)
            let status = CMSampleBufferCopyPCMDataIntoAudioBufferList(sampleBuffer, at: 0, frameCount: Int32(count), into: buffer.mutableAudioBufferList)
            guard status == noErr else { throw AudioError.conversionFailed }
            if systemFormat != format {
                systemConverter = try AudioResampler(format: format)
                systemFormat = format
            }
            let time = CMSampleBufferGetPresentationTimeStamp(sampleBuffer).seconds
            try systemTrack?.append(try systemConverter!.convert(buffer), at: time - epoch)
        } catch { storedFailure = error }
    }
    func stream(_ stream: SCStream, didStopWithError error: Error) {
        lock.lock(); defer { lock.unlock() }
        storedFailure = AudioError.streamStopped(error.localizedDescription)
    }
    func close() {
        lock.lock(); defer { lock.unlock() }
        closed = true
        microphoneTrack = nil
        systemTrack = nil
    }
}

/// Disk-backed timeline: silence pads late source starts and source drop-outs.
private final class TimestampedAudioTrack {
    let file: AVAudioFile
    init(url: URL) throws { file = try AVAudioFile(forWriting: url, settings: AudioResampler.format.settings) }
    func append(_ samples: [Float], at seconds: Double) throws {
        guard seconds.isFinite, seconds >= -1, seconds < 7 * 24 * 3600 else { throw AudioError.conversionFailed }
        let position = AVAudioFramePosition(max(0, seconds) * 16000)
        var gap = max(0, position - file.framePosition)
        while gap > 0 {
            let count = Int(min(gap, 8192))
            try AudioPCM.append(samples: [Float](repeating: 0, count: count), to: file)
            gap -= Int64(count)
        }
        let overlap = Int(max(0, file.framePosition - position))
        if overlap < samples.count { try AudioPCM.append(samples: Array(samples.dropFirst(overlap)), to: file) }
    }
}

enum MeetingAudioMixer {
    /// Streaming bounded-memory mix; each source gets equal headroom.
    static func mix(microphone: URL, system: URL, to destination: URL) throws {
        let microphone = try AVAudioFile(forReading: microphone)
        let system = try AVAudioFile(forReading: system)
        let output = try AVAudioFile(forWriting: destination, settings: AudioResampler.format.settings)
        let mic = AVAudioPCMBuffer(pcmFormat: microphone.processingFormat, frameCapacity: 8192)!
        let sys = AVAudioPCMBuffer(pcmFormat: system.processingFormat, frameCapacity: 8192)!
        let mixed = AVAudioPCMBuffer(pcmFormat: AudioResampler.format, frameCapacity: 8192)!
        while microphone.framePosition < microphone.length || system.framePosition < system.length {
            try Task.checkCancellation()
            mic.frameLength = 0
            sys.frameLength = 0
            if microphone.framePosition < microphone.length {
                try microphone.read(into: mic, frameCount: AVAudioFrameCount(min(8192, microphone.length - microphone.framePosition)))
            }
            if system.framePosition < system.length {
                try system.read(into: sys, frameCount: AVAudioFrameCount(min(8192, system.length - system.framePosition)))
            }
            let count = max(mic.frameLength, sys.frameLength)
            mixed.frameLength = count
            for i in 0..<Int(count) {
                let a: Float = i < Int(mic.frameLength) ? mic.floatChannelData![0][i] : 0
                let b: Float = i < Int(sys.frameLength) ? sys.floatChannelData![0][i] : 0
                mixed.floatChannelData![0][i] = max(-1, min(1, 0.5 * (a + b)))
            }
            try output.write(from: mixed)
        }
    }
}
