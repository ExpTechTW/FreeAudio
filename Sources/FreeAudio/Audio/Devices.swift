import AudioToolbox
import CoreAudio
import Foundation
import IOKit.ps

enum DeviceDirection: CaseIterable, Sendable {
    case output, input

    var scope: AudioObjectPropertyScope {
        self == .input ? kAudioObjectPropertyScopeInput : kAudioObjectPropertyScopeOutput
    }

    /// Stable name for saved settings.
    var key: String { self == .input ? "input" : "output" }

    /// For the log, which is in Chinese.
    var logName: String { self == .input ? "輸入" : "輸出" }
}

struct AudioDevice: Identifiable, Hashable, Sendable {
    /// What plays the sound, for estimating how loud it is at the ear.
    enum Kind: Sendable { case headphones, builtInSpeakers, speakers }

    let id: AudioDeviceID
    let uid: String
    let name: String
    let symbol: String
    var kind = Kind.speakers
    /// Its controls in the direction it was listed for, read once: they don't change while it's connected.
    var hasVolume = false
    var muteElements: [AudioObjectPropertyElement] = []

    var canMute: Bool { !muteElements.isEmpty }
}

/// A device's volume and mute, as the panel shows them.
struct DeviceLevelState: Equatable, Sendable {
    var volume: Double
    var muted: Bool
    /// Whether the slider can change it: the device has a volume control, or FreeAudio sets the level itself.
    var adjustable: Bool

    /// Nothing can be heard from it, or through it.
    var isSilent: Bool { muted || volume <= 0.001 }
}

enum AudioDevices {
    static func list(_ direction: DeviceDirection) -> [AudioDevice] {
        CA.array(CA.system, CA.address(kAudioHardwarePropertyDevices), as: AudioDeviceID.self).compactMap { id in
            guard !CA.array(id, CA.address(kAudioDevicePropertyStreams, scope: direction.scope), as: AudioStreamID.self).isEmpty,
                  CA.value(id, CA.address(kAudioDevicePropertyIsHidden), fallback: UInt32(0)) == 0,
                  CA.value(id, CA.address(kAudioDevicePropertyDeviceCanBeDefaultDevice, scope: direction.scope), fallback: UInt32(1)) != 0,
                  let uid = CA.string(id, CA.address(kAudioDevicePropertyDeviceUID)), !uid.hasPrefix("FreeAudio-"),
                  let rawName = CA.string(id, CA.address(kAudioObjectPropertyName)) else { return nil }
            let name = rawName.trimmingCharacters(in: .whitespacesAndNewlines.union(.controlCharacters))
            let transport = CA.value(id, CA.address(kAudioDevicePropertyTransportType), fallback: UInt32(0))
            let symbol = symbol(id: id, uid: uid, transport: transport, name: name, direction: direction)
            let mainMute = CA.address(kAudioDevicePropertyMute, scope: direction.scope)
            // Mute on the main element, or per channel when the device has no main mute.
            let muteElements: [AudioObjectPropertyElement] = CA.isSettable(id, mainMute) ? [kAudioObjectPropertyElementMain]
                : [1, 2].filter { CA.isSettable(id, CA.address(kAudioDevicePropertyMute, scope: direction.scope, element: $0)) }
            return AudioDevice(
                id: id, uid: uid, name: name, symbol: symbol,
                kind: headphoneSymbols.contains(symbol) ? .headphones : transport == kAudioDeviceTransportTypeBuiltIn ? .builtInSpeakers : .speakers,
                hasVolume: CA.isSettable(id, volumeAddress(direction)), muteElements: muteElements
            )
        }
        .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// The microphone of the same physical device as an output (e.g. a headset's), matched exactly.
    static func pairedInput(for output: AudioDevice, among inputs: [AudioDevice]) -> AudioDevice? {
        // One device with both directions, e.g. a USB headset.
        if let same = inputs.first(where: { $0.uid == output.uid }) { return same }
        // Devices macOS reports as one piece of hardware, e.g. the built-in speakers and microphone.
        let related = Set(CA.array(output.id, CA.address(kAudioDevicePropertyRelatedDevices), as: AudioDeviceID.self))
        if let match = inputs.first(where: { related.contains($0.id) && $0.id != output.id }) { return match }
        // Bluetooth headsets list their halves as "<address>:output" and "<address>:input".
        if output.uid.hasSuffix(":output") {
            let input = output.uid.dropLast("output".count) + "input"
            return inputs.first { $0.uid == input }
        }
        return nil
    }

    static func defaultDevice(_ direction: DeviceDirection) -> AudioDeviceID {
        CA.value(CA.system, defaultAddress(direction), fallback: AudioDeviceID(kAudioObjectUnknown))
    }

    static func setDefault(_ id: AudioDeviceID, _ direction: DeviceDirection) {
        let previous = defaultDevice(direction)
        CA.set(CA.system, defaultAddress(direction), value: id)
        // Keep alerts on the same device when they were following the main output, like the Sound menu does.
        let alerts = CA.address(kAudioHardwarePropertyDefaultSystemOutputDevice)
        if direction == .output, CA.value(CA.system, alerts, fallback: AudioDeviceID(kAudioObjectUnknown)) == previous {
            CA.set(CA.system, alerts, value: id)
        }
    }

    // MARK: Volume

    static func volume(_ device: AudioDevice, _ direction: DeviceDirection) -> Double? {
        CA.optionalValue(device.id, volumeAddress(direction), as: Float32.self, zero: 0).map(Double.init)
    }

    static func setVolume(_ volume: Double, _ device: AudioDevice, _ direction: DeviceDirection) {
        CA.set(device.id, volumeAddress(direction), value: Float32(volume.clamped(to: 0...1)))
    }

    /// The output level a volume setting gives, in dB from the device's own scale; `nil` when it has none.
    static func decibels(_ volume: Double, _ device: AudioDevice) -> Double? {
        for element in [kAudioObjectPropertyElementMain, 1] {
            var address = CA.address(kAudioDevicePropertyVolumeScalarToDecibels, scope: kAudioObjectPropertyScopeOutput, element: element)
            var value = Float32(volume)
            var size = UInt32(MemoryLayout<Float32>.size)
            if CA.has(device.id, address), AudioObjectGetPropertyData(device.id, &address, 0, nil, &size, &value) == noErr, value.isFinite {
                return Double(value)
            }
        }
        return nil
    }

    /// How long the device takes from being handed a sound to playing it, in seconds; most over Bluetooth.
    static func outputLatency(_ id: AudioDeviceID) -> Double {
        func frames(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ scope: AudioObjectPropertyScope) -> Double {
            Double(CA.value(object, CA.address(selector, scope: scope), fallback: UInt32(0)))
        }
        let output = kAudioObjectPropertyScopeOutput
        let stream = CA.array(id, CA.address(kAudioDevicePropertyStreams, scope: output), as: AudioStreamID.self).first
        let total = frames(id, kAudioDevicePropertyLatency, output) + frames(id, kAudioDevicePropertySafetyOffset, output)
            + frames(id, kAudioDevicePropertyBufferFrameSize, output) + (stream.map { frames($0, kAudioStreamPropertyLatency, kAudioObjectPropertyScopeGlobal) } ?? 0)
        let rate = CA.value(id, CA.address(kAudioDevicePropertyNominalSampleRate), fallback: 48_000.0)
        return rate > 0 ? min(total / rate, 1) : 0
    }

    // MARK: Mute

    static func isMuted(_ device: AudioDevice, _ direction: DeviceDirection) -> Bool {
        device.canMute && device.muteElements.allSatisfy {
            CA.value(device.id, CA.address(kAudioDevicePropertyMute, scope: direction.scope, element: $0), fallback: UInt32(0)) != 0
        }
    }

    static func setMuted(_ muted: Bool, _ device: AudioDevice, _ direction: DeviceDirection) {
        for element in device.muteElements {
            CA.set(device.id, CA.address(kAudioDevicePropertyMute, scope: direction.scope, element: element), value: UInt32(muted ? 1 : 0))
        }
    }

    /// Properties whose changes mean the volume or mute state should be re-read.
    static func observedAddresses(_ direction: DeviceDirection) -> [AudioObjectPropertyAddress] {
        [volumeAddress(direction)] + [kAudioObjectPropertyElementMain, 1, 2].flatMap { element in
            [kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute].map {
                CA.address($0, scope: direction.scope, element: element)
            }
        }
    }

    private static func defaultAddress(_ direction: DeviceDirection) -> AudioObjectPropertyAddress {
        CA.address(direction == .input ? kAudioHardwarePropertyDefaultInputDevice : kAudioHardwarePropertyDefaultOutputDevice)
    }

    private static func volumeAddress(_ direction: DeviceDirection) -> AudioObjectPropertyAddress {
        CA.address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, scope: direction.scope)
    }

    // MARK: Icons

    private static let headphoneSymbols: Set = ["headphones", "airpods", "airpods.pro", "airpods.max", "beats.headphones"]

    private static func symbol(id: AudioDeviceID, uid: String, transport: UInt32, name: String, direction: DeviceDirection) -> String {
        let lowercased = name.lowercased()
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn:
            if direction == .input { return isLaptop ? "laptopcomputer" : "mic" }
            // The headphone jack: its own device on recent Macs, a data source of the built-in output on older ones.
            let source = CA.value(id, CA.address(kAudioDevicePropertyDataSource, scope: kAudioObjectPropertyScopeOutput), fallback: UInt32(0))
            if uid.localizedCaseInsensitiveContains("headphone") || source == 0x6864_706E /* 'hdpn' */ { return "headphones" }
            return isLaptop ? "laptopcomputer" : "desktopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
            if lowercased.contains("airpods max") { return "airpods.max" }
            if lowercased.contains("airpods pro") { return "airpods.pro" }
            if lowercased.contains("airpods") { return "airpods" }
            if lowercased.contains("beats") { return "beats.headphones" }
            return lowercased.contains("speaker") ? "hifispeaker" : "headphones"
        case kAudioDeviceTransportTypeAirPlay:
            return "airplayaudio"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort, kAudioDeviceTransportTypeThunderbolt:
            return lowercased.contains("tv") ? "tv" : "display"
        case kAudioDeviceTransportTypeContinuityCaptureWired, kAudioDeviceTransportTypeContinuityCaptureWireless:
            return "iphone"
        case kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate:
            return "waveform"
        default:
            if direction == .input { return "mic" }
            return ["headphone", "headset", "耳機", "ヘッドホン", "ヘッドフォン"].contains(where: lowercased.contains) ? "headphones" : "hifispeaker"
        }
    }

    private static let isLaptop: Bool = {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return false }
        return sources.contains { source in
            let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any]
            return description?[kIOPSTypeKey] as? String == kIOPSInternalBatteryType
        }
    }()
}
