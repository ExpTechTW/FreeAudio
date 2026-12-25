import Synchronization

/// The last seconds of stereo sound, written by the audio thread and read by whatever draws it. The reader stays far
/// behind the place being written, so neither ever waits for the other.
final class SampleRing: @unchecked Sendable {
    /// 2.7 seconds at 48 kHz, 0.7 at 192 kHz.
    static let capacity = 1 << 17

    private let left = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
    private let right = UnsafeMutablePointer<Float>.allocate(capacity: capacity)
    private let written = Atomic<Int>(0)
    private let rate = Atomic<UInt64>(Double(48_000).bitPattern)
    private let open = Atomic<Bool>(false)

    init() {
        left.initialize(repeating: 0, count: Self.capacity)
        right.initialize(repeating: 0, count: Self.capacity)
    }

    deinit {
        left.deallocate()
        right.deallocate()
    }

    /// Whether anyone reads it; closed, writing costs nothing.
    var isOpen: Bool {
        get { open.load(ordering: .relaxed) }
        set { open.store(newValue, ordering: .relaxed) }
    }

    var sampleRate: Double { Double(bitPattern: rate.load(ordering: .relaxed)) }

    /// Frames written since it was made.
    var frames: Int { written.load(ordering: .acquiring) }

    func write(_ newLeft: UnsafePointer<Float>, _ newRight: UnsafePointer<Float>, frames: Int, sampleRate: Double) {
        guard isOpen, frames <= Self.capacity else { return }
        let end = written.load(ordering: .relaxed)
        let start = end & (Self.capacity - 1), first = min(frames, Self.capacity - start)
        for (ring, new) in [(left, newLeft), (right, newRight)] {
            (ring + start).update(from: new, count: first)
            ring.update(from: new + first, count: frames - first)
        }
        rate.store(sampleRate.bitPattern, ordering: .relaxed)
        written.store(end + frames, ordering: .releasing)
    }

    /// Copies the `count` frames before frame `end`; what was never written is silence.
    func read(_ targetLeft: UnsafeMutablePointer<Float>, _ targetRight: UnsafeMutablePointer<Float>, count: Int, upTo end: Int) {
        let missing = min(max(count - end, 0), count), kept = count - missing
        targetLeft.update(repeating: 0, count: missing)
        targetRight.update(repeating: 0, count: missing)
        let start = (end - kept) & (Self.capacity - 1), first = min(kept, Self.capacity - start)
        for (ring, target) in [(left, targetLeft + missing), (right, targetRight + missing)] {
            target.update(from: ring + start, count: first)
            (target + first).update(from: ring, count: kept - first)
        }
    }
}
