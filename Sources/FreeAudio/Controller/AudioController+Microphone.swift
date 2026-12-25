import CoreAudio
import Foundation

/// Keeping microphones muted in FreeAudio muted; see `MicrophoneHold`.
extension AudioController {
    struct HoldState {
        /// Listeners on every held microphone.
        var guards: [AudioDeviceID: [PropertyListener]] = [:]
        /// When FreeAudio last muted each one again, by UID.
        var reMutes: [String: [Date]] = [:]
        var retry: Task<Void, Never>?
    }

    func isHeld(_ device: AudioDevice) -> Bool { state.mutedMicrophones?.contains(device.uid) == true }

    /// The first time this version runs, the microphones muted now, or saved as muted, count as muted in FreeAudio.
    func takeOverMicrophoneMutes(_ inputs: [AudioDevice]) {
        guard state.mutedMicrophones == nil else { return }
        let prefix = DeviceDirection.input.key + ":"
        let saved = state.deviceLevels.filter { $0.value.muted && $0.key.hasPrefix(prefix) }.map { String($0.key.dropFirst(prefix.count)) }
        let mutedNow = inputs.filter { AudioDevices.isMuted($0, .input) }.map(\.uid)
        state.mutedMicrophones = Set(saved + mutedNow).sorted()
        scheduleSave()
    }

    /// Unmuting here is the only way a microphone muted in FreeAudio opens again.
    func setMicrophoneMuted(_ muted: Bool, _ device: AudioDevice, _ reason: String) {
        var microphones = Set(state.mutedMicrophones ?? [])
        if muted {
            guard device.canMute || device.hasVolume else { return }
            microphones.insert(device.uid)
            if device.canMute { writeMuted(true, device, .input, reason) } else { park(device, "\(reason)，沒有靜音控制，以 0% 代替") }
        } else {
            microphones.remove(device.uid)
            hold.reMutes[device.uid] = nil
            if device.canMute { writeMuted(false, device, .input, reason) }
            if let volume = state.parkedMicrophones.removeValue(forKey: device.uid) {
                writeVolume(volume, device, .input, "\(reason)，還原靜音前的音量")
            }
        }
        state.mutedMicrophones = microphones.sorted()
        scheduleSave()
        installMuteGuards()
    }

    /// Holds a microphone's volume at zero, keeping the level to give back: when it's unmuted in FreeAudio, or for one
    /// that can mute, once it has stayed muted for `MicrophoneHold.window`.
    private func park(_ device: AudioDevice, _ reason: String) {
        let volume = AudioDevices.volume(device, .input)
        if state.parkedMicrophones[device.uid] == nil {
            state.parkedMicrophones[device.uid] = volume ?? 1
            scheduleSave()
        }
        if let volume, volume > 0 { writeVolume(0, device, .input, reason) }
    }

    /// Watches every held microphone, not only the default one: an app can record from any of them.
    func installMuteGuards() {
        guard engineEnabled else { return }
        let ids = Set(inputDevices.filter(isHeld).map(\.id))
        guard ids != Set(hold.guards.keys) else { return }
        hold.guards = hold.guards.filter { ids.contains($0.key) }
        for id in ids where hold.guards[id] == nil {
            hold.guards[id] = AudioDevices.observedAddresses(.input).compactMap {
                PropertyListener(id, $0) { [weak self] in self?.holdMicrophoneMutes() }
            }
        }
    }

    /// Mutes again every held microphone something else unmuted; see `MicrophoneHold`.
    func holdMicrophoneMutes() {
        guard engineEnabled, state.mutedMicrophones?.isEmpty == false else { return }
        let now = Date()
        for device in inputDevices where isHeld(device) {
            let recent = hold.reMutes[device.uid] ?? []
            let muted = AudioDevices.isMuted(device, .input)
            if let volume = state.parkedMicrophones[device.uid] {
                if muted {
                    // Held at zero while something kept unmuting it; the volume comes back once that stops.
                    let wait = MicrophoneHold.waitBeforeGivingBack(lastMute: recent.last, now: now)
                    if wait > 0 { retryHold(after: wait) } else { giveBackVolume(volume, device) }
                } else {
                    park(device, device.canMute ? "持續被解除靜音，暫時把音量設為 0%" : "麥克風沒有靜音控制，保持 0%")
                }
            }
            guard device.canMute else { continue }
            let step = MicrophoneHold.step(muted: muted, recentMutes: recent, now: now)
            switch step {
            case .keep:
                continue
            case .retry(let delay):
                retryHold(after: delay)
            case .mute, .muteAndPark:
                // While its volume is held at zero, each fight isn't worth a line.
                let parked = state.parkedMicrophones[device.uid] != nil
                writeMuted(true, device, .input, parked ? nil : "在 FreeAudio 靜音，卻被系統或其他 App 解除靜音，再次靜音", level: .warn)
                hold.reMutes[device.uid] = MicrophoneHold.recording(now, after: recent)
                if step == .muteAndPark, device.hasVolume {
                    park(device, "3 秒內被解除靜音 \(MicrophoneHold.persistentCount) 次，暫時把音量設為 0%，停下來後還原")
                    retryHold(after: MicrophoneHold.window)
                }
            }
        }
    }

    /// A microphone held at zero only because something kept unmuting it gets its volume back; it stays muted.
    private func giveBackVolume(_ volume: Double, _ device: AudioDevice) {
        state.parkedMicrophones[device.uid] = nil
        scheduleSave()
        writeVolume(volume, device, .input, "已保持靜音 \(Int(MicrophoneHold.window)) 秒，還原音量（仍然靜音）")
    }

    private func retryHold(after delay: TimeInterval) {
        guard hold.retry == nil else { return }
        hold.retry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            self?.hold.retry = nil
            self?.holdMicrophoneMutes()
        }
    }
}
