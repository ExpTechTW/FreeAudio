import Foundation
import Testing
@testable import FreeAudio

@Suite struct CorrectionTests {
    @Test func readsAnAutoEqProfile() throws {
        let text = """
        Preamp: -6.2 dB
        Filter 1: ON LSC Fc 105 Hz Gain 6.5 dB Q 0.70
        Filter 2: ON PK Fc 2000 Hz Gain -3.1 dB Q 1.41
        Filter 3: OFF PK Fc 3000 Hz Gain 2.0 dB Q 1.00
        # a comment
        Filter 4: ON HSC Fc 10000 Hz Gain -4.0 dB Q 0.70
        Filter 5: ON PK Fc 500 Hz Gain 1.0 dB BW Oct 1.0
        Filter 6: ON NO Fc 100 Hz
        Filter 7: ON HP Fc 20 Hz
        """
        let profile = try #require(HeadphoneCorrection.parse(text, name: "HD 600"))
        #expect(profile.name == "HD 600" && profile.preamp == -6.2 && profile.enabled)
        #expect(profile.filters.map(\.kind) == [.lowShelf, .peak, .highShelf, .peak, .highPass])
        #expect(profile.filters[0] == Filter(kind: .lowShelf, frequency: 105, gain: 6.5, q: 0.7))
        #expect(abs(profile.filters[3].q - 2.squareRoot()) < 1e-9)
        #expect(profile.filters[4].q == 0.7071 && profile.filters[4].gain == 0)
    }

    @Test func textWithoutFiltersIsNotAProfile() {
        #expect(HeadphoneCorrection.parse("Preamp: -3 dB\nhello", name: "x") == nil)
        #expect(HeadphoneCorrection.parse("", name: "x") == nil)
    }

    @Test func keepsOnlyTheFiltersThereIsRoomFor() throws {
        let text = (1...40).map { "Filter \($0): ON PK Fc \(100 * $0) Hz Gain 1 dB Q 1" }.joined(separator: "\n")
        #expect(try #require(HeadphoneCorrection.parse(text, name: "x")).filters.count == FilterSet.correctionCapacity)
    }

    @Test func copiedTextReadsBackTheSame() throws {
        let filters = [
            Filter(kind: .lowShelf, frequency: 105, gain: 6.5, q: 0.7), Filter(kind: .peak, frequency: 1_234.5, gain: -3.1, q: 1.41),
            Filter(kind: .highShelf, frequency: 10_000, gain: -4, q: 0.7), Filter(kind: .lowPass, frequency: 18_000, q: 0.707), Filter(kind: .highPass, frequency: 20, q: 1),
        ]
        let profile = HeadphoneCorrection(name: "x", preamp: -6.2, filters: filters)
        #expect(HeadphoneCorrection.parse(profile.text, name: "x") == profile, "\(profile.text)")
    }

    @Test func curveAddsUpItsFilters() {
        var profile = HeadphoneCorrection(name: "x", preamp: -2, filters: [
            Filter(kind: .peak, frequency: 1_000, gain: 6, q: 1), Filter(kind: .peak, frequency: 1_000, gain: 3, q: 1),
        ])
        // The preamp isn't part of the curve.
        #expect(abs(profile.gain(at: 1_000) - 9) < 0.01 && abs(profile.peak - 9) < 0.02 && abs(profile.gain(at: 30)) < 0.1)
        #expect(profile.reach == 15)
        profile.filters[0].gain = -18
        #expect(profile.reach == 20)
        #expect(HeadphoneCorrection(name: "x", preamp: 0, filters: []).peak == 0)
    }

    @Test func anEmptyCurveChangesNothing() {
        var settings = DeviceAudioSettings()
        settings.correction = HeadphoneCorrection(name: "x", preamp: 0, filters: [])
        #expect(!settings.needsProcessing && settings.processing.isEmpty)
        settings.correction?.preamp = -3
        #expect(settings.needsProcessing)
        settings.correction?.enabled = false
        #expect(!settings.needsProcessing)
    }

    @Test func namesNotesAndFrequencies() {
        #expect(Pitch.name(of: 440) == "A4" && Pitch.name(of: 261.63) == "C4" && Pitch.name(of: 27.5) == "A0" && Pitch.name(of: 20) == "D♯0")
        #expect(hertz(440) == "440 Hz" && hertz(1_250) == "1.25 kHz" && hertz(12_345) == "12.3 kHz" && signed(-3.14) == "−3.1")
    }
}
