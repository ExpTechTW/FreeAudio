import CoreAudio

/// The live picture of what plays, and what depends on how loud it plays.
extension AudioController {
    func setUpLive() {
        live.onWatch = { [weak self] watched in
            guard let self else { return }
            routes.setLive(watched)
            reconcileRoutes()
        }
        live.latency = { [weak self] in self?.defaultOutput.map { AudioDevices.outputLatency($0.id) } ?? 0 }
    }

    func setShowsSpectrum(_ shows: Bool) {
        state.showsSpectrum = shows
        scheduleSave()
    }

    /// What FreeAudio does to everything on a device, with the bass its volume calls for.
    func stage(forDevice uid: String) -> StageSetup {
        let settings = deviceSettings(for: uid)
        var stage = settings.stage
        if settings.compensatesLoudness { stage.loudness = missingBass(on: uid) }
        return stage
    }

    /// The bass, in dB, that music lacks at the device's volume, going by the level the hearing estimate expects there.
    func missingBass(on uid: String) -> Double {
        guard let device = outputDevices.first(where: { $0.uid == uid }) else { return 0 }
        let volume = level(of: device, .output).volume
        let decibels = usesSoftwareLevel(device, .output) ? 20 * log10(max(volume, 1e-4)) : decibels(volume, device)
        // Music averages around -18 dBFS.
        return LoudnessCompensation.gain(at: Exposure.reference(for: device.kind) + hearing.calibration(for: uid) + decibels - 18)
    }

    /// A volume changed, and with it the bass that goes missing.
    func followLoudness() {
        for (uid, settings) in state.devices where settings.compensatesLoudness { routes.configureDevice(uid) }
    }
}
