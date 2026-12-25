import AppKit
import SwiftUI

enum Metrics {
    static let panelWidth: CGFloat = 360
    /// From the panel's edge to what's in it.
    static let margin: CGFloat = 14
    static let icon: CGFloat = 26
    /// Between an icon and what's beside it.
    static let gap: CGFloat = 8
}

extension Color {
    /// Fill of a slider whose sound is off (muted or disabled).
    static let soundOff = Color(nsColor: .darkGray)
    /// A stand-in device's icon: plainly filled, unlike a device not in use, but not the accent colour of one the user
    /// chose.
    static let standIn = Color(nsColor: .systemGray)
}

func percent(_ value: Double) -> String { "\(Int((value * 100).rounded()))%" }

// MARK: - Icons

/// Round device icon, filled with the accent colour when selected, as in the system Sound menu. A stand-in, which macOS
/// fell back to while the chosen device is missing, is filled gray instead: it's in use, but not by choice, and silent.
struct DeviceIcon: View {
    enum Use { case none, chosen, standIn }

    let symbol: String
    var use = Use.none

    var body: some View {
        Image(systemName: symbol)
            .font(.callout)
            .foregroundStyle(use == .none ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
            .frame(width: Metrics.icon, height: Metrics.icon)
            .background(fill, in: Circle())
            .accessibilityHidden(true)
    }

    private var fill: AnyShapeStyle {
        switch use {
        case .none: AnyShapeStyle(.fill.tertiary)
        case .chosen: AnyShapeStyle(.tint)
        case .standIn: AnyShapeStyle(Color.standIn)
        }
    }
}

struct AppIcon: View {
    let icon: NSImage
    var size = Metrics.icon

    var body: some View {
        Image(nsImage: icon)
            .resizable()
            .interpolation(.high)
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

/// The menu bar icon: the microphone in the menu bar's color, or a red slashed microphone
/// while the chosen one is muted or there's none to use.
struct MenuBarIcon: View {
    let state: AudioController.MicrophoneState

    var body: some View {
        Image(nsImage: Self.image(state))
            .accessibilityLabel("FreeAudio")
            .accessibilityValue(L(state == .unavailable ? "mic.unavailable" : state == .muted ? "mic.muted" : "mic.on"))
    }

    static func image(_ state: AudioController.MicrophoneState) -> NSImage {
        if let image = images[state] { return image }
        let image = draw(state)
        images[state] = image
        return image
    }

    private static var images: [AudioController.MicrophoneState: NSImage] = [:]

    private static func draw(_ state: AudioController.MicrophoneState) -> NSImage {
        var configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .regular)
        if state != .on { configuration = configuration.applying(.init(paletteColors: [.systemRed])) }
        guard let glyph = NSImage(systemSymbolName: state == .on ? "mic.fill" : "mic.slash.fill", accessibilityDescription: "FreeAudio")?
            .withSymbolConfiguration(configuration) else { return NSImage() }
        // Drawn again onto an image of its own size. A symbol's image marks only its middle, about a capital letter's
        // height, as what to align, and the menu bar can lay it out by that alone, cutting off the top of the
        // microphone. A drawn image is aligned as a whole; both states are the same size, so nothing shifts.
        let image = NSImage(size: glyph.size, flipped: false) { rect in
            glyph.draw(in: rect)
            return true
        }
        // Template images follow the menu bar: black on a light bar, white on a dark one.
        image.isTemplate = state == .on
        image.accessibilityDescription = "FreeAudio"
        return image
    }
}

/// Speaker glyph that follows the level.
func speakerSymbol(volume: Double, muted: Bool) -> String {
    if muted || volume <= 0.001 { return "speaker.slash.fill" }
    return volume < 0.34 ? "speaker.wave.1.fill" : volume < 0.67 ? "speaker.wave.2.fill" : "speaker.wave.3.fill"
}

// MARK: - Buttons and rows

/// Small borderless icon button with a tooltip.
struct IconButton: View {
    let symbol: String
    let help: String
    /// Spoken label; names the target when several rows have the same button.
    var label: String?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .frame(width: Metrics.icon, height: 22)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        // A slashed speaker or microphone is red, like the menu bar icon.
        .foregroundStyle(symbol.contains(".slash") ? AnyShapeStyle(.red) : AnyShapeStyle(.secondary))
        .help(help)
        .accessibilityLabel(label ?? help)
    }
}

/// Highlights a row under the pointer, a little wider than what's in it, like items in system menus.
private struct RowHighlight: ViewModifier {
    @State private var hovering = false

    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 6)
            .background(hovering ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .onHover { hovering = $0 }
            // The panel hides without an exit event; don't come back highlighted.
            .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in hovering = false }
            .padding(.horizontal, -6)
    }
}

extension View {
    func rowHighlight() -> some View { modifier(RowHighlight()) }
}

/// A full-width menu-style row, clickable across the whole highlighted area rather than only on its text.
struct MenuRow<Label: View>: View {
    var shortcut: KeyboardShortcut?
    let action: () -> Void
    @ViewBuilder let label: Label

    var body: some View {
        Button(action: action) {
            label
                .frame(maxWidth: .infinity, minHeight: 26, alignment: .leading)
                .contentShape(Rectangle())
                .rowHighlight()
        }
        .buttonStyle(.plain)
        .keyboardShortcut(shortcut)
    }
}

/// Output device with a checkmark, for choosing extra outputs.
struct DeviceCheckRow: View {
    let device: AudioDevice
    let checked: Bool
    let action: () -> Void

    var body: some View {
        Toggle(isOn: Binding(get: { checked }, set: { _ in action() })) {
            HStack(spacing: Metrics.gap) {
                // Symbols differ in width; the names line up.
                Image(systemName: device.symbol).frame(width: 20).accessibilityHidden(true)
                Text(device.name).lineLimit(1).truncationMode(.middle)
            }
        }
    }
}

/// A row's name, with a line of small print under it.
struct RowLabel: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
            Text(detail).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Something that needs attention, and what can be done about it.
struct Notice<Actions: View>: View {
    let symbol: String
    let tint: Color
    var title: String?
    let text: String
    @ViewBuilder let actions: Actions

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) {
            Image(systemName: symbol)
                .foregroundStyle(tint)
                .frame(width: 18)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 6) {
                if let title { Text(title).fontWeight(.semibold) }
                Text(text).font(.callout).foregroundStyle(title == nil ? .primary : .secondary)
                actions.controlSize(.small)
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.fill.quaternary, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Levels

extension Text {
    /// Digits as wide as each other, in a column of their own.
    func percentStyle() -> some View {
        font(.callout.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1).frame(width: 38, alignment: .trailing)
    }
}

/// A device's mute button, volume slider and level.
struct DeviceLevelControl: View {
    @Environment(AudioController.self) private var audio
    let device: AudioDevice
    let direction: DeviceDirection
    /// Kept silent by FreeAudio, so there's nothing to set.
    var disabled = false

    var body: some View {
        let level = audio.level(of: device, direction)
        HStack(spacing: Metrics.gap) {
            IconButton(
                symbol: direction == .output ? speakerSymbol(volume: level.volume, muted: level.muted) : level.muted ? "mic.slash.fill" : "mic.fill",
                help: L(level.muted ? "action.unmute" : "action.mute"),
                label: LF(level.muted ? "a11y.unmute" : "a11y.mute", device.name)
            ) { audio.toggleMute(device, direction) }
            Slider(value: Binding(get: { level.volume }, set: { audio.setVolume($0, for: device, direction) }), in: 0...1) {
                Text(LF("a11y.volume", device.name))
            }
            .labelsHidden()
            // Gray while muted; dragging still works and unmutes, like the system controls.
            .tint(level.muted ? Color.soundOff : nil)
            .disabled(!level.adjustable)
            Text(percent(level.volume)).percentStyle()
        }
        .disabled(disabled)
    }
}

/// An app's mute button, volume slider and level.
struct AppLevelControl: View {
    @Environment(AudioController.self) private var audio
    let app: AudioApp

    var body: some View {
        let settings = audio.settings(for: app)
        HStack(spacing: 4) {
            IconButton(
                symbol: settings.isSilenced ? "speaker.slash.fill" : "speaker.wave.2.fill",
                help: L(settings.muted ? "action.unmute" : "action.mute"),
                label: LF(settings.muted ? "a11y.unmute" : "a11y.mute", app.name)
            ) { audio.updateSettings(for: app) { $0.muted.toggle() } }
            // 0–200%; the tick in the middle is the app's own level.
            Slider(value: Binding(get: { settings.volume }, set: { setVolume($0, from: settings.volume) }), in: 0...2) {
                Text(LF("a11y.volume", app.name))
            } ticks: {
                SliderTick(1)
            }
            .labelsHidden()
            .tint(settings.muted || audio.appOutputMissing(app.id) ? Color.soundOff : nil)
            Text(percent(settings.volume)).percentStyle()
        }
    }

    private func setVolume(_ value: Double, from current: Double) {
        let volume = abs(value - 1) < 0.03 ? 1 : (value * 100).rounded() / 100
        guard volume != current else { return }
        // Like the device sliders, moving a muted app's slider unmutes it.
        audio.updateSettings(for: app) { $0.volume = volume; $0.muted = false }
    }
}

// MARK: - Summaries

extension DeviceAudioSettings {
    /// What FreeAudio does to the device's sound, in a few words; `nil` when nothing.
    var summary: String? { processing.isEmpty ? nil : processing.joined(separator: " · ") }

    var processing: [String] {
        var parts: [String] = []
        if eq.isActive { parts.append(LF("summary.eq", eq.preset.title)) }
        if let correction, correction.isActive { parts.append(correction.name) }
        if crossfeed != .off { parts.append(L("crossfeed.title")) }
        if compensatesLoudness { parts.append(L("loudness.title")) }
        if leveling { parts.append(L("leveling.title")) }
        if channels != .stereo { parts.append(channels.title) }
        if balance != 0 { parts.append(balanceSummary(balance)) }
        if delay > 0 { parts.append(LF("summary.delay", "\(Int((delay * 1_000).rounded())) ms")) }
        return parts
    }
}

extension AppAudioSettings {
    /// What FreeAudio does to the app's sound besides its volume and mute, in a few words; `nil` when nothing.
    func summary(deviceName: (String) -> String) -> String? {
        var parts: [String] = []
        if let uid = outputUID { parts.append(LF("summary.output", deviceName(uid))) }
        if multiOutput, !extraOutputUIDs.isEmpty { parts.append(L("summary.multi")) }
        if eq.isActive { parts.append(LF("summary.eq", eq.preset.title)) }
        if leveling { parts.append(L("leveling.title")) }
        if channels != .stereo { parts.append(channels.title) }
        if balance != 0 { parts.append(balanceSummary(balance)) }
        if excludeFromGlobal { parts.append(L("summary.excluded")) }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }
}

private func balanceSummary(_ balance: Double) -> String {
    LF("summary.balance", "\(L(balance < 0 ? "balance.left" : "balance.right")) \(percent(abs(balance)))")
}
