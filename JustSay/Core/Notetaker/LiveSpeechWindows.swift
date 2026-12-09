import Foundation

struct LiveSpeechWindow: Sendable {
    var samples: [Float]
    var start: Double
    var speaker: Int
}

/// 20 ms RMS/ZCR gate. Three-second windows, 500 ms overlap, 1.2 s turn gap.
/// This is conservative energy VAD, not neural speech classification.
struct LiveSpeechWindows: Sendable {
    private var remainder: [Float] = []
    private var buffer: [Float] = []
    private var position = 0
    private var beginning = 0
    private var silence = 0
    private var speechFrames = 0
    private var active = false
    private var speaker = 0
    private var needsNewTurn = false
    private var newSamples = 0
    static func isVoice(_ values: [Float]) -> Bool {
        guard values.count > 1, values.allSatisfy(\.isFinite) else { return false }
        let rms = sqrt(values.reduce(Float(0)) { $0 + $1 * $1 } / Float(values.count))
        let crossings = zip(values, values.dropFirst()).filter { ($0 < 0) != ($1 < 0) }.count
        let zcr = Double(crossings) / Double(values.count - 1)
        return rms >= 0.003 && zcr >= 0.003 && zcr <= 0.45
    }
    mutating func append(_ samples: [Float]) -> [LiveSpeechWindow] {
        remainder.append(contentsOf: samples)
        var result: [LiveSpeechWindow] = []
        var offset = 0
        while offset + 320 <= remainder.count {
            let frame = Array(remainder[offset..<offset + 320]); offset += 320
            let voiced = Self.isVoice(frame)
            if voiced && !active {
                if needsNewTurn { speaker = (speaker + 1) % 2; needsNewTurn = false }
                active = true; beginning = position
            }
            if active {
                buffer += frame; newSamples += frame.count
                if voiced { silence = 0; speechFrames += 1 } else { silence += frame.count }
                if silence >= 19200 {
                    if speechFrames >= 5, newSamples > silence {
                        let trimmed = Array(buffer.prefix(max(0, buffer.count - silence)))
                        if !trimmed.isEmpty { result.append(LiveSpeechWindow(samples: trimmed, start: Double(beginning) / 16000, speaker: speaker)) }
                    }
                    buffer = []; active = false; speechFrames = 0; silence = 0; newSamples = 0; needsNewTurn = true
                } else if buffer.count >= 48000 {
                    if speechFrames >= 5 { result.append(LiveSpeechWindow(samples: buffer, start: Double(beginning) / 16000, speaker: speaker)) }
                    buffer = Array(buffer.suffix(8000)); beginning = position + 320 - 8000
                    speechFrames = Self.isVoice(buffer) ? 25 : 0; newSamples = 0
                }
            }
            position += 320
        }
        remainder.removeFirst(offset)
        return result
    }
    mutating func finish() -> [LiveSpeechWindow] {
        let trailing = remainder
        remainder = []
        if active { buffer += trailing; newSamples += trailing.count }
        defer { buffer = []; active = false; speechFrames = 0; newSamples = 0 }
        guard speechFrames >= 5, newSamples > silence else { return [] }
        let trimmed = Array(buffer.prefix(max(0, buffer.count - silence)))
        guard !trimmed.isEmpty else { return [] }
        return [LiveSpeechWindow(samples: trimmed, start: Double(beginning) / 16000, speaker: speaker)]
    }
}
