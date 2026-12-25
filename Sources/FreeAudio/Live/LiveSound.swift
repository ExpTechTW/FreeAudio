import Foundation

/// What plays on the default output right now, worked out for whatever draws it: once per frame however many views
/// ask, and only while one is on screen.
@MainActor
final class LiveSound {
    static let waveLength = 1_024

    /// Whether anything on screen shows it; the meter runs at full pace only then.
    private(set) var isWatched = false {
        didSet { if isWatched != oldValue { onWatch(isWatched) } }
    }
    var onWatch: (Bool) -> Void = { _ in }
    /// How long the output device takes to play what it's given, in seconds: the picture waits as long, or it would run
    /// ahead of the music on wireless headphones.
    var latency: () -> Double = { 0 }

    private(set) var bars = Bars()
    /// The spectrum's rows in dBFS: as they are, eased, and the highest of the last seconds.
    private(set) var spectrum = Spectrum(sampleRate: 48_000)
    private(set) var levels = [Float](repeating: Spectrum.floor, count: Spectrum.rows)
    private(set) var peaks = [Float](repeating: Spectrum.floor, count: Spectrum.rows)
    /// The last moment's samples of each channel, starting where the wave crosses zero so it stands still.
    private(set) var waveLeft = [Float](repeating: 0, count: waveLength)
    private(set) var waveRight = [Float](repeating: 0, count: waveLength)
    private(set) var meter = LoudnessMeter(sampleRate: 48_000)
    /// The loudness is only worked out while its numbers are shown.
    var measuresLoudness = false
    /// Whether there's sound, and whether the picture moves: it still settles after it.
    private(set) var isPlaying = false
    private(set) var isMoving = false

    private let ring: SampleRing
    private var viewers = 0
    private var closing: Task<Void, Never>?
    private var lastUpdate = 0.0
    private var lastFrames = 0
    private var lastArrival = -1.0
    private var lastSound = -1.0
    private var delay = 0.0
    private var delayRead = -10.0
    private var measured = 0
    /// Room for the long window of each channel, and for the short one.
    private var left: [Float] = [], right: [Float] = [], shortLeft: [Float] = [], shortRight: [Float] = []

    init(ring: SampleRing) {
        self.ring = ring
        makeRoom()
    }

    /// Call when a view that draws it appears, and `close` when it goes.
    func open() {
        viewers += 1
        closing?.cancel()
        isWatched = true
    }

    func close() {
        viewers -= 1
        guard viewers == 0 else { return }
        // From the panel to the window and back there's a moment without either.
        closing = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1))
            if !Task.isCancelled { self?.isWatched = false }
        }
    }

    /// Brings everything up to `now` (seconds of uptime); a second call for the same frame does nothing.
    func update(at now: Double = ProcessInfo.processInfo.systemUptime) {
        guard now - lastUpdate > 0.01 else { return }
        let elapsed = Float(min(now - lastUpdate, 0.1))
        lastUpdate = now
        if now - delayRead > 2 { (delay, delayRead) = (latency(), now) }

        let frames = ring.frames, rate = ring.sampleRate
        if frames != lastFrames { (lastFrames, lastArrival) = (frames, now) }
        // The tap stops altogether once nothing plays; an app can also keep it going with silence.
        let arrives = frames > 0 && now - lastArrival < 0.15
        if arrives {
            if spectrum.sampleRate != rate {
                spectrum = Spectrum(sampleRate: rate)
                makeRoom()
            }
            analyze(upTo: frames - Int(delay * rate), newest: frames)
            if spectrum.levels.contains(where: { $0 > -90 }) { lastSound = now }
            bars.advance(spectrum.levels, elapsed: elapsed)
            ease(to: spectrum.levels, elapsed: elapsed)
        } else {
            bars.advance(nil, elapsed: elapsed)
            ease(to: nil, elapsed: elapsed)
            for i in 0..<Self.waveLength { (waveLeft[i], waveRight[i]) = (waveLeft[i] * 0.8, waveRight[i] * 0.8) }
        }
        isPlaying = arrives && now - lastSound < 1
        isMoving = isPlaying || !bars.isStill
        if measuresLoudness { measure(upTo: frames, rate: rate) } else { measured = frames }
    }

    func resetLoudness() { meter.reset() }

    private func makeRoom() {
        left = [Float](repeating: 0, count: spectrum.longSize)
        right = left
        shortLeft = [Float](repeating: 0, count: spectrum.shortSize)
        shortRight = shortLeft
    }

    private func analyze(upTo heard: Int, newest: Int) {
        // A window shows what's in its middle, so it ends that much later where the sound is already there.
        ring.read(&left, &right, count: left.count, upTo: min(heard + left.count / 2, newest))
        ring.read(&shortLeft, &shortRight, count: shortLeft.count, upTo: min(heard + shortLeft.count / 2, newest))
        spectrum.analyze(longLeft: left, longRight: right, shortLeft: shortLeft, shortRight: shortRight)
        takeWave(upTo: heard)
    }

    /// Up at once and down 24 dB a second, as analysers do; peaks stay a while longer.
    private func ease(to new: [Float]?, elapsed: Float) {
        let rise = 1 - expf(-elapsed / 0.02)
        for row in 0..<Spectrum.rows {
            let target = new?[row] ?? Spectrum.floor
            levels[row] = target > levels[row] ? levels[row] + (target - levels[row]) * rise : max(levels[row] - 24 * elapsed, target)
            peaks[row] = max(peaks[row] - 6 * elapsed, levels[row])
        }
    }

    private func takeWave(upTo end: Int) {
        // As long a stretch at every rate.
        let step = spectrum.shortSize / 2_048, search = 1_024 * step
        ring.read(&left, &right, count: search + Self.waveLength * step, upTo: end)
        // The steepest way up through zero, so the same spot of a note is found every time.
        var start = search, steepest: Float = 0
        for i in 8..<search where left[i - 1] + right[i - 1] <= 0 && left[i] + right[i] > 0 {
            let slope = left[i + 8] + right[i + 8] - left[i - 8] - right[i - 8]
            if slope > steepest { (start, steepest) = (i, slope) }
        }
        for i in 0..<Self.waveLength { (waveLeft[i], waveRight[i]) = (left[start + i * step], right[start + i * step]) }
    }

    /// Loudness covers every sample once, unlike a picture, which only needs the latest.
    private func measure(upTo frames: Int, rate: Double) {
        if meter.sampleRate != rate { meter = LoudnessMeter(sampleRate: rate) }
        // Too far behind to catch up on, e.g. after the display slept.
        if frames - measured > SampleRing.capacity / 2 { measured = frames }
        while measured < frames {
            let count = min(frames - measured, left.count)
            measured += count
            ring.read(&left, &right, count: count, upTo: measured)
            meter.process(left, right, frames: count)
        }
    }
}
