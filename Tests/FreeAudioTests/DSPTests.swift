import CoreAudio
import Foundation
import Testing
@testable import FreeAudio

private let sampleRate = 48_000.0

/// Runs a sine through a stage and returns the steady-state output/input RMS ratio of each channel.
private func response(_ control: StageControl, frequency: Double, seconds: Double = 1) -> (left: Double, right: Double) {
    let stage = StageProcessor(control: control, sampleRate: sampleRate)
    let block = 512
    let left = UnsafeMutablePointer<Float>.allocate(capacity: block), right = UnsafeMutablePointer<Float>.allocate(capacity: block)
    defer { left.deallocate(); right.deallocate() }
    let total = Int(seconds * sampleRate)
    var input = 0.0, outLeft = 0.0, outRight = 0.0
    for start in stride(from: 0, to: total, by: block) {
        for i in 0..<block {
            let value = Float(0.25 * sin(2 * .pi * frequency * Double(start + i) / sampleRate))
            left[i] = value
            right[i] = value
        }
        let counted = start > total / 2
        if counted { for i in 0..<block { input += Double(left[i] * left[i]) } }
        stage.refresh()
        stage.process(left, right, frames: block)
        if counted {
            for i in 0..<block {
                outLeft += Double(left[i] * left[i])
                outRight += Double(right[i] * right[i])
            }
        }
    }
    return ((outLeft / input).squareRoot(), (outRight / input).squareRoot())
}

private func decibels(_ ratio: Double) -> Double { 20 * log10(ratio) }

private func control(gain: Double = 1, left: Double? = nil, right: Double? = nil, eq: EQSettings = EQSettings()) -> StageControl {
    let control = StageControl()
    control.update(StageSetup(gainLeft: left ?? gain, gainRight: right ?? gain, eq: eq))
    return control
}

@Suite struct StageTests {
    @Test func unityIsTransparent() {
        let (left, right) = response(control(), frequency: 1_000)
        #expect(abs(left - 1) < 1e-4 && abs(right - 1) < 1e-4)
    }

    @Test(arguments: Array(Equalizer.frequencies.enumerated()))
    func bandHitsItsCentreFrequency(band: Int, frequency: Double) {
        for gain in [12.0, -12.0] {
            var eq = EQSettings()
            eq.enabled = true
            eq.gains[band] = gain
            let measured = decibels(response(control(eq: eq), frequency: frequency, seconds: frequency < 100 ? 4 : 1).left)
            #expect(abs(measured - gain) < 0.3, "\(frequency) Hz at \(gain) dB measured \(measured) dB")
        }
    }

    @Test func disabledEqualizerIsTransparent() {
        var eq = EQSettings()
        eq.gains = Array(repeating: 12, count: Equalizer.bandCount)
        eq.enabled = false
        #expect(abs(response(control(eq: eq), frequency: 1_000).left - 1) < 1e-4)
    }

    @Test func preampScalesTheSignal() {
        var eq = EQSettings()
        eq.setPreamp(-6)
        #expect(eq.preset == .custom && eq.enabled)
        let measured = decibels(response(control(eq: eq), frequency: 1_000).left)
        #expect(abs(measured + 6) < 0.05, "measured \(measured) dB")
    }

    @Test func volumeAndBalance() {
        let half = response(control(gain: 0.5), frequency: 1_000)
        #expect(abs(half.left - 0.5) < 1e-3 && abs(half.right - 0.5) < 1e-3)
        let gains = (-0.5).balanceGains
        let balanced = response(control(left: gains.left, right: gains.right), frequency: 1_000)
        #expect(abs(balanced.left - 1) < 1e-3 && abs(balanced.right - 0.5) < 1e-3)
    }

    @Test func gainChangesAreRamped() {
        let control = control()
        let stage = StageProcessor(control: control, sampleRate: sampleRate)
        let left = UnsafeMutablePointer<Float>.allocate(capacity: 512), right = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        defer { left.deallocate(); right.deallocate() }
        left.update(repeating: 1, count: 512); right.update(repeating: 1, count: 512)
        stage.refresh(); stage.process(left, right, frames: 512)
        control.update(StageSetup(gainLeft: 0, gainRight: 0))
        left.update(repeating: 1, count: 512); right.update(repeating: 1, count: 512)
        stage.refresh(); stage.process(left, right, frames: 512)
        let largestStep = (1..<512).map { abs(left[$0] - left[$0 - 1]) }.max() ?? 1
        #expect(left[0] > 0.99 && left[511] < 0.01 && largestStep < 0.01)
    }
}

/// Buffer lists shaped like an aggregate device's: the device's own input streams first, the tap last.
private final class IOBuffers {
    let input: UnsafeMutableAudioBufferListPointer
    let output: UnsafeMutableAudioBufferListPointer
    let frames: Int

    init(input: [Int], output: [Int], frames: Int = 512) {
        self.frames = frames
        func make(_ channels: [Int]) -> UnsafeMutableAudioBufferListPointer {
            // A meter's aggregate has no output streams at all.
            let list = AudioBufferList.allocate(maximumBuffers: max(channels.count, 1))
            list.unsafeMutablePointer.pointee.mNumberBuffers = UInt32(channels.count)
            for (index, count) in channels.enumerated() {
                let data = UnsafeMutablePointer<Float>.allocate(capacity: frames * count)
                data.initialize(repeating: 0, count: frames * count)
                list[index] = AudioBuffer(mNumberChannels: UInt32(count), mDataByteSize: UInt32(frames * count * 4), mData: data)
            }
            return list
        }
        self.input = make(input)
        self.output = make(output)
    }

    deinit {
        for list in [input, output] {
            for buffer in list { buffer.mData?.deallocate() }
            free(list.unsafeMutablePointer)
        }
    }

    /// Fills the tap buffer with `sample(frame, channel)` and renders `cycles` IO cycles.
    func render(_ renderer: RouteRenderer, cycles: Int = 1, _ sample: (Int, Int) -> Float) {
        let block = renderer.makeIOBlock()
        var time = AudioTimeStamp()
        let tap = input[input.count - 1]
        let channels = Int(tap.mNumberChannels)
        for cycle in 0..<cycles {
            if let data = tap.mData?.assumingMemoryBound(to: Float.self) {
                for frame in 0..<frames {
                    for channel in 0..<channels { data[frame * channels + channel] = sample(cycle * frames + frame, channel) }
                }
            }
            block(&time, UnsafePointer(input.unsafePointer), &time, output.unsafeMutablePointer, &time)
        }
    }

    /// Peak level of every output channel, or `nil` if any sample isn't finite.
    var outputPeaks: [Float]? {
        var peaks: [Float] = []
        for buffer in output {
            let channels = Int(buffer.mNumberChannels)
            let data = buffer.mData!.assumingMemoryBound(to: Float.self)
            for channel in 0..<channels {
                var peak: Float = 0
                for frame in 0..<frames {
                    let value = data[frame * channels + channel]
                    guard value.isFinite else { return nil }
                    peak = max(peak, abs(value))
                }
                peaks.append(peak)
            }
        }
        return peaks
    }
}

private func sine(_ amplitude: Double) -> (Int, Int) -> Float {
    { frame, _ in Float(amplitude * sin(2 * .pi * 1_000 * Double(frame) / sampleRate)) }
}

private func renderer(
    app: StageControl? = nil, device: StageControl? = nil, left: Int = 0, right: Int = 1, tapLeft: Int = 0, tapRight: Int = 1
) -> RouteRenderer {
    RouteRenderer(
        sampleRate: sampleRate,
        appStage: app.map { StageProcessor(control: $0, sampleRate: sampleRate) },
        deviceStage: device.map { StageProcessor(control: $0, sampleRate: sampleRate) },
        leftChannel: left,
        rightChannel: right,
        tapLeftChannel: tapLeft,
        tapRightChannel: tapRight
    )
}

@Suite struct RendererTests {
    @Test func appliesAppVolume() throws {
        let buffers = IOBuffers(input: [2], output: [2])
        let route = renderer(app: control(gain: 0.5))
        buffers.render(route, cycles: 20, sine(0.5))
        let peaks = try #require(buffers.outputPeaks)
        #expect(peaks.allSatisfy { abs($0 - 0.25) < 0.002 })
        #expect(route.cycles.load(ordering: .relaxed) == 20)
    }

    @Test func limiterKeepsBoostBelowFullScale() throws {
        var eq = EQSettings()
        eq.enabled = true
        eq.gains = Array(repeating: 12, count: Equalizer.bandCount)
        let buffers = IOBuffers(input: [2], output: [2])
        let route = renderer(app: control(gain: 2, eq: eq))
        var loudest: Float = 0
        for _ in 0..<40 {
            buffers.render(route, sine(0.9))
            loudest = max(loudest, try #require(buffers.outputPeaks).max() ?? 0)
        }
        #expect(loudest <= 1)
        buffers.render(route, cycles: 50, sine(0.9))
        #expect(try #require(buffers.outputPeaks).max() ?? 1 <= 0.981)
    }

    @Test(arguments: [Float.nan, .infinity])
    func brokenSamplesNeverReachTheDevice(bad: Float) throws {
        let buffers = IOBuffers(input: [2], output: [2])
        let route = renderer()
        buffers.render(route) { frame, channel in channel == 1 && frame == 100 ? bad : 0.3 }
        #expect(try #require(buffers.outputPeaks) == [0, 0])
        buffers.render(route) { _, _ in 0.3 }
        #expect(try #require(buffers.outputPeaks) == [0.3, 0.3])
    }

    @Test func passesLoudInputUntouchedWithoutBoost() throws {
        let buffers = IOBuffers(input: [2], output: [2])
        buffers.render(renderer(), cycles: 3) { _, _ in 0.99 }
        #expect(try #require(buffers.outputPeaks) == [0.99, 0.99])
    }

    @Test func mutedAppWritesSilence() throws {
        let buffers = IOBuffers(input: [2], output: [2])
        buffers.output[0].mData!.assumingMemoryBound(to: Float.self).update(repeating: 0.7, count: 1024)
        buffers.render(renderer(app: control(gain: 0)), cycles: 3, sine(0.5))
        #expect(try #require(buffers.outputPeaks) == [0, 0])
    }

    @Test func readsTheTapAfterDeviceInputsAndUsesThePreferredStereoPair() throws {
        let buffers = IOBuffers(input: [1, 1], output: [4])
        buffers.input[0].mData!.assumingMemoryBound(to: Float.self).update(repeating: 0.9, count: 512)
        buffers.render(renderer(app: control(left: 1, right: 0), left: 2, right: 3), cycles: 5, sine(0.5))
        let peaks = try #require(buffers.outputPeaks)
        #expect(peaks[0] == 0 && peaks[1] == 0 && abs(peaks[2] - 0.5) < 0.002 && peaks[3] < 1e-6)
    }

    @Test func readsTheStereoPairOfADeviceTap() throws {
        // A four-channel interface playing on channels 3 and 4.
        let buffers = IOBuffers(input: [4], output: [2])
        buffers.render(renderer(tapLeft: 2, tapRight: 3), cycles: 2) { _, channel in [0.9, 0.9, 0.4, 0.2][channel] }
        #expect(try #require(buffers.outputPeaks) == [0.4, 0.2])
        // A stereo mixdown has no such channels; the pair falls back to the first two.
        let stereo = IOBuffers(input: [2], output: [2])
        stereo.render(renderer(tapLeft: 2, tapRight: 3), cycles: 2) { _, channel in [0.4, 0.2][channel] }
        #expect(try #require(stereo.outputPeaks) == [0.4, 0.2])
    }

    @Test func writesNonInterleavedOutputAndAppliesDeviceStage() throws {
        let buffers = IOBuffers(input: [2], output: [1, 1])
        buffers.render(renderer(app: control(), device: control(left: 1, right: 0.5)), cycles: 5, sine(0.5))
        let peaks = try #require(buffers.outputPeaks)
        #expect(abs(peaks[0] - 0.5) < 0.002 && abs(peaks[1] - 0.25) < 0.002)
    }

    @Test func downmixesForMonoDevices() throws {
        let buffers = IOBuffers(input: [2], output: [1])
        buffers.render(renderer(), cycles: 2) { _, channel in channel == 0 ? 0.4 : 0.2 }
        #expect(abs((try #require(buffers.outputPeaks))[0] - 0.3) < 1e-5)
    }

    @Test func clearsWhatTheTapDoesNotCover() throws {
        let buffers = IOBuffers(input: [2], output: [2])
        let output = buffers.output[0].mData!.assumingMemoryBound(to: Float.self)
        buffers.input[0].mDataByteSize = 256 * 2 * 4
        output.update(repeating: 0.7, count: 1024)
        buffers.render(renderer()) { _, _ in 0.5 }
        #expect(output[0] == 0.5 && output[256 * 2] == 0 && output[1023] == 0)

        let data = buffers.input[0].mData
        buffers.input[0].mData = nil
        output.update(repeating: 0.7, count: 1024)
        buffers.render(renderer()) { _, _ in 0.5 }
        buffers.input[0].mData = data
        #expect(try #require(buffers.outputPeaks) == [0, 0])
    }
}

@Suite struct RouteDescriptionTests {
    private func description(_ source: RouteKey.Source, tapOn device: String?, mute: CATapMuteBehavior = .muted) -> CATapDescription {
        AudioRoute.makeDescription(RouteSpec(key: RouteKey(source: source, deviceUID: "tv", tapDeviceUID: device), processes: [7, 9], mute: mute))
    }

    @Test func aDeviceTapOnlyTakesThatDevicesAudio() {
        // Asked for a mixdown, a tap takes its processes' audio from every device, whatever device it names: an app
        // would keep playing on a device it had left.
        let app = description(.app("com.example.player"), tapOn: "speakers")
        #expect(app.deviceUID == "speakers" && app.stream == 0 && !app.isMixdown && !app.isExclusive && app.processes == [7, 9])
        let mirror = description(.system, tapOn: "speakers", mute: .unmuted)
        #expect(mirror.deviceUID == "speakers" && !mirror.isMixdown && mirror.isExclusive && mirror.muteBehavior == .unmuted)
    }

    @Test func movingAnAppTakesItsAudioFromEveryDevice() {
        let moved = description(.app("com.example.player"), tapOn: nil)
        #expect(moved.deviceUID == nil && moved.isMixdown && !moved.isMono && moved.muteBehavior == .muted)
        #expect(moved.isPrivate)
    }
}

@Suite struct SettingsTests {
    @Test func editingABandMakesTheCurveCustom() {
        var eq = EQSettings()
        eq.apply(.rock)
        #expect(eq.enabled && eq.preset == .rock)
        eq.setGain(20, band: 0)
        #expect(eq.gains[0] == 12 && eq.preset == .custom)
        eq.apply(.flat)
        #expect(eq.gains.allSatisfy { $0 == 0 } && !eq.isActive)
    }

    @Test func presetsCoverEveryBand() throws {
        for preset in EQPreset.allCases where preset != .custom {
            let values = try #require(preset.values, "\(preset)")
            #expect(values.bands.count == Equalizer.bandCount, "\(preset)")
            #expect((values.bands + [values.preamp]).allSatisfy { Equalizer.gainRange.contains($0) }, "\(preset)")
        }
    }

    /// Spot checks against the Music app's own preset store (values in 1/100 dB).
    @Test func presetsUseTheMusicAppValues() throws {
        #expect(try #require(EQPreset.rnb.values).bands == [2.62, 6.92, 5.65, 1.33, -2.19, -1.50, 2.32, 2.65, 3.00, 3.75])
        #expect(try #require(EQPreset.spokenWord.values).bands == [-3.46, -0.47, 0, 0.69, 3.46, 4.61, 4.84, 4.28, 2.54, 0])
        #expect(try #require(EQPreset.bassBoost.values).bands == [5.50, 4.25, 3.50, 2.50, 1.25, 0, 0, 0, 0, 0])
        #expect(try #require(EQPreset.vocal.values).bands == [-1.50, -3.00, -3.00, 1.50, 3.75, 3.75, 3.00, 1.50, 0, -1.50])
        for preset in EQPreset.allCases where preset != .custom {
            #expect(try #require(preset.values).preamp == 0, "\(preset)")
        }
        #expect(Equalizer.frequencies == [32, 64, 125, 250, 500, 1_000, 2_000, 4_000, 8_000, 16_000])
    }

    @Test func editingBackToAPresetShowsItsNameAgain() {
        var eq = EQSettings()
        eq.apply(.rock)
        let original = eq.gains[4]
        eq.setGain(original + 2, band: 4)
        #expect(eq.preset == .custom)
        eq.setGain(original, band: 4)
        #expect(eq.preset == .rock)
    }

    @Test func savedPresetsPickUpTheOfficialValues() throws {
        let json = #"{"enabled":true,"preset":"rock","preamp":3,"gains":[1,1,1,1,1,1,1,1,1,1]}"#
        let eq = try JSONDecoder().decode(EQSettings.self, from: Data(json.utf8))
        #expect(eq.preset == .rock && eq.preamp == 0 && eq.gains == EQPreset.rock.values?.bands)
    }

    @Test func decodesPartialAndOutdatedState() throws {
        let json = #"{"apps":{"com.example":{"volume":0.4,"eq":{"preset":"removed","gains":[1,2,3]}}},"unknown":true}"#
        let state = try JSONDecoder().decode(PersistedState.self, from: Data(json.utf8))
        let app = try #require(state.apps["com.example"])
        #expect(state.perAppEnabled && app.volume == 0.4 && !app.muted && app.outputUID == nil)
        #expect(app.eq.preset == .custom && app.eq.gains == Array(repeating: 0, count: Equalizer.bandCount))
    }

    @Test func remembersSoundByDefaultAndKeepsSavedLevels() throws {
        let old = try JSONDecoder().decode(PersistedState.self, from: Data(#"{"perAppEnabled":false}"#.utf8))
        #expect(old.remembersSound && old.preferredDevices.isEmpty && old.deviceLevels.isEmpty && !old.perAppEnabled)

        var state = PersistedState()
        state.preferredDevices["output"] = "BuiltInSpeakerDevice"
        state.deviceLevels["input:BuiltInMicrophoneDevice"] = DeviceLevel(volume: 0.8, muted: true)
        let decoded = try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(state))
        #expect(decoded == state)
    }

    @Test func deviceSettingsSavedBeforeLevelsKeepFullVolume() throws {
        let old = try JSONDecoder().decode(DeviceAudioSettings.self, from: Data(#"{"balance":0.2}"#.utf8))
        #expect(old.volume == 1 && !old.muted && old.gain == 1)
        var settings = DeviceAudioSettings()
        settings.volume = 0.4
        #expect(settings.gain == 0.4 && settings.needsProcessing && !settings.isDefault)
        settings.muted = true
        #expect(settings.gain == 0)
    }

    @Test func newSettingsDefaultWhenMissing() throws {
        let app = try JSONDecoder().decode(AppAudioSettings.self, from: Data(#"{"volume":0.5}"#.utf8))
        #expect(app.channels == .stereo && !app.leveling && app.volume == 0.5)
        let device = try JSONDecoder().decode(DeviceAudioSettings.self, from: Data(#"{"balance":0.1}"#.utf8))
        #expect(device.delay == 0 && device.correction == nil && device.channels == .stereo)
        var changed = DeviceAudioSettings()
        changed.correction = HeadphoneCorrection(name: "x", preamp: -1, filters: [Filter(kind: .peak, frequency: 100, gain: 1)])
        #expect(changed.needsProcessing && !changed.holdsBackSource)
        let decoded = try JSONDecoder().decode(DeviceAudioSettings.self, from: JSONEncoder().encode(changed))
        #expect(decoded == changed)
        changed.correction?.enabled = false
        #expect(!changed.needsProcessing)
        #expect(device.crossfeed == .off && !device.compensatesLoudness)
        changed.crossfeed = .janMeier
        #expect(changed.needsProcessing && changed.stage.crossfeed == .janMeier)
        let feeding = try JSONDecoder().decode(DeviceAudioSettings.self, from: JSONEncoder().encode(changed))
        #expect(feeding == changed)
    }

    @Test func hiddenAppsAreRemembered() throws {
        let old = try JSONDecoder().decode(PersistedState.self, from: Data(#"{"apps":{}}"#.utf8))
        #expect(old.hiddenApps.isEmpty)
        var state = PersistedState()
        state.hiddenApps = ["com.apple.Music"]
        #expect(try JSONDecoder().decode(PersistedState.self, from: JSONEncoder().encode(state)).hiddenApps == ["com.apple.Music"])
    }

    @Test func checkingExtraOutputsTurnsMultiOutputOnAndOff() {
        var settings = AppAudioSettings()
        // Checked once, then multi-output was turned off: that device doesn't come back.
        settings.extraOutputUIDs = ["old"]
        settings.toggleExtraOutput("tv")
        #expect(settings.multiOutput && settings.extraOutputUIDs == ["tv"])
        settings.toggleExtraOutput("headphones")
        settings.toggleExtraOutput("tv")
        #expect(settings.multiOutput && settings.extraOutputUIDs == ["headphones"])
        settings.toggleExtraOutput("headphones")
        #expect(!settings.multiOutput && settings.extraOutputUIDs.isEmpty && settings.isDefault)
    }

    @Test func routingNeedsFollowTheSettings() {
        var settings = AppAudioSettings()
        #expect(settings.isDefault && !settings.needsProcessing && !settings.isSilenced)
        settings.volume = 0
        #expect(settings.isSilenced)
        settings.volume = 1.2
        #expect(settings.needsProcessing && !settings.isSilenced)
    }
}

@Suite struct FilterTests {
    private func gain(_ filter: Filter, at frequency: Double) throws -> Double {
        decibels(try #require(Biquad(filter, sampleRate: sampleRate)).magnitude(at: frequency, sampleRate: sampleRate))
    }

    @Test func shelvesAndPassesHaveTheirShapes() throws {
        let low = Filter(kind: .lowShelf, frequency: 105, gain: 6, q: 0.7)
        let (lowBass, lowTreble) = (try gain(low, at: 20), try gain(low, at: 5_000))
        #expect(abs(lowBass - 6) < 0.3 && abs(lowTreble) < 0.05)
        let high = Filter(kind: .highShelf, frequency: 8_000, gain: -4, q: 0.7)
        let (highTreble, highBass) = (try gain(high, at: 20_000), try gain(high, at: 200))
        #expect(abs(highTreble + 4) < 0.3 && abs(highBass) < 0.05)
        let highPass = Filter(kind: .highPass, frequency: 100, q: 0.7071)
        let (below, above, corner) = (try gain(highPass, at: 20), try gain(highPass, at: 2_000), try gain(highPass, at: 100))
        #expect(below < -25 && abs(above) < 0.05 && abs(corner + 3.01) < 0.05)
        let lowPass = Filter(kind: .lowPass, frequency: 2_000, q: 0.7071)
        let (cut, kept) = (try gain(lowPass, at: 10_000), try gain(lowPass, at: 100))
        #expect(cut < -25 && abs(kept) < 0.05)
    }

    @Test func flatOrUnreachableFiltersAreLeftOut() {
        #expect(Biquad(Filter(kind: .peak, frequency: 1_000, gain: 0, q: 1), sampleRate: sampleRate) == nil)
        #expect(Biquad(Filter(kind: .peak, frequency: 23_000, gain: 3, q: 1), sampleRate: sampleRate) == nil)
        #expect(Biquad(Filter(kind: .lowPass, frequency: 1_000, q: 0), sampleRate: sampleRate) == nil)
    }

    @Test func aWeightingMatchesTheStandard() throws {
        let sections = Biquad.aWeighting(sampleRate: 48_000)
        func weight(_ frequency: Double) -> Double { decibels(sections.reduce(1) { $0 * $1.magnitude(at: frequency, sampleRate: 48_000) }) }
        #expect(abs(weight(1_000)) < 0.001)
        #expect(abs(weight(100) + 19.1) < 0.1 && abs(weight(50) + 30.2) < 0.2 && abs(weight(2_000) - 1.2) < 0.1)
        // Android's sound dose uses the same coefficients (MelProcessor.cpp).
        #expect(abs(sections[0].b0 - 0.234183043) < 1e-8)
        #expect(abs(sections[0].a1 + 0.224558458) < 1e-8 && abs(sections[0].a2 - 0.012606625) < 1e-8)
        #expect(abs(sections[1].a1 + 1.893870495) < 1e-8 && abs(sections[1].a2 - 0.895159769) < 1e-8)
        #expect(abs(sections[2].a1 + 1.994614456) < 1e-8 && abs(sections[2].a2 - 0.994621707) < 1e-8)
    }

    @Test func headphoneCorrectionAppliesItsFiltersAndPreamp() {
        var correction = HeadphoneCorrection(name: "Test", preamp: -3, filters: [Filter(kind: .peak, frequency: 1_000, gain: 6, q: 1)])
        let control = StageControl()
        control.update(StageSetup(correction: correction))
        #expect(abs(decibels(response(control, frequency: 1_000).left) - 3) < 0.1)
        #expect(abs(decibels(response(control, frequency: 100).left) + 3) < 0.1)
        correction.enabled = false
        control.update(StageSetup(correction: correction))
        #expect(abs(decibels(response(control, frequency: 1_000).left)) < 0.01)
    }

    /// Table 1 of Fierro, Rämö and Välimäki's paper, whose gains are 0.485 dB above ours for their best fit.
    @Test(arguments: [(70.0, 1.0058, -0.9818, -0.9876), (60, 1.0117, -0.9791, -0.9908), (50, 1.0186, -0.9746, -0.9932), (40, 1.0271, -0.9678, -0.9949)])
    func bassShelfMatchesThePaper(level: Double, b0: Double, b1: Double, a1: Double) {
        let shelf = Biquad.bassShelf(gain: 0.524 * (80 - level) + 0.485, cutoff: LoudnessCompensation.cutoff, sampleRate: 44_100)
        #expect(abs(shelf.b0 - b0) < 6e-4 && abs(shelf.b1 - b1) < 6e-4 && abs(shelf.a1 - a1) < 6e-4, "\(shelf)")
    }

    @Test func lowVolumeGetsMoreBassButNoMoreLevel() {
        #expect(LoudnessCompensation.gain(at: 85) == 0 && abs(LoudnessCompensation.gain(at: 70) - 5.24) < 1e-9)
        #expect(LoudnessCompensation.gain(at: 20) == LoudnessCompensation.maximum)
        let control = StageControl()
        control.update(StageSetup(loudness: 6))
        let bass = decibels(response(control, frequency: 20).left), treble = decibels(response(control, frequency: 4_000).left)
        #expect(bass < 0 && bass > -0.5 && abs(treble + 6) < 0.1, "\(bass) \(treble)")
    }

    /// What bs2b itself gives for a click on the left, at 44.1 kHz: samples 0, 1, 8 and 32 of both ears.
    @Test(arguments: [
        (Crossfeed.natural, [(0.787519, 0.035434), (-0.021251, 0.032071), (-0.00788, 0.015956), (-0.000263, 0.001457)] as [(Float, Float)]),
        (.chuMoy, [(0.81625, 0.03169), (-0.019469, 0.028682), (-0.007363, 0.01427), (-0.000263, 0.001303)]),
        (.janMeier, [(0.865903, 0.022194), (-0.013982, 0.020231), (-0.005728, 0.01058), (-0.000269, 0.001146)]),
    ])
    func crossfeedMatchesTheReference(kind: Crossfeed, expected: [(Float, Float)]) {
        var filter = CrossfeedFilter(kind, sampleRate: 44_100)
        var left = [Float](repeating: 0, count: 64), right = left
        left[0] = 1
        filter.process(&left, &right, frames: 64)
        for (index, ears) in zip([0, 1, 8, 32], expected) {
            #expect(abs(left[index] - ears.0) < 2e-6 && abs(right[index] - ears.1) < 2e-6)
        }
    }

    @Test func crossfeedLeavesMonoAsLoud() {
        for kind in Crossfeed.allCases where kind != .off {
            let control = StageControl()
            control.update(StageSetup(crossfeed: kind))
            let bass = decibels(response(control, frequency: 40).left), treble = decibels(response(control, frequency: 10_000).left)
            #expect(abs(bass) < 0.1 && treble < 0 && treble > -2.5, "\(kind) \(bass) \(treble)")
        }
    }
}

@Suite struct StageEffectTests {
    private func run(_ setup: StageSetup, left: Float, right: Float, blocks: Int = 1) -> (left: Float, right: Float) {
        let control = StageControl()
        control.update(setup)
        let stage = StageProcessor(control: control, sampleRate: sampleRate)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 512), r = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        defer { l.deallocate(); r.deallocate() }
        for _ in 0..<blocks {
            l.update(repeating: left, count: 512)
            r.update(repeating: right, count: 512)
            stage.refresh()
            stage.process(l, r, frames: 512)
        }
        return (l[511], r[511])
    }

    @Test func channelModes() {
        let mono = run(StageSetup(channels: .mono), left: 0.4, right: 0.2)
        #expect(abs(mono.left - 0.3) < 1e-6 && abs(mono.right - 0.3) < 1e-6)
        let swapped = run(StageSetup(channels: .swapped), left: 0.4, right: 0.2)
        #expect(swapped.left == 0.2 && swapped.right == 0.4)
        // Balance still applies after the channels are mixed.
        let panned = run(StageSetup(gainLeft: 1, gainRight: 0.5, channels: .mono), left: 0.4, right: 0.2)
        #expect(abs(panned.left - 0.3) < 1e-6 && abs(panned.right - 0.15) < 1e-6)
    }

    @Test func nightModeCatchesASuddenBangAtOnce() {
        let control = StageControl()
        control.update(StageSetup(leveling: true))
        let stage = StageProcessor(control: control, sampleRate: sampleRate)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 512), r = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        defer { l.deallocate(); r.deallocate() }
        for block in 0..<100 {
            // Quiet for a second, then as loud as it gets.
            let level: Float = block < 94 ? 0.01 : 1
            l.update(repeating: level, count: 512)
            r.update(repeating: level, count: 512)
            stage.refresh()
            stage.process(l, r, frames: 512)
            if block == 94 {
                // From the second chunk of the block it starts in, the bang is at the level the curve gives full scale.
                let settled = powf(10, (Leveler.makeup - Leveler.reduction(at: 0)) / 20)
                #expect((32..<512).allSatisfy { abs(l[$0] - settled) < 1e-4 })
            }
        }
    }

    @Test func nightModeBringsLoudAndQuietCloser() {
        func level(_ amplitude: Float) -> Float {
            abs(run(StageSetup(leveling: true), left: amplitude, right: amplitude, blocks: 200).left)
        }
        let loud = level(0.9), quiet = level(0.01)
        // Quiet audio comes up by the makeup gain; loud audio ends up lower than it went in.
        #expect(abs(20 * log10(quiet / 0.01) - Leveler.makeup) < 0.1)
        #expect(loud < 0.9 && 20 * log10(loud / quiet) < 20 * log10(0.9 / 0.01) - 10)
    }

    @Test func switchingNightModeOffEasesBack() {
        let control = StageControl()
        control.update(StageSetup(leveling: true))
        let stage = StageProcessor(control: control, sampleRate: sampleRate)
        let l = UnsafeMutablePointer<Float>.allocate(capacity: 512), r = UnsafeMutablePointer<Float>.allocate(capacity: 512)
        defer { l.deallocate(); r.deallocate() }
        var outputs: [Float] = []
        for block in 0..<400 {
            if block == 50 { control.update(StageSetup()) }
            l.update(repeating: 0.01, count: 512)
            r.update(repeating: 0.01, count: 512)
            stage.refresh()
            stage.process(l, r, frames: 512)
            outputs.append(l[511])
        }
        // Dropping the 8 dB of makeup at once would jump by 0.015 here.
        let steps = zip(outputs.dropFirst(50), outputs.dropFirst(51)).map { abs($1 - $0) }
        #expect(steps.allSatisfy { $0 < 0.003 } && abs(outputs.last! - 0.01) < 1e-4)
    }
}

@Suite struct DelayAndMeterTests {
    @Test func delayHoldsEverythingBack() throws {
        let device = control()
        device.update(StageSetup(delay: 0.01))
        let buffers = IOBuffers(input: [2], output: [2], frames: 256)
        let route = renderer(device: device)
        var heard: [Float] = []
        for cycle in 0..<4 {
            buffers.render(route) { frame, _ in cycle == 0 && frame == 0 ? 1 : 0 }
            let data = buffers.output[0].mData!.assumingMemoryBound(to: Float.self)
            heard += (0..<256).map { data[$0 * 2] }
        }
        #expect(heard.firstIndex { $0 > 0.5 } == 480 && heard.filter { $0 != 0 }.count == 1)
    }

    @Test func changingTheDelayCrossfades() throws {
        let device = control()
        let buffers = IOBuffers(input: [2], output: [2], frames: 256)
        let route = renderer(device: device)
        var heard: [Float] = []
        for cycle in 0..<12 {
            if cycle == 6 { device.update(StageSetup(delay: 0.002)) }
            buffers.render(route) { frame, _ in Float(sin(2 * .pi * 200 * Double(cycle * 256 + frame) / sampleRate)) * 0.5 }
            let data = buffers.output[0].mData!.assumingMemoryBound(to: Float.self)
            heard += (0..<256).map { data[$0 * 2] }
        }
        // A 200 Hz sine moves at most 0.0066 per frame at this level; a jump in time would be far more.
        let steps = zip(heard, heard.dropFirst()).map { abs($1 - $0) }
        #expect(steps.max() ?? 1 < 0.02)
    }

    @Test func meterMeasuresTheAWeightedLevel() throws {
        let buffers = IOBuffers(input: [2], output: [], frames: 480)
        for (frequency, expected) in [(1_000.0, -3.01), (100, -22.1)] {
            let meter = RouteRenderer(sampleRate: sampleRate, appStage: nil, deviceStage: nil, measures: true)
            buffers.render(meter, cycles: 100) { frame, _ in Float(sin(2 * .pi * frequency * Double(frame) / sampleRate)) }
            let energy = Double(bitPattern: meter.energy.load(ordering: .relaxed))
            let frames = Double(meter.measuredFrames.load(ordering: .relaxed))
            #expect(frames == 48_000)
            #expect(abs(10 * log10(energy / frames) - expected) < 0.15, "\(frequency) Hz")
        }
    }
}
