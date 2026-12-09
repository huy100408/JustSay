import Foundation
import AVFoundation

@MainActor final class AudioCaptureManager {
    private var engine: AVAudioEngine?
    private var sink: MicrophoneSamples?
    private(set) var lastError: Error?
    init() {}
    /// Callers obtain microphone permission explicitly before starting capture.
    /// This core never opens a system permission dialog on its own.
    func start(meter: @escaping @Sendable (Float) -> Void) throws {
        try start(meter: meter, spectrum: nil)
    }
    func start(meter: @escaping @Sendable (Float) -> Void, spectrum: (@Sendable ([Float]) -> Void)?) throws {
        guard engine == nil else { throw AudioError.alreadyRecording }
        guard AVCaptureDevice.authorizationStatus(for: .audio) == .authorized else { throw AudioError.microphonePermission }
        let engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let sink = try MicrophoneSamples(format: format, meter: meter, spectrum: spectrum)
        input.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in sink.append(buffer) }
        do {
            engine.prepare()
            try engine.start()
            self.engine = engine
            self.sink = sink
            lastError = nil
        } catch {
            input.removeTap(onBus: 0)
            engine.stop()
            throw error
        }
    }
    func stop() -> [Float] {
        guard let engine, let sink else { return [] }
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
        self.engine = nil
        self.sink = nil
        let result = sink.finish()
        lastError = result.error
        return result.samples
    }
}

private final class MicrophoneSamples: @unchecked Sendable {
    private let lock = NSLock()
    private let converter: AudioResampler
    private let meter: @Sendable (Float) -> Void
    private let spectrum: (@Sendable ([Float]) -> Void)?
    private var samples: [Float] = []
    private var error: Error?
    private var finished = false
    init(format: AVAudioFormat, meter: @escaping @Sendable (Float) -> Void, spectrum: (@Sendable ([Float]) -> Void)?) throws {
        converter = try AudioResampler(format: format)
        self.meter = meter
        self.spectrum = spectrum
    }
    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        guard !finished else { lock.unlock(); return }
        let values: [Float]
        do { values = try converter.convert(buffer); samples.append(contentsOf: values) }
        catch { self.error = error; lock.unlock(); return }
        lock.unlock()
        let meanSquare = values.reduce(Float(0)) { $0 + $1 * $1 } / Float(max(1, values.count))
        meter(min(1, sqrt(meanSquare)))
        spectrum?(AudioSpectrum.bands(for: values))
    }
    func finish() -> (samples: [Float], error: Error?) {
        lock.lock(); defer { lock.unlock() }
        finished = true
        return (samples, error)
    }
}
