import Accelerate
import Foundation

/// A real FFT with a Hann window, scaled so a full-scale sine reads 0 dB in its bin.
private final class Transform {
    let size: Int
    private let log2n: vDSP_Length
    private let setup: FFTSetup
    private var window: [Float]
    private var windowed: [Float]
    private var real: [Float]
    private var imaginary: [Float]

    init(log2n: Int) {
        size = 1 << log2n
        self.log2n = vDSP_Length(log2n)
        setup = vDSP_create_fftsetup(self.log2n, FFTRadix(kFFTRadix2))!
        window = [Float](repeating: 0, count: size)
        vDSP_hann_window(&window, vDSP_Length(size), Int32(vDSP_HANN_DENORM))
        // zrip gives twice the transform, and the window's mean is a half: a sine of amplitude 1 comes out as size / 2.
        var scale = 2 / Float(size)
        vDSP_vsmul(window, 1, &scale, &window, 1, vDSP_Length(size))
        windowed = [Float](repeating: 0, count: size)
        real = [Float](repeating: 0, count: size / 2)
        imaginary = real
    }

    deinit { vDSP_destroy_fftsetup(setup) }

    /// Adds the power in every bin to `power`, which holds `size / 2` of them.
    func addPower(of samples: UnsafePointer<Float>, to power: inout [Float]) {
        vDSP_vmul(samples, 1, window, 1, &windowed, 1, vDSP_Length(size))
        real.withUnsafeMutableBufferPointer { real in
            imaginary.withUnsafeMutableBufferPointer { imaginary in
                var split = DSPSplitComplex(realp: real.baseAddress!, imagp: imaginary.baseAddress!)
                windowed.withUnsafeBytes {
                    vDSP_ctoz($0.bindMemory(to: DSPComplex.self).baseAddress!, 2, &split, 1, vDSP_Length(size / 2))
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                // The last bin's value is packed into the first's imaginary part.
                split.imagp[0] = 0
                power.withUnsafeMutableBufferPointer {
                    let bins = $0.baseAddress!
                    vDSP_zvmgsa(&split, 1, bins, 1, bins, 1, vDSP_Length(size / 2))
                }
            }
        }
    }
}

/// The spectrum on a logarithmic scale of frequencies, in dBFS.
///
/// Low notes sit close together and need a long stretch of sound to tell apart; high ones change fast and need a short
/// one. So there are two transforms, and rows between them blend both.
final class Spectrum {
    static let rows = 256
    static let lowest = 20.0, highest = 20_000.0
    static let floor: Float = -120

    /// The frequency at `position`, 0 for the lowest and 1 for the highest.
    static func frequency(at position: Double) -> Double { lowest * pow(highest / lowest, position) }
    static func position(of frequency: Double) -> Double { log(frequency / lowest) / log(highest / lowest) }

    /// Where the long transform hands over to the short one.
    private static let handover = 250.0...1_000.0

    /// Every row's level in dBFS; a full-scale sine reaches 0.
    private(set) var levels = [Float](repeating: floor, count: rows)

    let sampleRate: Double
    /// How many frames each window holds.
    var longSize: Int { long.size }
    var shortSize: Int { short.size }

    private let long, short: Transform
    private var longPower, shortPower: [Float]
    private let longRanges, shortRanges: [Range<Float>]
    private let blend: [Float]

    init(sampleRate: Double) {
        self.sampleRate = sampleRate
        // 170 and 43 ms at 48 kHz; twice the rate takes twice the samples for as long a stretch.
        let doublings = Int(log2(sampleRate / 48_000).rounded()).clamped(to: 0...3)
        long = Transform(log2n: 13 + doublings)
        short = Transform(log2n: 11 + doublings)
        longPower = [Float](repeating: 0, count: long.size / 2)
        shortPower = [Float](repeating: 0, count: short.size / 2)
        func ranges(_ size: Int) -> [Range<Float>] {
            func bin(_ edge: Int) -> Float { Float(Self.frequency(at: Double(edge) / Double(Self.rows)) * Double(size) / sampleRate) }
            return (0..<Self.rows).map { bin($0)..<bin($0 + 1) }
        }
        longRanges = ranges(long.size)
        shortRanges = ranges(short.size)
        let from = log(Self.handover.lowerBound), to = log(Self.handover.upperBound)
        blend = (0..<Self.rows).map { row in
            Float(((log(Self.frequency(at: (Double(row) + 0.5) / Double(Self.rows))) - from) / (to - from)).clamped(to: 0...1))
        }
    }

    /// Reads both windows' worth of samples: `longSize` and `shortSize` frames of each channel.
    func analyze(longLeft: UnsafePointer<Float>, longRight: UnsafePointer<Float>, shortLeft: UnsafePointer<Float>, shortRight: UnsafePointer<Float>) {
        vDSP_vclr(&longPower, 1, vDSP_Length(longPower.count))
        vDSP_vclr(&shortPower, 1, vDSP_Length(shortPower.count))
        long.addPower(of: longLeft, to: &longPower)
        long.addPower(of: longRight, to: &longPower)
        short.addPower(of: shortLeft, to: &shortPower)
        short.addPower(of: shortRight, to: &shortPower)
        for row in 0..<Self.rows {
            var power: Float = 0
            if blend[row] < 1 { power += (1 - blend[row]) * Self.power(longPower, longRanges[row]) }
            if blend[row] > 0 { power += blend[row] * Self.power(shortPower, shortRanges[row]) }
            // Halved for the two channels.
            levels[row] = max(10 * log10f(power / 2 + 1e-12), Self.floor)
        }
    }

    /// The loudest bin a row covers, or between two bins where rows are narrower than those.
    private static func power(_ bins: [Float], _ range: Range<Float>) -> Float {
        let first = Int(range.lowerBound.rounded(.up)), last = min(Int(range.upperBound), bins.count - 1)
        guard first > last else {
            var loudest: Float = 0
            for bin in first...last { loudest = max(loudest, bins[bin]) }
            return loudest
        }
        let middle = (range.lowerBound + range.upperBound) / 2, below = Int(middle)
        guard below + 1 < bins.count else { return 0 }
        let along = middle - Float(below)
        return bins[below] * (1 - along) + bins[below + 1] * along
    }
}

/// Turns the spectrum into bars that jump up with the music and fall back like something with weight, with a cap that
/// hangs above each. The scale follows how loud the music is, so quiet songs move as much as loud ones.
struct Bars {
    static let count = 64
    /// How far below the loudest a bar still shows, in dB.
    static let range: Float = 46
    /// Music has less in the high notes; this many dB per octave above 1 kHz evens the picture out.
    static let tilt: Float = 3.2

    /// 0…1.
    private(set) var heights = [Float](repeating: 0, count: count)
    private(set) var caps = [Float](repeating: 0, count: count)
    /// How strongly the bass hits just now, 0…1: rises at once and fades.
    private(set) var pulse: Float = 0
    /// The average height, for things that swell with the music.
    private(set) var energy: Float = 0

    private var falling = [Float](repeating: 0, count: count)
    private var capSpeed = [Float](repeating: 0, count: count)
    private var capHold = [Float](repeating: 0, count: count)
    private var loudest: Float = -30
    private var bass: Float = 0
    private static let tilts: [Float] = (0..<count).map { bar in
        tilt * Float(log2(Spectrum.frequency(at: (Double(bar) + 0.5) / Double(count)) / 1_000))
    }

    var isStill: Bool { energy < 0.0005 && pulse < 0.001 && caps.allSatisfy { $0 < 0.001 } }

    /// Moves on by `elapsed` seconds. `levels` are the spectrum's rows in dBFS, or `nil` while nothing plays.
    mutating func advance(_ levels: [Float]?, elapsed: Float) {
        let rows = Spectrum.rows / Self.count
        var targets = [Float](repeating: 0, count: Self.count)
        if let levels {
            for bar in 0..<Self.count {
                var level = levels[bar * rows]
                for row in 1..<rows { level = max(level, levels[bar * rows + row]) }
                targets[bar] = level + Self.tilts[bar]
            }
            let peak = (targets.max() ?? -60).clamped(to: -55...6)
            loudest += (peak - loudest) * (1 - expf(-elapsed / (peak > loudest ? 0.15 : 4)))
            for bar in 0..<Self.count { targets[bar] = ((targets[bar] - loudest) / Self.range + 0.94).clamped(to: 0...1) }
        }

        let rise = 1 - expf(-elapsed / 0.018)
        var sum: Float = 0
        for bar in 0..<Self.count {
            if targets[bar] >= heights[bar] {
                heights[bar] += (targets[bar] - heights[bar]) * rise
                falling[bar] = 0
            } else {
                falling[bar] += 4.5 * elapsed
                heights[bar] = max(heights[bar] - falling[bar] * elapsed, targets[bar])
            }
            if heights[bar] >= caps[bar] {
                (caps[bar], capSpeed[bar], capHold[bar]) = (heights[bar], 0, 0.35)
            } else if capHold[bar] > 0 {
                capHold[bar] -= elapsed
            } else {
                capSpeed[bar] += 1.4 * elapsed
                caps[bar] = max(caps[bar] - capSpeed[bar] * elapsed, heights[bar])
            }
            sum += heights[bar]
        }
        energy = sum / Float(Self.count)

        // About 30 to 130 Hz: a hit is the bass jumping above where it has been.
        let low = targets[4...17].reduce(0, +) / 14
        let jump = max(low - bass, 0)
        bass += (low - bass) * (1 - expf(-elapsed / 0.18))
        pulse = max(pulse * expf(-elapsed / 0.16), min(jump * 3, 1))
    }
}
