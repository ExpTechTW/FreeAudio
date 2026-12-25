import CoreAudio
import Foundation

/// Remembering devices, volumes and mutes across restarts.
extension AudioController {
    struct Restoring {
        let launch = Date()
        /// What's still to be put back after launch; cleared once applied or after `window`.
        var defaults: [DeviceDirection: String] = [:]
        var levels: Set<String> = []
        /// Bluetooth devices can take a while to connect after login.
        static let window: TimeInterval = 120
    }

    /// At launch: what the saved settings say to put back.
    func planRestore() {
        if state.locksDevices, !state.lockSeeded {
            // Start the lock from the devices in use now; `chooseIfUnset` records them on the first refresh.
            state.preferredDevices.removeAll()
            state.lockSeeded = true
        } else if state.locksDevices {
            switching.restoreOnLaunch = [.output, .input]
        } else if state.remembersSound {
            for direction in DeviceDirection.allCases { restoring.defaults[direction] = state.preferredDevices[direction.key] }
        }
        if state.remembersSound { restoring.levels = Set(state.deviceLevels.keys) }
    }

    func setRemembersSound(_ on: Bool) {
        state.remembersSound = on
        restoring.defaults.removeAll()
        restoring.levels.removeAll()
        if on {
            DeviceDirection.allCases.forEach(chooseIfUnset)
            refreshVolumes()
        } else {
            // The device lock still needs to know the chosen devices.
            if !state.locksDevices { state.preferredDevices.removeAll() }
            state.deviceLevels.removeAll()
        }
        scheduleSave()
    }

    /// After a restart, puts back the devices, volumes and mutes FreeAudio saw last.
    func restoreRememberedSound() {
        guard !restoring.defaults.isEmpty || !restoring.levels.isEmpty else { return }
        guard Date().timeIntervalSince(restoring.launch) < Restoring.window else {
            restoring.defaults.removeAll()
            restoring.levels.removeAll()
            return
        }
        for direction in DeviceDirection.allCases {
            if let uid = restoring.defaults[direction], let device = devices(direction).first(where: { $0.uid == uid }) {
                restoring.defaults[direction] = nil
                setDefault(device.id, direction)
            }
            for device in devices(direction) {
                let key = levelKey(device, direction)
                guard restoring.levels.remove(key) != nil, let level = state.deviceLevels[key] else { continue }
                // Microphone mutes are held rather than restored: FreeAudio never unmutes one by itself.
                let parked = direction == .input && state.parkedMicrophones[device.uid] != nil
                if device.hasVolume, !parked { writeVolume(level.volume, device, direction, "重新啟動後還原記住的音量") }
                if direction == .output, device.canMute { writeMuted(level.muted, device, direction, "重新啟動後還原記住的靜音狀態") }
            }
        }
    }

    /// Records the user's device choice. A switch forced by the previous device going away isn't a choice.
    func rememberDefault(_ direction: DeviceDirection, previous: AudioDeviceID) {
        guard state.remembersSound, devices(direction).contains(where: { $0.id == previous }), let device = defaultDevice(direction) else { return }
        // Choosing a device yourself during the restore window beats restoring the old one.
        restoring.defaults[direction] = nil
        guard state.preferredDevices[direction.key] != device.uid else { return }
        state.preferredDevices[direction.key] = device.uid
        scheduleSave()
    }

    /// Remembers a shown device's volume and mute, once anything saved for it has been put back.
    func rememberLevel(_ device: AudioDevice, _ direction: DeviceDirection, volume: Double, muted: Bool) {
        let key = levelKey(device, direction)
        guard state.remembersSound, !restoring.levels.contains(key) else { return }
        // A microphone is muted when FreeAudio holds it; what macOS briefly does to it isn't a setting.
        let level = direction == .input
            ? DeviceLevel(volume: state.parkedMicrophones[device.uid] ?? volume, muted: isHeld(device))
            : DeviceLevel(volume: volume, muted: muted)
        guard state.deviceLevels[key] != level else { return }
        state.deviceLevels[key] = level
        scheduleSave()
    }
}
