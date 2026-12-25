import AppKit
import CoreAudio

/// The apps using audio, and their settings.
extension AudioController {
    /// What the apps are doing, from the last snapshot.
    struct Activity {
        var ownProcesses: [AudioObjectID] = []
        var reRouters: [AudioObjectID] = []
        /// Apps playing now, and when each was last heard.
        var playingApps: Set<String> = []
        var lastPlayed: [String: Date] = [:]
        var anyPlaying = false
        var lastAnyPlaying = Date.distantPast
        /// Apps recording right now, by name, to tell in the log when a call starts or ends.
        var recordingApps: Set<String> = []
        /// Output devices each running app plays to, and when it was last seen playing there.
        var usedDevices: [String: [String: Date]] = [:]
        /// The outputs apps are sent to whose level is followed.
        var shownAppOutputs: Set<String> = []

        /// When a route's source was last heard: now while it plays.
        func lastActive(_ source: RouteKey.Source, now: Date) -> Date {
            switch source {
            case .app(let id): playingApps.contains(id) ? now : lastPlayed[id] ?? .distantPast
            case .system, .meter: anyPlaying ? now : lastAnyPlaying
            }
        }
    }

    // MARK: - Settings

    func settings(for app: AudioApp) -> AppAudioSettings { state.apps[app.id] ?? AppAudioSettings() }

    func updateSettings(for app: AudioApp, _ change: (inout AppAudioSettings) -> Void) {
        var settings = settings(for: app)
        change(&settings)
        setSettings(settings, forApp: app.id, name: app.name)
    }

    func resetSettings(forApp id: String) {
        setSettings(AppAudioSettings(), forApp: id, name: nil)
    }

    func resetAllAppSettings() {
        for id in state.apps.keys { resetSettings(forApp: id) }
    }

    private func setSettings(_ settings: AppAudioSettings, forApp id: String, name: String?) {
        let old = state.apps[id] ?? AppAudioSettings()
        guard settings != old else { return }
        if settings.isDefault {
            state.apps[id] = nil
            // A hidden app stays listed in Settings under its name.
            if !isHidden(id) { state.appNames[id] = nil }
        } else {
            state.apps[id] = settings
            if let name { state.appNames[id] = name }
        }
        routes.configureApp(id)
        // Anything else only changes what its routes do to the sound, which they have just been told: dragging a
        // slider leaves the devices and routes alone.
        if settings.routing != old.routing { outputsChanged() }
        scheduleSave()
        wakeTimer()
    }

    func stage(forApp id: String) -> StageSetup {
        var stage = (state.apps[id] ?? AppAudioSettings()).stage
        if appOutputMissing(id) { (stage.gainLeft, stage.gainRight) = (0, 0) }
        return stage
    }

    /// An app whose chosen output device isn't connected is silenced rather than moved to another device.
    func appOutputMissing(_ id: String) -> Bool {
        guard state.locksDevices, let uid = state.apps[id]?.outputUID else { return false }
        return !outputDevices.contains { $0.uid == uid }
    }

    func setPerAppEnabled(_ enabled: Bool) {
        state.perAppEnabled = enabled
        reconcileRoutes()
        scheduleSave()
    }

    // MARK: - Listing

    func isHidden(_ id: String) -> Bool { state.hiddenApps.contains(id) }

    /// Leaves an app out of the menu bar panel, or brings it back.
    func setHidden(_ hidden: Bool, app id: String, name: String) {
        state.hiddenApps.removeAll { $0 == id }
        if hidden {
            state.hiddenApps = (state.hiddenApps + [id]).sorted()
            state.appNames[id] = name
        } else if state.apps[id] == nil {
            state.appNames[id] = nil
        }
        updateVisibleApps(now: Date())
        scheduleSave()
    }

    /// Running apps, and apps with settings or hidden that aren't running, by name.
    var knownApps: [AudioApp] {
        let others = Set(state.apps.keys).union(state.hiddenApps).subtracting(runningApps.map(\.id)).map(installedApp)
        return (runningApps + others).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func knownApp(_ id: String) -> AudioApp? {
        if let running = runningApps.first(where: { $0.id == id }) { return running }
        return state.apps[id] != nil || isHidden(id) ? installedApp(id) : nil
    }

    private func installedApp(_ id: String) -> AudioApp {
        let app = AppCatalog.app(id)
        return AudioApp(id: id, name: state.appNames[id] ?? app.name ?? id, icon: app.icon, processes: [], isPlaying: false)
    }

    func updateVisibleApps(now: Date) {
        let visible = runningApps.filter {
            // Paused apps stay listed for a while, so their row doesn't vanish mid-adjustment.
            !isHidden($0.id)
                && (state.apps[$0.id] != nil || $0.isPlaying || now.timeIntervalSince(activity.lastPlayed[$0.id] ?? .distantPast) < 600)
        }
        if visible != apps { apps = visible }
    }

    // MARK: - Following

    /// Called by the process monitor whenever an app starts or stops using audio, or moves to another device.
    func processesChanged() {
        let snapshot = monitor.snapshot
        let now = Date()
        activity.ownProcesses = snapshot.ownProcesses
        activity.reRouters = snapshot.reRouters
        if snapshot.conflictingApps != conflictingApps { conflictingApps = snapshot.conflictingApps }
        // Playing now, or just stopped.
        if snapshot.anyPlaying || activity.anyPlaying { activity.lastAnyPlaying = now }
        activity.anyPlaying = snapshot.anyPlaying
        for app in snapshot.apps where app.isPlaying || activity.playingApps.contains(app.id) { activity.lastPlayed[app.id] = now }
        activity.playingApps = Set(snapshot.apps.filter(\.isPlaying).map(\.id))
        if snapshot.apps != runningApps { runningApps = snapshot.apps }
        // A call starting or ending is when macOS moves and unmutes microphones.
        let recording = Set(snapshot.apps.filter { $0.processes.contains { snapshot.recording[$0] != nil } }.map(\.name))
        if engineEnabled, recording != activity.recordingApps {
            for name in recording.subtracting(activity.recordingApps).sorted() { Log.info("app", "\(name) 開始錄音") }
            for name in activity.recordingApps.subtracting(recording).sorted() { Log.info("app", "\(name) 停止錄音") }
        }
        activity.recordingApps = recording
        let running = Set(snapshot.apps.map(\.id))
        activity.lastPlayed = activity.lastPlayed.filter { running.contains($0.key) }
        activity.usedDevices = activity.usedDevices.filter { running.contains($0.key) }
        updateVisibleApps(now: now)
        // An app sent to a device of its own just started or quit: that device's level shows, or no longer does.
        let appOutputs = Set(appOutputs.map(\.device.uid))
        if appOutputs != activity.shownAppOutputs {
            activity.shownAppOutputs = appOutputs
            outputsChanged()
        } else {
            reconcileRoutes()
        }
        wakeTimer()
    }

    /// Output devices the app plays to; see `RoutePlan.devicesInUse`.
    func devicesInUse(_ app: AudioApp) -> [String] {
        let ids = Set(app.processes.flatMap { monitor.snapshot.playing[$0] ?? [] })
        let current = outputDevices.filter { ids.contains($0.id) }.map(\.uid)
        let seen = RoutePlan.devicesInUse(seen: activity.usedDevices[app.id] ?? [:], current: current, now: Date())
        activity.usedDevices[app.id] = seen
        return seen.keys.sorted()
    }
}
