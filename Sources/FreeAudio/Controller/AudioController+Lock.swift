import CoreAudio
import Foundation

/// Which device is used: the user's choice, keeping to it, and what stands in for it while it's gone.
extension AudioController {
    /// What following the default devices takes.
    struct Switching {
        struct DefaultChange {
            var at: Date
            var from: AudioDeviceID
            var byFreeAudio: Bool
            /// Already acted on (or seen at launch, which isn't a change to act on).
            var handled: Bool
        }

        /// Default devices FreeAudio itself is switching to; their change notifications aren't someone else's.
        var target: [DeviceDirection: AudioDeviceID] = [:]
        /// The last default-device change per direction, to spot the microphone moving along with the output.
        var lastChange: [DeviceDirection: DefaultChange] = [:]
        /// Directions whose chosen device is put back after launch; that isn't reported as a blocked switch.
        var restoreOnLaunch: Set<DeviceDirection> = []
        var lastSwitchBack: [DeviceDirection: Date] = [:]
        var fights: [DeviceDirection: DeviceLock.Fight] = [:]
        var retry: Task<Void, Never>?
        /// Devices FreeAudio just switched back to that were muted before, and when, keyed like `levels`.
        var mutedBefore: [String: Date] = [:]
        /// When each stand-in was last silenced, keyed like `levels`.
        var lastSilenced: [String: Date] = [:]
        /// Output devices without mute or volume control, silenced with a tap instead; by UID.
        var silencers: [String: AudioRoute] = [:]
        var warningTask: Task<Void, Never>?
        var warning: WarningPanel?
    }

    /// macOS moves the microphone within this long of the output changing.
    private static let sideEffectWindow: TimeInterval = 3

    /// Whether the default device in a direction is one FreeAudio keeps silent: a stand-in for a missing device, or a
    /// locked one.
    func isDisabled(_ direction: DeviceDirection) -> Bool { missingDevices[direction] != nil || lockedDevices[direction] != nil }

    // MARK: - Choosing

    /// Picking a device in FreeAudio makes it the chosen one.
    func select(_ device: AudioDevice, _ direction: DeviceDirection) {
        Log.info("device", "使用者選擇 \(describe(device, direction))")
        switching.fights[direction] = nil
        choose(device, direction)
        setDefault(device.id, direction)
        refreshDevices()
    }

    /// Stops waiting for a missing device, or unlocks a locked one, and uses the one macOS picked: it's the chosen one
    /// from now on, back at its remembered level.
    func useCurrentDevice(_ direction: DeviceDirection) {
        let current = AudioDevices.defaultDevice(direction)
        if let device = devices(direction).first(where: { $0.id == current }) { select(device, direction) }
    }

    func setDefault(_ id: AudioDeviceID, _ direction: DeviceDirection) {
        guard AudioDevices.defaultDevice(direction) != id else { return }
        switching.target[direction] = id
        AudioDevices.setDefault(id, direction)
    }

    private func choose(_ device: AudioDevice, _ direction: DeviceDirection) {
        switching.restoreOnLaunch.remove(direction)
        restoring.defaults[direction] = nil
        state.deviceNames[device.uid] = device.name
        if state.remembersSound || state.locksDevices { state.preferredDevices[direction.key] = device.uid }
        if isDisabled(direction) {
            missingDevices[direction] = nil
            lockedDevices[direction] = nil
            releaseSilenced(direction)
            dismissWarning()
        }
        scheduleSave()
    }

    /// Takes the device in use for the chosen one when none was ever chosen.
    func chooseIfUnset(_ direction: DeviceDirection) {
        if state.preferredDevices[direction.key] == nil, let device = defaultDevice(direction) { choose(device, direction) }
    }

    func setLocksDevices(_ on: Bool) {
        state.locksDevices = on
        switching.restoreOnLaunch.removeAll()
        if on {
            DeviceDirection.allCases.forEach(chooseIfUnset)
        } else {
            for direction in DeviceDirection.allCases {
                missingDevices[direction] = nil
                lockedDevices[direction] = nil
                switching.fights[direction] = nil
                releaseSilenced(direction)
            }
            dismissWarning()
            if !state.remembersSound { state.preferredDevices.removeAll() }
        }
        scheduleSave()
        refreshDevices()
    }

    func setInputFollowsOutput(_ on: Bool) {
        state.inputFollowsOutput = on
        scheduleSave()
    }

    func setNewDevicesSilent(_ on: Bool) {
        state.newDevicesSilent = on
        scheduleSave()
    }

    // MARK: - Keeping to it

    /// Keeps the default device on the chosen one; never replaces a missing one.
    func enforceDeviceLock(_ direction: DeviceDirection) {
        guard let chosenUID = state.preferredDevices[direction.key] else { return }
        let current = defaultDevice(direction)
        let decision = DeviceLock.decide(
            chosenUID: chosenUID, devices: devices(direction), currentID: direction == .output ? outputDeviceID : inputDeviceID
        )
        let wasMissing = missingDevices[direction] != nil
        if decision != .missing, wasMissing {
            Log.info("lock", "鎖定的\(direction.logName) \(state.deviceNames[chosenUID] ?? chosenUID) 回來了")
            missingDevices[direction] = nil
            dismissWarning()
        }
        switch decision {
        case .keep:
            switching.restoreOnLaunch.remove(direction)
            // Back on the chosen device (macOS switched back, or the locked device went away): the lock is over, and
            // the locked device gets its level back (`releaseSilenced`).
            if let locked = lockedDevices.removeValue(forKey: direction) {
                Log.info("lock", "已回到 \(locked.chosen.name)，解除 \(locked.device.name) 的鎖定")
            }
        case .switchBack(let id):
            let restoring = switching.restoreOnLaunch.contains(direction) || wasMissing
            switch DeviceLock.respond(to: current?.uid, locked: lockedDevices[direction]?.device.uid, restoring: restoring) {
            case .switchBack:
                switching.restoreOnLaunch.remove(direction)
                switchBack(direction, to: id)
            case .keepLocked:
                if let current { silence(current, direction, remembered: true) }
            case .lock:
                guard let current, let chosen = devices(direction).first(where: { $0.id == id }) else { return }
                Log.warn("lock", "預設\(direction.logName)被系統或其他 App 換成 \(current.name)，跟著切換但鎖定並靜音；"
                    + "選擇的是 \(chosen.name)，等使用者解鎖或改回")
                lock(current, direction, instead: chosen)
            }
        case .missing:
            if lockedDevices[direction] != nil { lockedDevices[direction] = nil }
            if !wasMissing {
                Log.warn("lock", "找不到鎖定的\(direction.logName) \(state.deviceNames[chosenUID] ?? chosenUID)，"
                    + "\(current.map { "\($0.name) 暫代並保持靜音" } ?? "沒有暫代的裝置")")
                missingDevices[direction] = MissingDevice(uid: chosenUID, name: state.deviceNames[chosenUID] ?? L("guard.unknown_device"))
                scheduleWarning()
            }
            // Whatever macOS switched to in its place stays silent.
            if let current { silence(current, direction) }
        }
    }

    private func switchBack(_ direction: DeviceDirection, to id: AudioDeviceID) {
        let now = Date()
        let wait = DeviceLock.minimumSwitchInterval - now.timeIntervalSince(switching.lastSwitchBack[direction] ?? .distantPast)
        guard wait <= 0 else {
            // Something keeps switching away: try again shortly instead of spinning.
            switching.retry?.cancel()
            switching.retry = Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                guard !Task.isCancelled else { return }
                self?.refreshDevices()
            }
            return
        }
        guard let device = devices(direction).first(where: { $0.id == id }) else { return }
        let current = defaultDevice(direction)
        if let current {
            let fight = DeviceLock.fight(after: switching.fights[direction], awayUID: current.uid, now: now)
            switching.fights[direction] = fight
            if DeviceLock.givesUp(fight) {
                Log.warn("lock", "換回 \(device.name) 後又被切到 \(current.name)，已連續 \(fight.switchBacks - 1) 次；停止換回，改為鎖定並靜音")
                lock(current, direction, instead: device)
                return
            }
        }
        switching.lastSwitchBack[direction] = now
        Log.info("lock", "預設\(direction.logName)被換成 \(current?.name ?? "無")，換回鎖定的 \(device.name)")
        setDefault(id, direction)
        keepMutedAfterSwitchBack(device, direction)
    }

    /// Keeps a device something else switched to silent, at the level remembered for it, until it's unlocked
    /// (`useCurrentDevice`) or the chosen device is back.
    private func lock(_ device: AudioDevice, _ direction: DeviceDirection, instead chosen: AudioDevice) {
        switching.retry?.cancel()
        lockedDevices[direction] = LockedDevice(device: device, chosen: chosen)
        silence(device, direction, remembered: true)
    }

    /// macOS moves the microphone to a headset when the headset becomes the output. By default the microphone
    /// stays where it was; with "switch microphone with output" on, the output's own microphone is chosen.
    /// Returns whether the microphone was just put back.
    func followOrKeepMicrophone() -> Bool {
        guard let output = switching.lastChange[.output], Date().timeIntervalSince(output.at) < Self.sideEffectWindow else { return false }
        if state.inputFollowsOutput {
            // Once per output change, whoever made it; one macOS made while devices are kept isn't followed, it's locked.
            guard !output.handled, output.byFreeAudio || !state.locksDevices else { return false }
            switching.lastChange[.output]?.handled = true
            if let device = defaultOutput, let paired = AudioDevices.pairedInput(for: device, among: inputDevices) {
                Log.info("device", "麥克風跟著輸出換成 \(paired.name)")
                choose(paired, .input)
                setDefault(paired.id, .input)
            }
            return false
        }
        // While devices are kept, a microphone macOS moved is locked like any other switch (`enforceDeviceLock`).
        guard !state.locksDevices,
              let input = switching.lastChange[.input], !input.handled, !input.byFreeAudio,
              abs(input.at.timeIntervalSince(output.at)) < Self.sideEffectWindow,
              let previous = inputDevices.first(where: { $0.id == input.from }) else { return false }
        switching.lastChange[.input]?.handled = true
        Log.info("device", "輸出改變時 macOS 換了麥克風，換回 \(previous.name)")
        if state.remembersSound { choose(previous, .input) }
        setDefault(previous.id, .input)
        keepMutedAfterSwitchBack(previous, .input)
        return true
    }

    /// Switching a device back can unmute it: a call's voice processing moving onto a microphone does. A device that
    /// was muted before it was switched away is muted again if that happens within `sideEffectWindow`
    /// (`muteAgainAfterSwitchBack`); unmuting it yourself in that time stands.
    private func keepMutedAfterSwitchBack(_ device: AudioDevice, _ direction: DeviceDirection) {
        let key = levelKey(device, direction)
        if device.canMute, writes.lastSeenMuted[key] == true { switching.mutedBefore[key] = Date() }
    }

    /// Whether the device is muted, once `keepMutedAfterSwitchBack` had its say.
    func muteAgainAfterSwitchBack(_ device: AudioDevice, _ direction: DeviceDirection, muted: Bool, now: Date) -> Bool {
        let key = levelKey(device, direction)
        guard let since = switching.mutedBefore[key] else { return muted }
        if now.timeIntervalSince(since) > Self.sideEffectWindow {
            switching.mutedBefore[key] = nil
            return muted
        }
        if !muted { writeMuted(true, device, direction, "換回後被系統或其他 App 解除靜音，恢復換走前的靜音", level: .warn) }
        return true
    }

    // MARK: - Silence

    /// Mutes a stand-in or locked device, remembering how it was to put it back; `remembered` puts it back at the level
    /// FreeAudio remembers for it, when there's one. Also re-mutes it when something else turns it back on.
    func silence(_ device: AudioDevice, _ direction: DeviceDirection, remembered: Bool = false) {
        let key = levelKey(device, direction)
        if state.silencedLevels[key] == nil {
            state.silencedLevels[key] = (remembered ? state.deviceLevels[key] : nil) ?? DeviceLevel(
                volume: AudioDevices.volume(device, direction) ?? 1,
                muted: AudioDevices.isMuted(device, direction)
            )
            scheduleSave()
        }
        // Don't get into a tug of war with whatever keeps unmuting it.
        guard Date().timeIntervalSince(switching.lastSilenced[key] ?? .distantPast) > 0.25 else { return }
        if device.canMute {
            guard !AudioDevices.isMuted(device, direction) else { return }
            writeMuted(true, device, direction, "鎖定的裝置不在，暫代的裝置保持靜音")
        } else if device.hasVolume {
            guard (AudioDevices.volume(device, direction) ?? 0) > 0 else { return }
            writeVolume(0, device, direction, "鎖定的裝置不在，暫代的裝置保持 0%")
        } else if direction == .output, switching.silencers[device.uid] == nil, !activity.ownProcesses.isEmpty {
            Log.info("level", "\(describe(device, direction)) 沒有音量與靜音控制，以 tap 讓它保持無聲")
            // No mute or volume control (e.g. HDMI): mute everything playing to it with a tap.
            let control = StageControl()
            control.update(StageSetup(gainLeft: 0, gainRight: 0))
            let route = RouteKey(source: .system, deviceUID: device.uid, tapDeviceUID: device.uid)
            let spec = RouteSpec(key: route, processes: activity.ownProcesses.sorted(), mute: .muted)
            switching.silencers[device.uid] = try? AudioRoute(spec: spec, appControl: nil, deviceControl: control)
        }
        switching.lastSilenced[key] = Date()
    }

    /// Puts back every device silenced for a direction, once its chosen device is back or replaced by the user.
    func releaseSilenced(_ direction: DeviceDirection) {
        let prefix = direction.key + ":"
        let lockedUID = lockedDevices[direction]?.device.uid
        for (key, original) in state.silencedLevels where key.hasPrefix(prefix) {
            let uid = key.dropFirst(prefix.count)
            // A device that's gone is put back when it returns; a locked one once it's unlocked.
            guard let device = devices(direction).first(where: { $0.uid == uid }), device.uid != lockedUID else { continue }
            // A microphone muted in FreeAudio stays muted.
            let held = direction == .input && isHeld(device)
            let reason = "不再暫代，還原它原本的狀態"
            if device.canMute {
                writeMuted(original.muted || held, device, direction, held ? "\(reason)（在 FreeAudio 靜音的麥克風維持靜音）" : reason)
            } else if device.hasVolume, !held {
                writeVolume(original.volume, device, direction, reason)
            }
            state.silencedLevels[key] = nil
            scheduleSave()
        }
        if direction == .output {
            for (uid, silencer) in switching.silencers where uid != lockedUID {
                silencer.stop()
                switching.silencers[uid] = nil
            }
        }
    }

    /// A speaker or microphone FreeAudio has never seen starts at 0% and muted, so it can't play or listen
    /// by surprise. Everything connected the first time FreeAudio runs is taken as already known.
    func quietNewDevices(outputs: [AudioDevice], inputs: [AudioDevice]) {
        let seeding = state.knownDevices == nil
        var known = Set(state.knownDevices ?? [])
        if seeding {
            // Devices this or an earlier version already dealt with aren't new either.
            known.formUnion(state.deviceLevels.keys)
            known.formUnion(state.silencedLevels.keys)
            known.formUnion(state.preferredDevices.map { "\($0):\($1)" })
        }
        let before = known.count
        for (device, direction) in outputs.map({ ($0, DeviceDirection.output) }) + inputs.map({ ($0, .input) }) {
            guard known.insert(levelKey(device, direction)).inserted, !seeding, state.newDevicesSilent else { continue }
            if device.hasVolume { writeVolume(0, device, direction, "第一次連接的裝置預設 0%") }
            if device.canMute { writeMuted(true, device, direction, "第一次連接的裝置預設靜音") }
            // A new microphone stays muted until it's unmuted in FreeAudio.
            if direction == .input, device.canMute || device.hasVolume {
                state.mutedMicrophones = ((state.mutedMicrophones ?? []) + [device.uid]).sorted()
                if !device.canMute { state.parkedMicrophones[device.uid] = 0 }
            }
        }
        guard seeding || known.count != before else { return }
        state.knownDevices = known.sorted()
        scheduleSave()
    }

    // MARK: - Missing device warning

    func scheduleWarning() {
        guard showsWarnings else { return }
        // Give a device that blinked out (Bluetooth, waking from sleep) a moment, and more right after login.
        let delay: TimeInterval = Date().timeIntervalSince(restoring.launch) < 30 ? 15 : 3
        switching.warningTask?.cancel()
        switching.warningTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.presentWarning()
        }
    }

    private func presentWarning() {
        let pending = missingDevices.filter { !$0.value.warned }
        guard !pending.isEmpty else { return }
        let directions = Array(pending.keys)
        for direction in directions { missingDevices[direction]?.warned = true }
        switching.warning?.close()

        let output = pending[.output], input = pending[.input]
        let title = if let output, let input, output.name != input.name {
            LF("guard.missing_title_two", output.name, input.name)
        } else {
            LF("guard.missing_title", (output ?? input)?.name ?? "")
        }
        let text = L(directions.count == 2 ? "guard.both_disabled" : output != nil ? "guard.output_disabled" : "guard.input_disabled")
        var buttons: [(title: String, action: () -> Void)] = [(L("guard.ok"), {})]
        let standIns = directions.compactMap(defaultDevice)
        if standIns.count == directions.count {
            buttons.append((standIns.count == 1 ? LF("guard.use_current", standIns[0].name) : L("guard.use_current_devices"), { [weak self] in
                for direction in directions where self?.missingDevices[direction] != nil { self?.useCurrentDevice(direction) }
            }))
        }
        let panel = WarningPanel(title: title, text: text, buttons: buttons) { [weak self] in self?.switching.warning = nil }
        switching.warning = panel
        panel.show()
    }

    /// Closes the warning once nothing is missing any more.
    func dismissWarning() {
        guard missingDevices.isEmpty else { return }
        switching.warningTask?.cancel()
        switching.warning?.close()
        switching.warning = nil
    }
}
