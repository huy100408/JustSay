import Foundation
import AVFoundation

/// Conversion state is confined to the callback's queue (or protected by its owner).
final class AudioResampler {
    private let converter: AVAudioConverter
    static let format = AVAudioFormat(standardFormatWithSampleRate: 16000, channels: 1)!
    init(format: AVAudioFormat) throws {
        guard format.sampleRate > 0, format.channelCount > 0,
              let converter = AVAudioConverter(from: format, to: Self.format) else { throw AudioError.invalidFormat }
        converter.primeMethod = .none
        self.converter = converter
    }
    func convert(_ input: AVAudioPCMBuffer) throws -> [Float] {
        guard input.frameLength > 0 else { return [] }
        let capacity = AVAudioFrameCount(ceil(Double(input.frameLength) * 16000 / input.format.sampleRate)) + 64
        guard let output = AVAudioPCMBuffer(pcmFormat: Self.format, frameCapacity: capacity) else { throw AudioError.invalidFormat }
        var offset: AVAudioFrameCount = 0
        var error: NSError?
        let status = converter.convert(to: output, error: &error) { requested, status in
            guard offset < input.frameLength else { status.pointee = .noDataNow; return nil }
            let count = min(requested, input.frameLength - offset)
            let slice = AVAudioPCMBuffer(pcmFormat: input.format, frameCapacity: count)!
            slice.frameLength = count
            let source = UnsafeMutableAudioBufferListPointer(input.mutableAudioBufferList)
            let target = UnsafeMutableAudioBufferListPointer(slice.mutableAudioBufferList)
            let bytesPerFrame = Int(input.format.streamDescription.pointee.mBytesPerFrame)
            for index in 0..<source.count {
                target[index].mData!.copyMemory(from: source[index].mData!.advanced(by: Int(offset) * bytesPerFrame), byteCount: Int(count) * bytesPerFrame)
            }
            offset += count
            status.pointee = .haveData
            return slice
        }
        if let error { throw error }
        guard status != .error else { throw AudioError.conversionFailed }
        return Array(UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength)))
    }
}

enum AudioPCM {
    static func read(file url: URL) throws -> [Float] {
        var samples: [Float] = []
        try readChunks(file: url, sampleLimit: 16_000 * 60) { samples.append(contentsOf: $0) }
        return samples
    }
    static func readChunks(file url: URL, sampleLimit: Int, consume: ([Float]) throws -> Void) throws {
        guard sampleLimit > 0 else { throw AudioError.invalidFormat }
        let file = try AVAudioFile(forReading: url)
        guard let converter = AVAudioConverter(from: file.processingFormat, to: AudioResampler.format),
              let input = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 8192),
              let output = AVAudioPCMBuffer(pcmFormat: AudioResampler.format, frameCapacity: 8192) else { throw AudioError.invalidFormat }
        var samples: [Float] = []
        var reachedEnd = false
        var readError: Error?
        while !reachedEnd {
            try Task.checkCancellation()
            var conversionError: NSError?
            let status = converter.convert(to: output, error: &conversionError) { requested, status in
                do {
                    guard file.framePosition < file.length else { status.pointee = .endOfStream; return nil }
                    try file.read(into: input, frameCount: min(requested, input.frameCapacity))
                    if input.frameLength == 0 { status.pointee = .endOfStream; return nil }
                    status.pointee = .haveData
                    return input
                } catch { readError = error; status.pointee = .endOfStream; return nil }
            }
            if let readError { throw readError }
            if let conversionError { throw conversionError }
            if status == .error { throw AudioError.conversionFailed }
            let converted = UnsafeBufferPointer(start: output.floatChannelData![0], count: Int(output.frameLength))
            var index = 0
            while index < converted.count {
                let end = index + min(converted.count - index, sampleLimit - samples.count)
                samples.append(contentsOf: converted[index..<end])
                if samples.count == sampleLimit { try consume(samples); samples.removeAll(keepingCapacity: true) }
                index = end
            }
            reachedEnd = status == .endOfStream
        }
        if !samples.isEmpty { try consume(samples) }
    }
    static func write(samples: [Float], to url: URL) throws {
        let file = try AVAudioFile(forWriting: url, settings: AudioResampler.format.settings)
        try append(samples: samples, to: file)
    }
    static func append(samples: [Float], to file: AVAudioFile) throws {
        for offset in stride(from: 0, to: samples.count, by: 8192) {
            let count = min(8192, samples.count - offset)
            let buffer = AVAudioPCMBuffer(pcmFormat: AudioResampler.format, frameCapacity: AVAudioFrameCount(count))!
            buffer.frameLength = AVAudioFrameCount(count)
            samples.withUnsafeBufferPointer { source in
                buffer.floatChannelData![0].update(from: source.baseAddress!.advanced(by: offset), count: count)
            }
            try file.write(from: buffer)
        }
    }
}

enum AudioError: LocalizedError {
    case invalidFormat, conversionFailed, microphonePermission, screenPermission, alreadyRecording, notRecording, noDisplay, streamStopped(String)
    var errorDescription: String? {
        switch self {
        case .invalidFormat: "No usable audio input format is available."
        case .conversionFailed: "Audio conversion failed."
        case .microphonePermission: "Allow microphone access in System Settings → Privacy & Security → Microphone."
        case .screenPermission: "Allow screen recording in System Settings → Privacy & Security → Screen Recording, then relaunch."
        case .alreadyRecording: "Audio capture is already running."
        case .notRecording: "No meeting recording is running."
        case .noDisplay: "No display is available for system audio capture."
        case .streamStopped(let reason): "System audio capture stopped: \(reason)"
        }
    }
}
