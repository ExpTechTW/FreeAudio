import AppKit
import CoreAudio
import Observation

/// Follows the devices and the apps playing on them, applies the settings to both, and says which routes that takes.
///
/// What it does is sorted by topic into the extensions next to this file. Only the controller changes its properties.
@MainActor
@Observable
final class AudioController {
    // MARK: Shown

    var outputDevices: [AudioDevice] = []
    var inputDevices: [AudioDevice] = []
    var outputDeviceID = AudioDeviceID(kAudioObjectUnknown)
    var inputDeviceID = AudioDeviceID(kAudioObjectUnknown)
    /// Volume and mute of the default input and output, and of the extra outputs while multi-output is on,
    /// keyed like `PersistedState.deviceLevels`.
    var levels: [String: DeviceLevelState] = [:] {
        didSet { if levels != oldValue { followLoudness() } }
    }
    /// Running apps that played recently or have saved settings.
    var apps: [AudioApp] = []
    /// Every app that has used audio since it started, playing or not.
    var runningApps: [AudioApp] = []
    /// Other audio tools that are processing audio right now; running both leads to doubled sound.
    var conflictingApps: [String] = []
    var permission: AudioCapturePermission.Status
    var lastError: String?
    var state: PersistedState
    /// Chosen devices that aren't connected; their directions are silenced until they're back.
    var missingDevices: [DeviceDirection: MissingDevice] = [:]
    /// Devices something else switched to while devices are kept, which FreeAudio keeps silent; see `LockedDevice`.
    var lockedDevices: [DeviceDirection: LockedDevice] = [:]

    // MARK: Kept between changes

    let engineEnabled: Bool
    let showsWarnings: Bool
    let usage: UsageStats
    let hearing: HearingMonitor
    let routes = RouteEngine()
    @ObservationIgnored private(set) lazy var live = LiveSound(ring: routes.ring)
    private let history: HistoryStore?
    @ObservationIgnored private(set) lazy var monitor = ProcessMonitor { [weak self] in self?.processesChanged() }
    @ObservationIgnored var switching = Switching()
    @ObservationIgnored var writes = LevelWrites()
    @ObservationIgnored var hold = HoldState()
    @ObservationIgnored var restoring = Restoring()
    @ObservationIgnored var activity = Activity()
    @ObservationIgnored var volumeDecibels: (uid: String, volume: Double, decibels: Double)?
    @ObservationIgnored private(set) var devicesListed = false
    @ObservationIgnored private var systemListeners: [PropertyListener] = []
    @ObservationIgnored private var observers: [NSObjectProtocol] = []
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var lastTick = Date()
    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var deviceRefreshScheduled = false
    @ObservationIgnored private var requestingPermission = false
    /// FreeAudio asks by itself once per launch; after that only when the user asks.
    @ObservationIgnored private var askedAutomatically = false
    @ObservationIgnored private var lastPermissionCheck = Date.distantPast

    init(engineEnabled: Bool = true, showsWarnings: Bool = true) {
        self.engineEnabled = engineEnabled
        self.showsWarnings = showsWarnings
        let state = PersistedState.load()
        self.state = state
        // Previews and tests keep their numbers in memory and write no log.
        let support = engineEnabled ? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first : nil
        if let support {
            Log.start(folder: support.appendingPathComponent("FreeAudio/logs"))
            Log.info("app", "啟動 FreeAudio \(BuildInfo.current.label)（\(ProcessInfo.processInfo.operatingSystemVersionString)）")
            Log.info("app", "設定：鎖定裝置 \(state.locksDevices)、記住聲音 \(state.remembersSound)、麥克風跟著輸出 \(state.inputFollowsOutput)、"
                + "新裝置靜音 \(state.newDevicesSilent)；在 FreeAudio 靜音的麥克風 \(state.mutedMicrophones ?? [])、音量被壓到 0% 的 \(state.parkedMicrophones)")
        }
        history = support.flatMap { HistoryStore(file: $0.appendingPathComponent("FreeAudio/history.sqlite")) }
        usage = UsageStats(store: history)
        hearing = HearingMonitor(store: history)
        permission = AudioCapturePermission.status
        lastPermissionCheck = Date()
        // Previews and tests (engine off) must not touch the user's devices.
        if engineEnabled { planRestore() }

        routes.appStage = { [weak self] in self?.stage(forApp: $0) ?? StageSetup() }
        routes.deviceStage = { [weak self] in self?.stage(forDevice: $0) ?? StageSetup() }
        routes.onStale = { [weak self] in self?.reconcileRoutes() }
        setUpLive()
        hearing.onMonitoringChange = { [weak self] in self?.reconcileRoutes() }
        refreshDevices()
        systemListeners = [
            kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice, kAudioHardwarePropertyDefaultInputDevice,
        ].compactMap { selector in
            PropertyListener(CA.system, CA.address(selector)) { [weak self] in self?.scheduleDeviceRefresh() }
        }
        monitor.start()
        startTimer()
        observers = [
            NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.shutdown() }
            },
            // Aggregate devices don't always survive sleep.
            NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.rescanAfterWake() }
            },
        ]
    }

    func shutdown() {
        Log.info("app", "結束")
        saveTask?.cancel()
        state.save()
        usage.save()
        hearing.save()
        history?.close()
        timer?.invalidate()
        routes.removeAll()
        Log.flush()
    }

    func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
            self?.state.save()
        }
    }

    // MARK: - Devices

    var defaultOutput: AudioDevice? { outputDevices.first { $0.id == outputDeviceID } }
    var defaultInput: AudioDevice? { inputDevices.first { $0.id == inputDeviceID } }

    func devices(_ direction: DeviceDirection) -> [AudioDevice] { direction == .output ? outputDevices : inputDevices }
    func defaultDevice(_ direction: DeviceDirection) -> AudioDevice? { direction == .output ? defaultOutput : defaultInput }

    func deviceName(uid: String) -> String {
        outputDevices.first { $0.uid == uid }?.name ?? state.deviceNames[uid] ?? uid
    }

    /// "MacBook Pro Speakers（輸出）", for the log.
    func describe(_ device: AudioDevice, _ direction: DeviceDirection) -> String { "\(device.name)（\(direction.logName)）" }

    /// How a device is named in the settings kept by direction, e.g. "output:<uid>".
    func levelKey(_ device: AudioDevice, _ direction: DeviceDirection) -> String { "\(direction.key):\(device.uid)" }

    /// Reads the devices again and brings everything that depends on them up to date.
    func refreshDevices() {
        let before = outputDevices + inputDevices
        let outputs = AudioDevices.list(.output), inputs = AudioDevices.list(.input)
        if engineEnabled {
            logConnections(outputs, outputDevices, .output)
            logConnections(inputs, inputDevices, .input)
            takeOverMicrophoneMutes(inputs)
            quietNewDevices(outputs: outputs, inputs: inputs)
        }
        if outputs != outputDevices { outputDevices = outputs }
        if inputs != inputDevices { inputDevices = inputs }
        restoreRememberedSound()
        for direction in DeviceDirection.allCases {
            let current = AudioDevices.defaultDevice(direction)
            let previous = direction == .output ? outputDeviceID : inputDeviceID
            guard current != previous else { continue }
            if direction == .output { outputDeviceID = current } else { inputDeviceID = current }
            let ours = switching.target.removeValue(forKey: direction) == current
            if engineEnabled {
                let name = { (id: AudioDeviceID) in (before + outputs + inputs).first { $0.id == id }?.name ?? "無" }
                Log.info("device", "預設\(direction.logName)：\(name(previous)) → \(name(current))（\(ours ? "FreeAudio" : devicesListed ? "系統或其他 App" : "啟動時")）")
            }
            switching.lastChange[direction] = .init(at: Date(), from: previous, byFreeAudio: ours, handled: !devicesListed)
            if !state.locksDevices { rememberDefault(direction, previous: previous) }
        }
        devicesListed = true
        let keptMicrophone = engineEnabled && followOrKeepMicrophone()
        if engineEnabled, state.locksDevices {
            enforceDeviceLock(.output)
            // The microphone was just put back; the lock has nothing to report about it.
            if !keptMicrophone { enforceDeviceLock(.input) }
        }
        // With nothing remembered yet, the devices in use now are the ones to come back to.
        if state.remembersSound || state.locksDevices {
            for direction in DeviceDirection.allCases where restoring.defaults[direction] == nil { chooseIfUnset(direction) }
        }
        for direction in DeviceDirection.allCases where missingDevices[direction] == nil { releaseSilenced(direction) }
        for id in state.apps.keys { routes.configureApp(id) }
        installMuteGuards()
        holdMicrophoneMutes()
        outputsChanged()
    }

    private func logConnections(_ now: [AudioDevice], _ before: [AudioDevice], _ direction: DeviceDirection) {
        // The first listing at launch isn't a connection.
        guard devicesListed else { return }
        for device in now where !before.contains(where: { $0.uid == device.uid }) { Log.info("device", "連接 \(describe(device, direction))") }
        for device in before where !now.contains(where: { $0.uid == device.uid }) { Log.info("device", "中斷 \(describe(device, direction))") }
    }

    private func scheduleDeviceRefresh() {
        guard !deviceRefreshScheduled else { return }
        deviceRefreshScheduled = true
        Task { [weak self] in
            self?.deviceRefreshScheduled = false
            self?.refreshDevices()
        }
    }

    /// Re-reads devices, apps and permission, and rebuilds every route.
    func rescan() {
        Log.info("app", "重新掃描裝置與 App")
        routes.removeAll()
        lastError = nil
        permission = AudioCapturePermission.status
        lastPermissionCheck = Date()
        refreshDevices()
        monitor.reload()
    }

    private func rescanAfterWake() {
        Log.info("app", "從睡眠喚醒")
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            self?.rescan()
        }
    }

    // MARK: - Every second

    /// Seconds between ticks while something plays or records, and while nothing does.
    private static let interval = 1.0, idleInterval = 5.0

    private func startTimer() {
        let timer = Timer(timeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        // Lets macOS wake the processor for several timers at once.
        timer.tolerance = 0.1
        // Common modes keep it running while a warning is on screen.
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    /// Nothing has played for a while and nothing records, renders, or waits: there's nothing to count or to follow
    /// that a notification doesn't tell.
    private func isIdle(at now: Date) -> Bool {
        !activity.anyPlaying && now.timeIntervalSince(activity.lastAnyPlaying) > 20 && activity.recordingApps.isEmpty
            && routes.isQuiet && permission == .authorized
    }

    /// Back to a tick a second, when something starts to play or a setting changes.
    func wakeTimer() {
        guard let timer, timer.fireDate.timeIntervalSinceNow > Self.interval else { return }
        lastTick = Date()
        timer.fireDate = lastTick.addingTimeInterval(Self.interval)
    }

    private func tick() {
        let now = Date()
        if now.timeIntervalSince(lastPermissionCheck) > (permission == .authorized ? 30 : 2) { refreshPermission() }
        // In case a change came without a notification.
        holdMicrophoneMutes()
        updateVisibleApps(now: now)
        routes.poll(now: now) { [activity] in activity.lastActive($0, now: now) }
        let idle = isIdle(at: now)
        // Across sleep the gap isn't time anything was in use.
        let elapsed = min(now.timeIntervalSince(lastTick), idle ? Self.idleInterval + 1 : 2)
        lastTick = now
        if engineEnabled {
            recordUsage(seconds: elapsed, at: now)
            recordHearing(elapsed: elapsed, at: now)
            usage.tick(at: now)
            hearing.tick(at: now)
        }
        // Also lets devices an app left drain, lingering routes go, and failed routes try again.
        reconcileRoutes()
        if idle { timer?.fireDate = now.addingTimeInterval(Self.idleInterval) }
    }

    // MARK: - Permission

    func openPrivacySettings() { AudioCapturePermission.openSystemSettings() }

    private func refreshPermission() {
        lastPermissionCheck = Date()
        let status = AudioCapturePermission.status
        guard status != permission else { return }
        permission = status
        reconcileRoutes()
    }

    /// Shows the macOS prompt for System Audio Recording. Without an answer FreeAudio
    /// isn't listed in Privacy & Security, so the user can't turn it on there either.
    func requestPermission() {
        guard !requestingPermission else { return }
        requestingPermission = true
        // Bring the menu bar app forward so the prompt isn't left behind other windows.
        NSApp.activate()
        let asked = AudioCapturePermission.request { [weak self] granted in
            Task { @MainActor [weak self] in self?.finishPermissionRequest(granted: granted) }
        }
        if !asked {
            // Without the prompt API, macOS asks by itself when a route starts.
            requestingPermission = false
            permission = .unknown
            reconcileRoutes()
        }
    }

    private func finishPermissionRequest(granted: Bool) {
        requestingPermission = false
        lastPermissionCheck = Date()
        permission = granted ? .authorized : AudioCapturePermission.status
        reconcileRoutes()
    }

    // MARK: - Routes

    func reconcileRoutes() {
        guard engineEnabled else { return }
        var desired = desiredRoutes()
        if !desired.isEmpty, permission == .denied || permission == .notDetermined {
            desired = [:]
            if permission == .notDetermined, !askedAutomatically {
                askedAutomatically = true
                requestPermission()
            }
        }
        // Without the permission nothing renders, so there's no route to keep a moment longer either.
        routes.reconcile(desired, running: permission == .denied ? [] : Set(runningApps.map(\.id)))
        if routes.lastError != lastError { lastError = routes.lastError }
    }

    private func desiredRoutes() -> [RouteKey: RouteSpec] {
        // Without knowing our own process, a system tap could capture FreeAudio's output.
        guard let defaultUID = defaultOutput?.uid, !activity.ownProcesses.isEmpty else { return [:] }
        return RoutePlan.routes(
            defaultUID: defaultUID,
            outputs: Set(outputDevices.map(\.uid)),
            silenced: Set(switching.silencers.keys),
            state: state,
            apps: !state.perAppEnabled ? [] : runningApps.filter { state.apps[$0.id] != nil }.map { app in
                RoutePlan.App(id: app.id, processes: app.processes, playsOn: devicesInUse(app), outputMissing: appOutputMissing(app.id))
            },
            own: activity.ownProcesses + activity.reRouters,
            meter: hearing.settings.monitoring || live.isWatched
        )
    }
}

#if DEBUG
extension AudioController {
    /// Lets layout snapshots and tests show a missing device without touching real ones.
    func previewMissing(_ direction: DeviceDirection, name: String, warn: Bool = false) {
        missingDevices[direction] = MissingDevice(uid: "preview", name: name)
        if warn { scheduleWarning() }
    }

    func previewReconnected(_ direction: DeviceDirection) {
        missingDevices[direction] = nil
        dismissWarning()
    }

    func previewLocked(_ direction: DeviceDirection, _ device: AudioDevice, chosen: AudioDevice) {
        lockedDevices[direction] = LockedDevice(device: device, chosen: chosen)
    }
}
#endif
