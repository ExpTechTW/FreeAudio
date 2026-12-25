import Accelerate
import Foundation

/// Loudness as broadcasters and streaming services measure it: ITU-R BS.1770 with EBU R 128's time scales (Tech 3341)
/// and loudness range (Tech 3342), with the true peak between samples and how the two channels relate.
struct LoudnessMeter {
    struct Channel: Equatable {
        /// Fast-falling peak and slower average level, in dBFS.
        var peak: Double = LoudnessMeter.silence
        var average: Double = LoudnessMeter.silence
    }

    struct Reading: Equatable {
        /// LUFS over the last 0.4 s and 3 s; `nil` until there's that much sound, or while it's silent.
        var momentary: Double?
        var shortTerm: Double?
        /// LUFS since the start or the last reset, without the quiet parts.
        var integrated: Double?
        /// LU between the quiet and the loud passages.
        var range: Double?
        /// The highest level reached, between samples too, in dBTP.
        var truePeak: Double?
        var left = Channel(), right = Channel()
        /// 1 for mono, 0 for unrelated channels, -1 for channels that cancel out.
        var correlation: Double?
        /// How long it has measured, in seconds.
        var seconds = 0.0

        /// Peak to loudness ratio: how much room the music's peaks have above its loudness. Heavily compressed masters
        /// are around 8, open ones above 14.
        var peakToLoudness: Double? { integrated.flatMap { loudness in truePeak.map { $0 - loudness } } }
    }

    static let silence = -120.0
    /// Blocks quieter than this never count, in LUFS.
    private static let gate = -70.0

    private(set) var reading = Reading()
    let sampleRate: Double

    private var weighting: [Biquad]
    /// A tenth of a second: how far one measuring block starts after the one before it.
    private let step: Int
    private var stepEnergy = 0.0
    private var stepFrames = 0
    /// Mean squares of the last 3 seconds' steps, oldest first.
    private var steps: [Double] = []
    private var blocks = Histogram(), passages = Histogram()
    private var truePeak: Float = 0
    private var truePeaks: (left: TruePeak, right: TruePeak)
    private var peaks = SIMD2<Double>.zero, averages = SIMD2<Double>.zero
    private var products = (both: 0.0, left: 0.0, right: 0.0)

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        step = max(Int((sampleRate / 10).rounded()), 1)
        weighting = Biquad.kWeighting(sampleRate: sampleRate)
        truePeaks = (TruePeak(sampleRate: sampleRate), TruePeak(sampleRate: sampleRate))
    }

    /// Starts over, so nothing that played before counts.
    mutating func reset() { self = LoudnessMeter(sampleRate: sampleRate) }

    mutating func process(_ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, frames: Int) {
        guard frames > 0 else { return }
        var (first, second) = (weighting[0], weighting[1])
        for i in 0..<frames {
            let x = second.process(first.process(SIMD2(Double(left[i]), Double(right[i]))))
            stepEnergy += (x * x).sum()
            stepFrames += 1
            if stepFrames == step { finishStep() }
        }
        first.settle()
        second.settle()
        (weighting[0], weighting[1]) = (first, second)

        truePeak = max(truePeak, truePeaks.left.process(left, frames: frames), truePeaks.right.process(right, frames: frames))
        if truePeak > 0 { reading.truePeak = 20 * log10(Double(truePeak)) }
        reading.seconds += Double(frames) / sampleRate
        measureChannels(left, right, frames: frames)
    }

    private mutating func finishStep() {
        steps.append(stepEnergy / Double(stepFrames))
        if steps.count > 30 { steps.removeFirst() }
        (stepEnergy, stepFrames) = (0, 0)
        func loudness(ofLast count: Int) -> Double? {
            guard steps.count >= count else { return nil }
            return Self.loudness(steps.suffix(count).reduce(0, +) / Double(count))
        }
        let momentary = loudness(ofLast: 4), shortTerm = loudness(ofLast: 30)
        reading.momentary = momentary.flatMap { $0 > Self.gate ? $0 : nil }
        reading.shortTerm = shortTerm.flatMap { $0 > Self.gate ? $0 : nil }
        if let level = reading.momentary {
            blocks.add(level)
            reading.integrated = blocks.mean(above: (blocks.mean(above: Self.gate) ?? Self.gate) - 10)
        }
        if let level = reading.shortTerm {
            passages.add(level)
            reading.range = passages.spread(above: (passages.mean(above: Self.gate) ?? Self.gate) - 20)
        }
    }

    private mutating func measureChannels(_ left: UnsafePointer<Float>, _ right: UnsafePointer<Float>, frames: Int) {
        let count = vDSP_Length(frames), elapsed = Double(frames) / sampleRate
        var peak = (left: Float(0), right: Float(0)), square = (left: Float(0), right: Float(0)), both: Float = 0
        vDSP_maxmgv(left, 1, &peak.left, count)
        vDSP_maxmgv(right, 1, &peak.right, count)
        vDSP_svesq(left, 1, &square.left, count)
        vDSP_svesq(right, 1, &square.right, count)
        vDSP_dotpr(left, 1, right, 1, &both, count)
        // Peaks fall 20 dB in 1.5 s, as on a programme meter; averages and the correlation follow over 0.3 s.
        let fall = pow(10, -elapsed / 1.5), keep = exp(-elapsed / 0.3)
        peaks = SIMD2(max(Double(peak.left), peaks.x * fall), max(Double(peak.right), peaks.y * fall))
        let squares = SIMD2(Double(square.left), Double(square.right)) / Double(frames)
        averages = averages * keep + squares * (1 - keep)
        products = (products.both * keep + Double(both), products.left * keep + Double(square.left), products.right * keep + Double(square.right))
        func decibels(_ power: Double) -> Double { max(10 * log10(max(power, 1e-12)), Self.silence) }
        reading.left = Channel(peak: decibels(peaks.x * peaks.x), average: decibels(averages.x))
        reading.right = Channel(peak: decibels(peaks.y * peaks.y), average: decibels(averages.y))
        let size = (products.left * products.right).squareRoot()
        reading.correlation = size > 1e-6 ? (products.both / size).clamped(to: -1...1) : nil
    }

    static func loudness(_ meanSquare: Double) -> Double { -0.691 + 10 * log10(max(meanSquare, 1e-12)) }

    /// Loudness levels sorted into tenths of a LU: gating looks back over everything measured, and this way an evening
    /// of music takes no more memory or time than a song.
    private struct Histogram {
        private static let lowest = LoudnessMeter.gate, perUnit = 10.0
        private var counts = [Int](repeating: 0, count: 850)
        private var energies = [Double](repeating: 0, count: 850)

        mutating func add(_ level: Double) {
            let bin = Int(((level - Self.lowest) * Self.perUnit).rounded(.down)).clamped(to: 0...counts.count - 1)
            counts[bin] += 1
            energies[bin] += pow(10, level / 10)
        }

        private func bin(above level: Double) -> Int { Int(((level - Self.lowest) * Self.perUnit).rounded()).clamped(to: 0...counts.count) }

        /// The level of the average energy of what's louder than `level`.
        func mean(above level: Double) -> Double? {
            let from = bin(above: level), count = counts[from...].reduce(0, +)
            return count > 0 ? 10 * log10(energies[from...].reduce(0, +) / Double(count)) : nil
        }

        /// From the 10th to the 95th percentile of what's louder than `level`.
        func spread(above level: Double) -> Double? {
            let from = bin(above: level), count = counts[from...].reduce(0, +)
            guard count > 0 else { return nil }
            func percentile(_ share: Double) -> Int {
                var left = Int((Double(count - 1) * share).rounded())
                for bin in from..<counts.count {
                    left -= counts[bin]
                    if left < 0 { return bin }
                }
                return counts.count - 1
            }
            return Double(percentile(0.95) - percentile(0.1)) / Self.perUnit
        }
    }
}

/// Finds peaks between samples, which a converter reproduces even though no sample shows them, by filling in three
/// points between every two (one at 96 kHz; from 192 kHz the samples are close enough).
struct TruePeak {
    /// Samples each point in between is worked out from.
    private static let taps = 12
    private let phases: [[Float]]
    private var samples: [Float]
    private var filled: [Float] = []

    init(sampleRate: Double) {
        let factor = sampleRate < 96_000 ? 4 : sampleRate < 192_000 ? 2 : 1
        // A windowed sinc through every point; its first phase is the samples themselves.
        phases = (1..<max(factor, 1)).map { phase in
            (0..<Self.taps).map { tap in
                let distance = Double(tap - Self.taps / 2 + 1) - Double(phase) / Double(factor)
                let window = 0.5 * (1 + cos(Double.pi * distance / (Double(Self.taps) / 2)))
                return Float(sin(Double.pi * distance) / (Double.pi * distance) * window)
            }
        }
        samples = [Float](repeating: 0, count: Self.taps - 1)
    }

    /// The highest level in the block, which follows on from the one before.
    mutating func process(_ block: UnsafePointer<Float>, frames: Int) -> Float {
        var highest: Float = 0
        vDSP_maxmgv(block, 1, &highest, vDSP_Length(frames))
        guard !phases.isEmpty else { return highest }
        samples.append(contentsOf: UnsafeBufferPointer(start: block, count: frames))
        if filled.count < frames { filled = [Float](repeating: 0, count: frames) }
        for phase in phases {
            var peak: Float = 0
            vDSP_conv(samples, 1, phase, 1, &filled, 1, vDSP_Length(frames), vDSP_Length(Self.taps))
            vDSP_maxmgv(filled, 1, &peak, vDSP_Length(frames))
            highest = max(highest, peak)
        }
        samples.removeFirst(frames)
        return highest
    }
}

extension Biquad {
    /// BS.1770's two sections: a shelf for what the head does to high notes and a high-pass. The recommendation lists
    /// coefficients for 48 kHz only; these are the analogue filters behind them, worked out by libebur128.
    static func kWeighting(sampleRate: Double) -> [Biquad] {
        func section(_ frequency: Double, _ q: Double, _ numerator: (_ k: Double, _ a0: Double) -> (Double, Double, Double)) -> Biquad {
            let k = tan(.pi * frequency / sampleRate), a0 = 1 + k / q + k * k
            return Biquad(b: numerator(k, a0), a: (2 * (k * k - 1) / a0, (1 - k / q + k * k) / a0))
        }
        let q = 0.7071752369554196, high = pow(10, 3.999843853973347 / 20), band = pow(high, 0.4996667741545416)
        return [
            section(1_681.974450955533, q) { k, a0 in
                ((high + band * k / q + k * k) / a0, 2 * (k * k - high) / a0, (high - band * k / q + k * k) / a0)
            },
            section(38.13547087602444, 0.5003270373238773) { _, _ in (1, -2, 1) },
        ]
    }
}
