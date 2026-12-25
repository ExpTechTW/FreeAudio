import CoreAudio

/// The outputs everything or an app plays on, and what FreeAudio does to the sound on each.
extension AudioController {
    func deviceSettings(for uid: String) -> DeviceAudioSettings { state.devices[uid] ?? DeviceAudioSettings() }

    func updateDeviceSettings(for device: AudioDevice, _ change: (inout DeviceAudioSettings) -> Void) {
        var settings = deviceSettings(for: device.uid)
        change(&settings)
        setDeviceSettings(settings, uid: device.uid, name: device.name)
    }

    func resetDeviceSettings(uid: String) {
        setDeviceSettings(DeviceAudioSettings(), uid: uid, name: nil)
    }

    private func setDeviceSettings(_ settings: DeviceAudioSettings, uid: String, name: String?) {
        let old = deviceSettings(for: uid)
        guard settings != old else { return }
        state.devices[uid] = settings.isDefault ? nil : settings
        if let name { state.deviceNames[uid] = name }
        routes.configureDevice(uid)
        // A device without a volume control shows the level kept here.
        if (settings.volume, settings.muted) != (old.volume, old.muted) { refreshVolumes() }
        // Anything else only changes what the device's routes do to the sound, which they have just been told.
        if (settings.needsProcessing, settings.holdsBackSource) != (old.needsProcessing, old.holdsBackSource) { reconcileRoutes() }
        scheduleSave()
        wakeTimer()
    }

    // MARK: - Several outputs

    /// Outputs playing a copy of the default one while multi-output is on: checked, connected, and not the default.
    var extraOutputs: [AudioDevice] {
        guard state.globalMultiOutput else { return [] }
        return state.globalOutputUIDs.compactMap { uid in outputDevices.first { $0.uid == uid && $0.id != outputDeviceID } }
    }

    /// Checks or unchecks an output to play along with the main one, like an AirPlay speaker; see `MultiOutput.toggle`.
    /// Checking one turns multi-output on, and unchecking the last one that's connected turns it off.
    func toggleOutput(_ device: AudioDevice) {
        let connected = Set(outputDevices.map(\.uid))
        guard let main = defaultOutput,
              let next = MultiOutput.toggle(
                  device.uid, in: .init(main: main.uid, extras: state.globalMultiOutput ? state.globalOutputUIDs : []), connected: connected
              ) else { return }
        let on = next.extras.contains { $0 != next.main && connected.contains($0) }
        state.globalMultiOutput = on
        state.globalOutputUIDs = on ? next.extras : []
        state.deviceNames[device.uid] = device.name
        scheduleSave()
        if next.main != main.uid, let newMain = outputDevices.first(where: { $0.uid == next.main }) {
            select(newMain, .output)
        } else {
            outputsChanged()
        }
    }

    /// Output devices running apps are sent to, other than the ones everything plays on, with the apps sent there.
    var appOutputs: [(device: AudioDevice, apps: [AudioApp])] {
        guard state.perAppEnabled else { return [] }
        let playing = Set(([defaultOutput].compactMap(\.self) + extraOutputs).map(\.uid))
        let sent = Dictionary(grouping: runningApps) { state.apps[$0.id]?.outputUID }
        // `outputDevices` is in the order the names sort in.
        return outputDevices.compactMap { device in
            guard !playing.contains(device.uid), let apps = sent[device.uid] else { return nil }
            return (device, apps)
        }
    }

    /// The device an app is sent to, when it's muted or at zero, so the app can't be heard.
    func silentOutput(forApp id: String) -> AudioDevice? {
        guard let uid = state.apps[id]?.outputUID, let device = outputDevices.first(where: { $0.uid == uid }) else { return nil }
        return level(of: device, .output).isSilent ? device : nil
    }

    /// The outputs in use changed: follows their levels, and gives them the routes they need.
    func outputsChanged() {
        refreshVolumes()
        installVolumeListeners()
        reconcileRoutes()
    }
}
