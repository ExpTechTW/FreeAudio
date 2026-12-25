import CoreAudio
import Foundation

/// Volume and mute of the devices.
extension AudioController {
    /// Who last changed each level, keyed like `levels`, to tell FreeAudio's own changes from everyone else's.
    struct LevelWrites {
        /// When the panel last set each level.
        var bySlider: [String: Date] = [:]
        /// When FreeAudio itself last changed each level: a change seen soon after is its own.
        var own: [String: Date] = [:]
        /// Each device's mute as last seen while it was shown; kept after it stops being shown.
        var lastSeenMuted: [String: Bool] = [:]
        /// Volumes to give back to outputs without a mute control, muted by parking them at zero; by UID.
        var parked: [String: Double] = [:]
        var refreshScheduled = false
        var observed: [String] = []
        var listeners: [PropertyListener] = []
    }

    enum MicrophoneState { case on, muted, unavailable }

    /// For the menu bar icon: no usable microphone (none at all, or the chosen one is missing), muted, or on.
    var microphoneState: MicrophoneState {
        if inputDevices.isEmpty || missingDevices[.input] != nil { return .unavailable }
        return defaultInput.map { level(of: $0, .input).muted } == true ? .muted : .on
    }

    func level(of device: AudioDevice, _ direction: DeviceDirection) -> DeviceLevelState {
        if let level = levels[levelKey(device, direction)] { return level }
        // One the panel doesn't follow: asked directly.
        if usesSoftwareLevel(device, direction) {
            let settings = deviceSettings(for: device.uid)
            return DeviceLevelState(volume: settings.volume, muted: settings.muted, adjustable: false)
        }
        return DeviceLevelState(volume: AudioDevices.volume(device, direction) ?? 1, muted: AudioDevices.isMuted(device, direction), adjustable: false)
    }

    /// An output without a volume control gets its level from FreeAudio, applied to what FreeAudio renders on it.
    func usesSoftwareLevel(_ device: AudioDevice, _ direction: DeviceDirection) -> Bool { direction == .output && !device.hasVolume }

    // MARK: - Changing

    func setVolume(_ volume: Double, for device: AudioDevice, _ direction: DeviceDirection) {
        let key = levelKey(device, direction)
        let volume = volume.clamped(to: 0...1)
        let shown = level(of: device, direction)
        // A slider can report its current value again, e.g. when it appears; that isn't a change.
        guard abs(volume - shown.volume) > 0.0005 else { return }
        // A drag is one line: its first step.
        let now = Date()
        if now.timeIntervalSince(writes.bySlider[key] ?? .distantPast) > 1 {
            Log.info("level", "介面把 \(describe(device, direction)) 的音量從 \(percent(shown.volume)) 調成 \(percent(volume))")
        }
        levels[key]?.volume = volume
        writes.bySlider[key] = now
        if usesSoftwareLevel(device, direction) {
            updateDeviceSettings(for: device) { $0.volume = volume }
        } else {
            writeVolume(volume, device, direction, nil)
        }
        // Like the system controls, moving the slider un-mutes, at the level it was moved to.
        if volume > 0, shown.muted {
            writes.parked[device.uid] = nil
            if direction == .input { state.parkedMicrophones[device.uid] = nil }
            setMuted(false, device, direction, "拖動音量滑桿")
        }
    }

    func toggleMute(_ device: AudioDevice, _ direction: DeviceDirection) {
        setMuted(!level(of: device, direction).muted, device, direction, "按下靜音按鈕")
    }

    /// What a keyboard shortcut does to the default microphone: mutes it, unmutes it, or switches between the two, as
    /// the panel's button does. Returns the microphone and whether it's muted now; `nil` when there's none to use.
    @discardableResult
    func applyShortcut(_ action: ShortcutAction) -> (device: AudioDevice, muted: Bool)? {
        guard let device = defaultInput, !isDisabled(.input) else {
            Log.info("shortcut", "按下「\(action.logName)」，但\(lockedDevices[.input] != nil ? "麥克風已鎖定" : "沒有可用的麥克風")")
            return nil
        }
        let muted = level(of: device, .input).muted
        let wanted = switch action {
        case .toggleMicrophone: !muted
        case .muteMicrophone: true
        case .unmuteMicrophone: false
        }
        if wanted != muted {
            setMuted(wanted, device, .input, "快捷鍵「\(action.logName)」")
        } else {
            Log.info("shortcut", "按下「\(action.logName)」，\(device.name) 已經\(muted ? "靜音" : "開啟")")
        }
        return (device, level(of: device, .input).muted)
    }

    /// Only for what the user does; `reason` says what, for the log.
    private func setMuted(_ muted: Bool, _ device: AudioDevice, _ direction: DeviceDirection, _ reason: String) {
        switching.mutedBefore[levelKey(device, direction)] = nil
        if direction == .input {
            setMicrophoneMuted(muted, device, reason)
        } else if device.canMute {
            writeMuted(muted, device, direction, reason)
        } else if usesSoftwareLevel(device, direction) {
            // No volume or mute control (e.g. HDMI): FreeAudio silences what it renders there.
            Log.info("level", "\(describe(device, direction)) \(muted ? "靜音" : "解除靜音")（由 FreeAudio 處理）：\(reason)")
            updateDeviceSettings(for: device) { $0.muted = muted }
        } else if muted {
            // Devices without a mute control are muted by parking the volume at zero.
            writes.parked[device.uid] = AudioDevices.volume(device, direction) ?? 1
            writeVolume(0, device, direction, "\(reason)，沒有靜音控制，以 0% 代替")
        } else if let volume = writes.parked.removeValue(forKey: device.uid) {
            writeVolume(volume, device, direction, "\(reason)，還原靜音前的音量")
        }
        refreshVolumes()
    }

    /// Every mute FreeAudio sets on a device goes through here: the log says why (nothing when `reason` is `nil`), and
    /// the change it causes isn't taken for someone else's.
    func writeMuted(_ muted: Bool, _ device: AudioDevice, _ direction: DeviceDirection, _ reason: String?, level: Log.Level = .info) {
        writes.own[levelKey(device, direction)] = Date()
        AudioDevices.setMuted(muted, device, direction)
        if let reason { Log.write(level, "level", "\(describe(device, direction)) \(muted ? "靜音" : "解除靜音")：\(reason)") }
    }

    /// Like `writeMuted`, for a volume; the panel's slider passes no reason, and logs a drag once itself.
    func writeVolume(_ volume: Double, _ device: AudioDevice, _ direction: DeviceDirection, _ reason: String?) {
        writes.own[levelKey(device, direction)] = Date()
        AudioDevices.setVolume(volume, device, direction)
        if let reason { Log.info("level", "\(describe(device, direction)) 音量設為 \(percent(volume))：\(reason)") }
    }

    // MARK: - Following

    /// The devices whose level the panel shows: the default input and output, the extra outputs, and the outputs
    /// apps are sent to.
    private var watchedDevices: [(device: AudioDevice, direction: DeviceDirection)] {
        let outputs = [defaultOutput].compactMap(\.self) + extraOutputs + appOutputs.map(\.device)
        return [defaultInput].compactMap(\.self).map { ($0, .input) } + outputs.map { ($0, .output) }
    }

    /// Reads the shown levels, and puts back what the lock and the switch-backs keep silent.
    func refreshVolumes() {
        if engineEnabled, state.locksDevices {
            for direction in DeviceDirection.allCases {
                // Whatever macOS picked in place of a missing device, or a locked one, stays silent.
                guard let device = defaultDevice(direction) else { continue }
                let locked = lockedDevices[direction]
                if missingDevices[direction] != nil || locked?.device.uid == device.uid { silence(device, direction, remembered: locked != nil) }
            }
        }
        let now = Date()
        var next: [String: DeviceLevelState] = [:]
        for (device, direction) in watchedDevices {
            let key = levelKey(device, direction)
            let software = usesSoftwareLevel(device, direction)
            let volume = software ? deviceSettings(for: device.uid).volume : AudioDevices.volume(device, direction) ?? 1
            var muted = muteState(device, direction)
            if engineEnabled {
                logOutsideChange(device, direction, volume: volume, muted: muted, now: now)
                muted = muteAgainAfterSwitchBack(device, direction, muted: muted, now: now)
                writes.lastSeenMuted[key] = muted
            }
            // A stand-in's silence is FreeAudio's doing, not a level to remember.
            if state.silencedLevels[key] == nil, device.hasVolume || device.canMute {
                rememberLevel(device, direction, volume: volume, muted: muted)
            }
            var level = DeviceLevelState(volume: volume, muted: muted, adjustable: device.hasVolume || software)
            // Ignore read-backs while the user is dragging, so the slider doesn't jitter.
            if now.timeIntervalSince(writes.bySlider[key] ?? .distantPast) < 0.4, let shown = levels[key] { level.volume = shown.volume }
            next[key] = level
        }
        if next != levels { levels = next }
    }

    /// A level change on a shown device that neither FreeAudio nor its panel made: the keyboard, Control Center,
    /// another app, or macOS.
    private func logOutsideChange(_ device: AudioDevice, _ direction: DeviceDirection, volume: Double, muted: Bool, now: Date) {
        let key = levelKey(device, direction)
        guard let shown = levels[key],
              now.timeIntervalSince(writes.own[key] ?? .distantPast) > 1,
              now.timeIntervalSince(writes.bySlider[key] ?? .distantPast) > 1 else { return }
        if shown.muted != muted {
            Log.info("level", "\(describe(device, direction)) 被系統或其他 App \(muted ? "靜音" : "解除靜音")")
        } else if abs(shown.volume - volume) >= 0.01 {
            Log.info("level", "\(describe(device, direction)) 的音量被系統或其他 App 從 \(percent(shown.volume)) 調成 \(percent(volume))")
        }
    }

    private func muteState(_ device: AudioDevice, _ direction: DeviceDirection) -> Bool {
        if direction == .input {
            if AudioDevices.isMuted(device, .input) { return true }
            // Held at zero volume: it has no mute control, or something kept unmuting it.
            return isHeld(device) && state.parkedMicrophones[device.uid] != nil && (AudioDevices.volume(device, .input) ?? 1) == 0
        }
        if device.canMute { return AudioDevices.isMuted(device, direction) }
        if usesSoftwareLevel(device, direction) { return deviceSettings(for: device.uid).muted }
        guard writes.parked[device.uid] != nil else { return false }
        // Turned up elsewhere: it isn't muted any more.
        if (AudioDevices.volume(device, direction) ?? 0) > 0 { writes.parked[device.uid] = nil }
        return writes.parked[device.uid] != nil
    }

    func installVolumeListeners() {
        let watched = watchedDevices
        let keys = watched.map { "\(levelKey($0.device, $0.direction))#\($0.device.id)" }
        guard keys != writes.observed else { return }
        writes.observed = keys
        writes.listeners = watched.flatMap { device, direction in
            AudioDevices.observedAddresses(direction).compactMap {
                PropertyListener(device.id, $0) { [weak self] in
                    // A held microphone is muted again first, so the panel never shows it open.
                    if direction == .input { self?.holdMicrophoneMutes() }
                    self?.scheduleVolumeRefresh()
                }
            }
        }
    }

    /// One volume change notifies several properties at once (the virtual main volume and each channel's); they're
    /// read back once.
    private func scheduleVolumeRefresh() {
        guard !writes.refreshScheduled else { return }
        writes.refreshScheduled = true
        Task { [weak self] in
            self?.writes.refreshScheduled = false
            self?.refreshVolumes()
        }
    }
}
