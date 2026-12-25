import CoreAudio

/// The live picture of what plays.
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
}
