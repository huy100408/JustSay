import Foundation

/// A Hann-windowed radix-2 FFT. The caller provides mono 16 kHz PCM.
enum AudioSpectrum {
    static let count = 24
    private static let size = 512
    private static let window = (0..<size).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(size - 1))) }
    private static let edges = (0...count).map { Int((2 * pow(128.0, Double($0) / Double(count))).rounded()) }
    private static let reverse = (0..<size).map { i in (0..<9).reduce(0) { ($0 << 1) | ((i >> $1) & 1) } }
    private static let twiddles = (0..<(size / 2)).map { i in
        let angle = -2 * Double.pi * Double(i) / Double(size)
        return (Float(cos(angle)), Float(sin(angle)))
    }

    static func bands(for samples: [Float]) -> [Float] {
        let input = samples.suffix(size)
        var re = [Float](repeating: 0, count: size)
        var im = re
        for (i, sample) in input.enumerated() where sample.isFinite { re[reverse[i]] = sample * window[i] }
        var width = 2
        while width <= size {
            let half = width / 2, strideSize = size / width
            for offset in stride(from: 0, to: size, by: width) {
                for j in 0..<half {
                    let a = offset + j, b = a + half
                    let (cosine, sine) = twiddles[j * strideSize]
                    let real = re[b] * cosine - im[b] * sine
                    let imaginary = re[b] * sine + im[b] * cosine
                    re[b] = re[a] - real; im[b] = im[a] - imaginary
                    re[a] += real; im[a] += imaginary
                }
            }
            width *= 2
        }
        return (0..<count).map { band in
            var peak: Float = 0
            let start = edges[band]
            for bin in start..<max(start + 1, edges[band + 1]) { peak = max(peak, hypotf(re[bin], im[bin])) }
            let db = 20 * log10f(max(0.00001, peak * 4 / Float(size)))
            return min(1, max(0, (db + 58) / 58))
        }
    }
}
