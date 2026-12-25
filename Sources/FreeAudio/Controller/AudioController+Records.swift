import CoreAudio
import Foundation

/// What the statistics and the hearing estimate are told every second.
extension AudioController {
    /// Counts a second for every device an app plays to or records from, and for every app playing or recording,
    /// with its volume, whether it's muted, and the devices it uses. An app FreeAudio renders plays where FreeAudio
    /// does, so its own muted output doesn't count for a device.
    func recordUsage(seconds: Double, at date: Date) {
        let snapshot = monitor.snapshot
        guard usage.settings.tracking, !snapshot.playing.isEmpty || !snapshot.recording.isEmpty else { return }
        let own = Set(snapshot.ownProcesses)
        let outputs = Set(snapshot.playing.filter { !routes.takenOver.contains($0.key) }.values.joined())
        let inputs = Set(snapshot.recording.filter { !own.contains($0.key) }.values.joined())
        var uses = outputDevices.filter { outputs.contains($0.id) }.map { use($0, .output) }
            + inputDevices.filter { inputs.contains($0.id) }.map { use($0, .input) }
        for app in runningApps {
            let playing = app.processes.compactMap { snapshot.playing[$0] }
            if !playing.isEmpty {
                let settings = settings(for: app)
                let playsOn = Set(playing.joined())
                // Heard where FreeAudio sends it, when it has a device of its own.
                let chosen = settings.outputUID.flatMap { uid in outputDevices.first { $0.uid == uid } }
                let devices = chosen.map { [$0.uid] + (settings.multiOutput ? settings.extraOutputUIDs : []) }
                    ?? outputDevices.filter { playsOn.contains($0.id) }.map(\.uid)
                uses.append(UsageStats.Use(
                    source: SourceKey(kind: .playingApp, key: app.id), name: app.name, volume: settings.volume,
                    muted: settings.muted || appOutputMissing(app.id), devices: devices.map { SourceKey(kind: .output, key: $0) }
                ))
            }
            let recording = app.processes.compactMap { snapshot.recording[$0] }
            if !recording.isEmpty {
                let recordsFrom = Set(recording.joined())
                let microphones = inputDevices.filter { recordsFrom.contains($0.id) }
                // A recording app's volume is its microphone's.
                let microphone = microphones.first.map { level(of: $0, .input) }
                uses.append(UsageStats.Use(
                    source: SourceKey(kind: .recordingApp, key: app.id), name: app.name, volume: microphone?.volume ?? 0,
                    muted: microphone?.muted ?? false, devices: microphones.map { SourceKey(kind: .input, key: $0.uid) }
                ))
            }
        }
        usage.record(uses, seconds: seconds, at: date)
    }

    private func use(_ device: AudioDevice, _ direction: DeviceDirection) -> UsageStats.Use {
        let level = level(of: device, direction)
        return UsageStats.Use(source: SourceKey(kind: direction == .output ? .output : .input, key: device.uid), name: device.name,
                              volume: level.volume, muted: level.muted)
    }

    /// The meter only runs while something plays; a second it didn't measure was silent.
    func recordHearing(elapsed: Double, at date: Date) {
        guard hearing.settings.monitoring, let device = defaultOutput else { return }
        let measurement = routes.takeMeasurement()
        let level = level(of: device, .output)
        hearing.record(
            meanSquare: measurement?.meanSquare, seconds: measurement?.seconds ?? elapsed, device: device, volume: level.volume,
            volumeDecibels: decibels(level.volume, device), muted: level.muted, at: date
        )
    }

    /// The device's output level in dB at `volume`, from its own scale; FreeAudio's software level is already in
    /// what the meter hears. Worked out again only when the volume changes.
    private func decibels(_ volume: Double, _ device: AudioDevice) -> Double {
        guard !usesSoftwareLevel(device, .output) else { return 0 }
        if let cached = volumeDecibels, cached.uid == device.uid, cached.volume == volume { return cached.decibels }
        let decibels = AudioDevices.decibels(volume, device) ?? Exposure.approximateDecibels(volume: volume)
        volumeDecibels = (device.uid, volume, decibels)
        return decibels
    }
}
