import CoreAudio
import Foundation
import Testing
@testable import FreeAudio

/// A 1 kHz stereo tone per part, one after another, as EBU's minimum requirement tests describe them.
private func tones(_ parts: [(seconds: Double, level: Double)], sampleRate: Double = 48_000, frequency: Double = 1_000) -> [Float] {
    var samples: [Float] = []
    for part in parts {
        let amplitude = pow(10, part.level / 20)
        for _ in 0..<Int((part.seconds * sampleRate).rounded()) {
            samples.append(Float(amplitude * sin(2 * .pi * frequency * Double(samples.count) / sampleRate)))
        }
    }
    return samples
}

private func measure(_ left: [Float], _ right: [Float]? = nil, sampleRate: Double = 48_000, each: ((LoudnessMeter.Reading) -> Void)? = nil) -> LoudnessMeter.Reading {
    let right = right ?? left
    var meter = LoudnessMeter(sampleRate: sampleRate)
    var offset = 0
    while offset < left.count {
        // As uneven as a display's frames make it.
        let count = min(offset % 3 == 0 ? 801 : 512, left.count - offset)
        left.withUnsafeBufferPointer { left in
            right.withUnsafeBufferPointer { right in meter.process(left.baseAddress! + offset, right.baseAddress! + offset, frames: count) }
        }
        offset += count
        each?(meter.reading)
    }
    return meter.reading
}

/// EBU Tech 3341 (2023), table 1, and Tech 3342, table 1; the numbers are the cases'.
@Suite struct LoudnessMeterTests {
    @Test(arguments: [(-23.0, 48_000.0), (-33, 48_000), (-23, 44_100), (-23, 96_000), (-23, 192_000)])
    func aSteadyTone(level: Double, sampleRate: Double) throws {   // 1, 2
        let reading = measure(tones([(20, level)], sampleRate: sampleRate), sampleRate: sampleRate)
        for value in [reading.momentary, reading.shortTerm, reading.integrated] { #expect(abs(try #require(value) - level) <= 0.1) }
    }

    @Test(arguments: [
        [(10.0, -36.0), (60, -23), (10, -36)],                       // 3
        [(10, -72), (10, -36), (60, -23), (10, -36), (10, -72)],     // 4
        [(20, -26), (20.1, -20), (20, -26)],                         // 5
    ] as [[(Double, Double)]])
    func integratedLeavesOutQuietParts(parts: [(Double, Double)]) throws {
        #expect(abs(try #require(measure(tones(parts.map { ($0.0, $0.1) })).integrated) + 23) <= 0.1)
    }

    @Test func shortTermAndMomentaryCoverTheirWindows() {
        var seconds = 0.0, worst = (shortTerm: 0.0, momentary: 0.0)
        _ = measure(tones((0..<5).flatMap { _ in [(1.34, -20.0), (1.66, -30.0)] })) { reading in   // 9
            seconds = reading.seconds
            if seconds > 3.2, let level = reading.shortTerm { worst.shortTerm = max(worst.shortTerm, abs(level + 23)) }
        }
        _ = measure(tones((0..<25).flatMap { _ in [(0.18, -20.0), (0.22, -30.0)] })) { reading in   // 12
            if reading.seconds > 1, let level = reading.momentary { worst.momentary = max(worst.momentary, abs(level + 23)) }
        }
        #expect(worst.shortTerm <= 0.1 && worst.momentary <= 0.1)
    }

    @Test(arguments: [
        (4.0, 0.5, 0.0, -6.0), (4, 0.5, 45, -6), (6, 0.5, 60, -6), (8, 0.5, 67.5, -6), (4, 1.41, 45, 3),   // 15–19
    ] as [(Double, Double, Double, Double)])
    func truePeaksBetweenSamples(divisor: Double, amplitude: Double, phase: Double, expected: Double) throws {
        for sampleRate in [44_100.0, 48_000, 96_000] {
            let count = Int(sampleRate), fade = sampleRate / 100
            let samples = (0..<count).map { i in
                let envelope = min(1, Double(i) / fade, Double(count - i) / fade)
                return Float(amplitude * envelope * sin(2 * .pi * Double(i) / divisor + phase * .pi / 180))
            }
            let peak = try #require(measure(samples, sampleRate: sampleRate).truePeak)
            #expect(peak >= expected - 0.4 && peak <= expected + 0.2, "\(sampleRate): \(peak)")
        }
    }

    @Test(arguments: [
        ([-20.0, -30.0], 10.0), ([-20, -15], 5), ([-40, -20], 20), ([-50, -35, -20, -35, -50], 15),   // 3342: 1–4
    ] as [([Double], Double)])
    func loudnessRange(levels: [Double], expected: Double) throws {
        #expect(abs(try #require(measure(tones(levels.map { (20, $0) })).range) - expected) <= 1)
    }

    @Test func resetStartsOver() {
        var meter = LoudnessMeter(sampleRate: 48_000)
        let loud = tones([(4, -10)]), quiet = tones([(4, -30)])
        meter.process(loud, loud, frames: loud.count)
        meter.reset()
        #expect(meter.reading.integrated == nil && meter.reading.truePeak == nil)
        for start in stride(from: 0, to: quiet.count, by: 480) {
            quiet.withUnsafeBufferPointer { meter.process($0.baseAddress! + start, $0.baseAddress! + start, frames: 480) }
        }
        #expect(abs((meter.reading.integrated ?? 0) + 30) < 0.1 && (meter.reading.truePeak ?? 0) < -29.5)
    }

    @Test func correlationTellsMonoFromOppositeChannels() throws {
        let tone = tones([(2, -12)]), other = tones([(2, -12)], frequency: 1_370)
        #expect(try #require(measure(tone).correlation) > 0.999)
        #expect(try #require(measure(tone, tone.map { -$0 }).correlation) < -0.999)
        #expect(abs(try #require(measure(tone, other).correlation)) < 0.05)
        #expect(measure([Float](repeating: 0, count: 4_800)).correlation == nil)
    }
}

@Suite struct SpectrumTests {
    private func levels(_ frequency: Double, amplitude: Double, sampleRate: Double = 48_000) -> [Float] {
        let spectrum = Spectrum(sampleRate: sampleRate)
        let samples = (0..<spectrum.longSize).map { Float(amplitude * sin(2 * .pi * frequency * Double($0) / sampleRate)) }
        samples.withUnsafeBufferPointer {
            let long = $0.baseAddress!, short = long + spectrum.longSize - spectrum.shortSize
            spectrum.analyze(longLeft: long, longRight: long, shortLeft: short, shortRight: short)
        }
        return spectrum.levels
    }

    @Test(arguments: [50.0, 440, 1_000, 6_000, 15_000], [44_100.0, 48_000, 96_000, 192_000])
    func aToneShowsAtItsFrequencyAndLevel(frequency: Double, sampleRate: Double) throws {
        let levels = levels(frequency, amplitude: 0.1, sampleRate: sampleRate)
        let loudest = try #require(levels.indices.max { levels[$0] < levels[$1] })
        // Within a twelfth of an octave, or a bin where those are wider.
        let found = Spectrum.frequency(at: (Double(loudest) + 0.5) / Double(Spectrum.rows))
        #expect(abs(found - frequency) < max(frequency * 0.06, 8.8), "\(found)")
        // A tone between two bins reads up to 1.4 dB low through a Hann window.
        #expect(abs(levels[loudest] + 20) < 1.6, "\(levels[loudest])")
        #expect(levels[loudest > 128 ? 10 : 240] < -70)
    }

    @Test func silenceStaysAtTheFloor() {
        #expect(levels(1_000, amplitude: 0).allSatisfy { $0 == Spectrum.floor })
    }

    @Test func barsRiseFastFallSlowlyAndSettle() {
        var bars = Bars(), levels = [Float](repeating: -90, count: Spectrum.rows)
        for row in 100..<110 { levels[row] = -20 }
        for _ in 0..<6 { bars.advance(levels, elapsed: 1 / 60) }
        let bar = 105 * Bars.count / Spectrum.rows
        #expect(bars.heights[bar] > 0.8 && bars.heights[2] < 0.05 && bars.caps[bar] >= bars.heights[bar])
        let height = bars.heights[bar]
        bars.advance(nil, elapsed: 1 / 60)
        #expect(bars.heights[bar] > height * 0.9 && bars.heights[bar] < height)
        for _ in 0..<240 { bars.advance(nil, elapsed: 1 / 60) }
        #expect(bars.isStill)
    }

    @Test func quietMusicMovesAsMuchAsLoudMusic() {
        func height(_ level: Float) -> Float {
            var bars = Bars(), levels = [Float](repeating: -110, count: Spectrum.rows)
            for row in 60..<200 { levels[row] = level }
            for _ in 0..<1_200 { bars.advance(levels, elapsed: 1 / 60) }
            return bars.heights.max() ?? 0
        }
        #expect(abs(height(-15) - height(-45)) < 0.05)
    }
}

@Suite struct SampleRingTests {
    @Test func readsBackWhatWasWrittenAcrossTheSeam() {
        let ring = SampleRing()
        let block = (0..<1_000).map(Float.init)
        ring.write(block, block, frames: 1_000, sampleRate: 48_000)
        #expect(ring.frames == 0, "closed, it takes nothing")
        ring.isOpen = true
        for _ in 0..<150 { ring.write(block, block.map { -$0 }, frames: 1_000, sampleRate: 44_100) }
        var left = [Float](repeating: 9, count: 2_500), right = left
        ring.read(&left, &right, count: 2_500, upTo: ring.frames)
        let expected = (0..<2_500).map { Float(($0 + 500) % 1_000) }
        #expect(left == expected && right == expected.map { -$0 } && ring.sampleRate == 44_100)
    }

    @Test func whatWasNeverWrittenIsSilence() {
        let ring = SampleRing()
        ring.isOpen = true
        ring.write([1, 2, 3], [4, 5, 6], frames: 3, sampleRate: 48_000)
        var left = [Float](repeating: 9, count: 5), right = left
        ring.read(&left, &right, count: 5, upTo: ring.frames)
        #expect(left == [0, 0, 1, 2, 3] && right == [0, 0, 4, 5, 6])
    }
}

/// What draws the sound: it follows what the ring holds, and only counts loudness while asked.
@MainActor @Suite struct LiveSoundTests {
    private func write(_ seconds: Double, to ring: SampleRing, frequency: Double = 440, amplitude: Double = 0.25, from start: Int = 0) {
        let samples = (0..<Int(seconds * 48_000)).map { Float(amplitude * sin(2 * .pi * frequency * Double($0 + start) / 48_000)) }
        for block in stride(from: 0, to: samples.count, by: 512) {
            let part = Array(samples[block..<min(block + 512, samples.count)])
            ring.write(part, part, frames: part.count, sampleRate: 48_000)
        }
    }

    @Test func followsTheSoundAndSettlesAfterIt() {
        let ring = SampleRing(), live = LiveSound(ring: ring)
        ring.isOpen = true
        var time = 100.0
        for frame in 0..<30 {
            write(1 / 60, to: ring, from: frame * 800)
            time += 1 / 60
            live.update(at: time)
        }
        #expect(live.isMoving && live.bars.energy > 0 && live.meter.reading.seconds == 0)
        #expect(abs((live.waveLeft.max() ?? 0) - 0.25) < 0.01 && abs(live.waveLeft[0]) < 0.02 && live.waveLeft[5] > 0)
        for _ in 0..<300 { time += 1 / 60; live.update(at: time) }
        #expect(!live.isMoving && live.waveLeft.allSatisfy { abs($0) < 0.001 })
    }

    @Test func silenceThatKeepsArrivingHoldsStill() {
        let ring = SampleRing(), live = LiveSound(ring: ring)
        ring.isOpen = true
        var time = 100.0
        for _ in 0..<60 {
            write(1 / 60, to: ring, amplitude: 0)
            time += 1 / 60
            live.update(at: time)
        }
        #expect(!live.isMoving && !live.isPlaying)
        write(0.1, to: ring)
        live.update(at: time + 0.02)
        #expect(live.isMoving && live.isPlaying)
    }

    @Test func measuresEverySampleOnceHoweverOftenItsAsked() {
        let ring = SampleRing(), live = LiveSound(ring: ring)
        ring.isOpen = true
        live.measuresLoudness = true
        var time = 100.0
        for frame in 0..<40 {
            write(0.05, to: ring, frequency: 1_000, from: frame * 2_400)
            time += 0.05
            live.update(at: time)
            live.update(at: time + 0.002)
        }
        #expect(abs(live.meter.reading.seconds - 2) < 0.001)
        live.resetLoudness()
        #expect(live.meter.reading.seconds == 0 && live.meter.reading.integrated == nil)
    }

    @Test func aViewLeavingWhileAnotherStaysKeepsItWatched() {
        let live = LiveSound(ring: SampleRing())
        var changes: [Bool] = []
        live.onWatch = { changes.append($0) }
        live.open(); live.open(); live.close()
        #expect(live.isWatched && changes == [true])
    }
}

@Suite struct OutputFormatTests {
    @Test func offersTheRatesADeviceLists() {
        let ranges = [AudioValueRange(mMinimum: 48_000, mMaximum: 48_000), AudioValueRange(mMinimum: 44_100, mMaximum: 44_100)]
        #expect(OutputFormat.rates(in: ranges) == [44_100, 48_000])
        #expect(OutputFormat.rates(in: [AudioValueRange(mMinimum: 40_000, mMaximum: 100_000)]) == [44_100, 48_000, 88_200, 96_000])
    }

    @Test func tellsSampleSizesApart() {
        #expect(OutputFormat.Depth(bits: 32, isFloat: true) != OutputFormat.Depth(bits: 32, isFloat: false))
    }
}
