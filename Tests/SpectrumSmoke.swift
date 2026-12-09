import Foundation

@main struct SpectrumSmoke {
    static func main() {
        let silence = AudioSpectrum.bands(for: Array(repeating: 0, count: 512))
        precondition(silence.count == 24 && silence.allSatisfy { $0 == 0 })
        let impulse = (0..<512).map { Float(sin(2 * Double.pi * 1_000 * Double($0) / 16_000)) }
        let bands = AudioSpectrum.bands(for: impulse)
        let peak = bands.enumerated().max { $0.element < $1.element }!
        precondition(peak.offset >= 10 && peak.offset <= 19 && peak.element > 0.70)
        precondition(bands.allSatisfy { $0.isFinite && (0...1).contains($0) })
        print("Spectrum tests passed: 24 bands, silence, 1 kHz peak, finite levels")
    }
}
