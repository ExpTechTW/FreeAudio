import CoreAudio
import Foundation
import Testing
@testable import FreeAudio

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

/// What draws the sound: it follows what the ring holds.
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
        #expect(live.isMoving && live.bars.energy > 0)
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
