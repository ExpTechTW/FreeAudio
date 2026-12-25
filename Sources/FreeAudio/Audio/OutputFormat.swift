import CoreAudio

/// What an output's hardware is fed: how many samples a second, and how finely each is measured. As in Audio MIDI
/// Setup; macOS converts everything that plays to it.
struct OutputFormat: Equatable {
    /// How a sample is stored, e.g. a 24-bit integer.
    struct Depth: Hashable {
        let bits: UInt32
        let isFloat: Bool

        fileprivate init(_ format: AudioStreamBasicDescription) {
            bits = format.mBitsPerChannel
            isFloat = format.mFormatFlags & kAudioFormatFlagIsFloat != 0
        }

        init(bits: UInt32, isFloat: Bool) { (self.bits, self.isFloat) = (bits, isFloat) }
    }

    var rate = 0.0
    var rates: [Double] = []
    var depth: Depth?
    var depths: [Depth] = []

    /// Rates offered where a device takes any within a range.
    private static let common: [Double] = [44_100, 48_000, 88_200, 96_000, 176_400, 192_000, 352_800, 384_000, 705_600, 768_000]

    init() {}

    init(of device: AudioDeviceID) {
        rate = CA.value(device, Self.rateAddress, fallback: 0)
        rates = Self.rates(in: CA.array(device, CA.address(kAudioDevicePropertyAvailableNominalSampleRates), as: AudioValueRange.self))
        guard let stream = Self.stream(of: device), let physical = Self.physical(stream) else { return }
        // Compressed formats, e.g. for receivers, have no depth.
        if physical.mFormatID == kAudioFormatLinearPCM { depth = Depth(physical) }
        depths = Set(Self.formats(of: stream, like: physical).map { Depth($0.mFormat) })
            .sorted { ($0.isFloat ? 1 : 0, $0.bits) < ($1.isFloat ? 1 : 0, $1.bits) }
    }

    static func rates(in ranges: [AudioValueRange]) -> [Double] {
        Set(ranges.flatMap { range in
            range.mMinimum == range.mMaximum ? [range.mMinimum] : common.filter { (range.mMinimum...range.mMaximum).contains($0) }
        }).sorted()
    }

    static func setRate(_ rate: Double, on device: AudioDeviceID) {
        CA.set(device, rateAddress, value: rate)
    }

    /// Changes only the depth: the rate and the channels stay.
    static func setDepth(_ depth: Depth, on device: AudioDeviceID) {
        guard let stream = stream(of: device), let physical = physical(stream),
              var format = formats(of: stream, like: physical).first(where: { Depth($0.mFormat) == depth })?.mFormat else { return }
        format.mSampleRate = physical.mSampleRate
        CA.set(stream, CA.address(kAudioStreamPropertyPhysicalFormat), value: format)
    }

    /// Calls back when the device's rate or depth changes, whoever changes it.
    static func listeners(on device: AudioDeviceID, _ changed: @escaping @MainActor () -> Void) -> [PropertyListener] {
        [PropertyListener(device, rateAddress, handler: changed),
         stream(of: device).flatMap { PropertyListener($0, CA.address(kAudioStreamPropertyPhysicalFormat), handler: changed) }].compactMap(\.self)
    }

    private static let rateAddress = CA.address(kAudioDevicePropertyNominalSampleRate)

    private static func stream(of device: AudioDeviceID) -> AudioStreamID? {
        CA.array(device, CA.address(kAudioDevicePropertyStreams, scope: kAudioObjectPropertyScopeOutput), as: AudioStreamID.self).first
    }

    private static func physical(_ stream: AudioStreamID) -> AudioStreamBasicDescription? {
        CA.optionalValue(stream, CA.address(kAudioStreamPropertyPhysicalFormat), as: AudioStreamBasicDescription.self, zero: AudioStreamBasicDescription())
    }

    /// The stream's plain formats with the channels and at the rate it runs at now.
    private static func formats(of stream: AudioStreamID, like current: AudioStreamBasicDescription) -> [AudioStreamRangedDescription] {
        CA.array(stream, CA.address(kAudioStreamPropertyAvailablePhysicalFormats), as: AudioStreamRangedDescription.self).filter {
            $0.mFormat.mFormatID == kAudioFormatLinearPCM && $0.mFormat.mChannelsPerFrame == current.mChannelsPerFrame
                && ($0.mSampleRateRange.mMinimum...max($0.mSampleRateRange.mMinimum, $0.mSampleRateRange.mMaximum)).contains(current.mSampleRate)
        }
    }
}
