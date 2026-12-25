import SwiftUI

/// What the panel shows: the overview, everything about one app or output device, or a device's parametric equalizer.
private enum TrayPage: Hashable {
    case overview
    case app(String)
    case device(String)
    case equalizer(String)
}

struct TrayView: View {
    private static let heightKey = "tray.contentHeight"

    @Environment(LanguageSettings.self) private var language
    @State private var page = TrayPage.overview
    /// Starts at the last overview's height, so the panel opens at the right size.
    @State private var contentHeight = UserDefaults.standard.object(forKey: heightKey) as? Double ?? 420

    var body: some View {
        // Scrolls only when the panel would be taller than the screen.
        ScrollView(.vertical) {
            PageContent(page: $page)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { contentHeight = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: Metrics.panelWidth, height: min(max(contentHeight, 1), maxHeight))
        .environment(\.locale, language.language.locale)
        // Rebuilds every string when the language changes.
        .id(language.language)
        .onDisappear {
            if page == .overview { UserDefaults.standard.set(contentHeight, forKey: Self.heightKey) }
            // The overview again the next time the panel opens.
            page = .overview
        }
    }

    private var maxHeight: CGFloat { (NSScreen.main?.visibleFrame.height ?? 900) - 40 }
}

private struct PageContent: View {
    @Environment(AudioController.self) private var audio
    @Binding var page: TrayPage

    var body: some View {
        // A page whose app quit or whose device went away falls back to the overview.
        Group {
            if case .app(let id) = page, let app = audio.apps.first(where: { $0.id == id }) {
                AppPage(app: app, back: back).transition(.push(from: .trailing))
            } else if case .device(let uid) = page, let device = audio.outputDevices.first(where: { $0.uid == uid }) {
                DevicePage(device: device, openEqualizer: { open(.equalizer(uid)) }, back: back).transition(.push(from: .trailing))
            } else if case .equalizer(let uid) = page, let device = audio.outputDevices.first(where: { $0.uid == uid }) {
                EqualizerPage(device: device) { open(.device(uid)) }.transition(.push(from: .trailing))
            } else {
                Overview(open: open).transition(.push(from: .leading))
            }
        }
    }

    private func open(_ next: TrayPage) { withAnimation(.snappy(duration: 0.22)) { page = next } }
    private func back() { open(.overview) }
}

// MARK: - Overview

private struct Overview: View {
    @Environment(AudioController.self) private var audio
    let open: (TrayPage) -> Void

    var body: some View {
        VStack(spacing: 0) {
            // Without the permission there's nothing to draw; the section below asks for it.
            if audio.state.showsSpectrum, audio.permission == .authorized { LiveStrip(live: audio.live) }
            OutputSection(open: open)
            AppOutputsSection(open: open)
            PanelDivider()
            InputSection()
            PanelDivider()
            AppsSection(open: open)
            PanelDivider()
            Footer()
        }
        .padding(.vertical, 6)
    }
}

private struct PanelDivider: View {
    var body: some View { Divider().padding(.horizontal, Metrics.margin) }
}

private struct PanelSection<Content: View>: View {
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).panelHeader().padding(.bottom, 2)
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Metrics.margin)
        .padding(.vertical, 8)
    }
}

/// The level of the output in use, and every output there is, always in the same place: choosing one only moves the
/// highlight. While several play, each has its own level under its name.
private struct OutputSection: View {
    @Environment(AudioController.self) private var audio
    let open: (TrayPage) -> Void

    var body: some View {
        let main = audio.defaultOutput
        let extras = audio.extraOutputs
        let disabled = audio.isDisabled(.output)
        PanelSection(title: L("section.output")) {
            DeviceNotice(direction: .output)
            if let main {
                if extras.isEmpty { DeviceLevelControl(device: main, direction: .output, disabled: disabled) }
            } else {
                Text(L("device.output_not_found")).foregroundStyle(.secondary)
            }
            ForEach(audio.outputDevices) { device in
                let isMain = device == main
                let playing = isMain || extras.contains(device)
                let page = { open(.device(device.uid)) }
                DeviceRow(
                    device: device, direction: .output, use: !playing ? .none : isMain && disabled ? .standIn : .chosen,
                    caption: audio.deviceSettings(for: device.uid).summary, open: page
                ) {
                    if playing { DetailButton(label: LF("a11y.device_processing", device.name), action: page) }
                    // The last output playing can't be unchecked.
                    if !playing || !extras.isEmpty { ExtraOutputButton(device: device, playing: playing) }
                }
                .contextMenu {
                    if !playing || !extras.isEmpty {
                        Button(LF(playing ? "multi.remove_device" : "multi.add_device", device.name)) { audio.toggleOutput(device) }
                    }
                    Button(LF("a11y.device_processing", device.name), action: page)
                }
                if playing, !extras.isEmpty {
                    DeviceLevelControl(device: device, direction: .output, disabled: isMain && disabled)
                        .padding(.leading, Metrics.icon + Metrics.gap)
                }
            }
        }
    }
}

/// Plays along with the output in use, or stops doing so, like an AirPlay speaker's checkbox.
private struct ExtraOutputButton: View {
    @Environment(AudioController.self) private var audio
    let device: AudioDevice
    let playing: Bool

    var body: some View {
        let label = LF(playing ? "multi.remove_device" : "multi.add_device", device.name)
        Button { audio.toggleOutput(device) } label: {
            Image(systemName: playing ? "checkmark.circle.fill" : "plus.circle")
                .foregroundStyle(playing ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                .frame(width: 22, height: Metrics.icon)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
        .accessibilityAddTraits(playing ? .isSelected : [])
    }
}

/// Devices apps are sent to on their own, apart from the outputs everything plays on: named after the apps, so they
/// aren't taken for multi-output.
private struct AppOutputsSection: View {
    @Environment(AudioController.self) private var audio
    let open: (TrayPage) -> Void

    var body: some View {
        let outputs = audio.appOutputs
        if !outputs.isEmpty {
            PanelDivider()
            PanelSection(title: L("section.app_outputs")) {
                ForEach(outputs, id: \.device) { device, apps in
                    let names = apps.filter { !audio.isHidden($0.id) }.map(\.name).formatted(.list(type: .and))
                    let level = audio.level(of: device, .output)
                    let page = { open(.device(device.uid)) }
                    DeviceRow(
                        device: device, direction: .output, use: .chosen,
                        caption: names.isEmpty ? L("app_outputs.for_apps") : LF("app_outputs.for", names),
                        warning: !level.isSilent ? nil : LF(level.muted ? "app_outputs.muted" : "app_outputs.silent", names.isEmpty ? L("app_outputs.apps") : names),
                        open: page
                    ) {
                        DetailButton(label: LF("a11y.device_processing", device.name), action: page)
                    }
                    DeviceLevelControl(device: device, direction: .output)
                        .padding(.leading, Metrics.icon + Metrics.gap)
                }
            }
        }
    }
}

private struct InputSection: View {
    @Environment(AudioController.self) private var audio

    var body: some View {
        let main = audio.defaultInput
        let disabled = audio.isDisabled(.input)
        PanelSection(title: L("section.input")) {
            DeviceNotice(direction: .input)
            if let main {
                DeviceLevelControl(device: main, direction: .input, disabled: disabled)
            } else {
                Text(L("device.input_not_found")).foregroundStyle(.secondary)
            }
            ForEach(audio.inputDevices) { device in
                DeviceRow(device: device, direction: .input, use: device != main ? .none : disabled ? .standIn : .chosen) { EmptyView() }
            }
        }
    }
}

/// A device in a list. Clicking one that isn't in use chooses it, and one that is opens its page. A stand-in is picked,
/// and a locked device unlocked, by clicking it, like the others.
private struct DeviceRow<Accessory: View>: View {
    @Environment(AudioController.self) private var audio
    let device: AudioDevice
    let direction: DeviceDirection
    let use: DeviceIcon.Use
    var caption: String?
    var warning: String?
    var open: (() -> Void)?
    @ViewBuilder let accessory: Accessory

    var body: some View {
        let locked = audio.lockedDevices[direction] != nil
        HStack(spacing: 0) {
            Button(action: act) {
                HStack(spacing: Metrics.gap) {
                    DeviceIcon(symbol: device.symbol, use: use)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(device.name).lineLimit(1).truncationMode(.middle)
                        // A stand-in says it's kept silent in place of what's applied to it.
                        Caption(text: use == .standIn ? L(locked ? "device.locked" : "device.stand_in") : caption, warning: warning)
                    }
                    Spacer(minLength: 0)
                }
                .frame(minHeight: 34)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(use == .standIn ? LF(locked ? "guard.unlock_use" : "guard.use_current", device.name) : device.name)
            .accessibilityAddTraits(use == .chosen ? .isSelected : [])
            accessory
        }
        .rowHighlight()
    }

    private func act() {
        switch use {
        case .none: audio.select(device, direction)
        case .standIn: audio.useCurrentDevice(direction)
        case .chosen: open?()
        }
    }
}

/// A line of small print, or what's wrong in place of it.
private struct Caption: View {
    let text: String?
    var warning: String?
    var tint = Color.orange

    var body: some View {
        if let line = warning ?? text {
            Text(line)
                .font(.caption)
                .foregroundStyle(warning == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(tint))
                .lineLimit(1)
                .truncationMode(.tail)
                .help(line)
        }
    }
}

/// The › at the end of a row that opens everything about it, as in System Settings.
private struct DetailButton: View {
    let label: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
                .frame(width: 22, height: Metrics.icon)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }
}

/// While the chosen device is missing that direction is off; a device something else switched to is locked.
private struct DeviceNotice: View {
    @Environment(AudioController.self) private var audio
    let direction: DeviceDirection

    var body: some View {
        if let missing = audio.missingDevices[direction] {
            Notice(
                symbol: "exclamationmark.triangle.fill", tint: .red, title: LF("guard.missing_title", missing.name),
                text: L(direction == .output ? "guard.output_disabled" : "guard.input_disabled")
            ) {
                if let current = audio.defaultDevice(direction) {
                    Button(LF("guard.use_current", current.name)) { audio.useCurrentDevice(direction) }
                }
            }
            .padding(.vertical, 4)
        } else if let locked = audio.lockedDevices[direction] {
            Notice(
                symbol: "lock.fill", tint: .orange, title: LF("guard.locked_title", locked.device.name),
                text: LF(direction == .output ? "guard.locked_output" : "guard.locked_input", locked.chosen.name)
            ) {
                // The title names the locked device already.
                let unlock = Button(L("guard.unlock")) { audio.useCurrentDevice(direction) }
                let back = Button(LF("guard.switch_back", locked.chosen.name)) { audio.select(locked.chosen, direction) }
                // Side by side when a device's name leaves room for it.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { back; unlock }
                    VStack(alignment: .leading, spacing: 6) { back; unlock }
                }
            }
            .padding(.vertical, 4)
        }
    }
}

private struct AppsSection: View {
    @Environment(AudioController.self) private var audio
    @Environment(\.locale) private var locale
    let open: (TrayPage) -> Void

    var body: some View {
        PanelSection(title: L("tray.app_volume")) {
            if !audio.state.perAppEnabled {
                HStack {
                    Text(L("tray.per_app_off")).foregroundStyle(.secondary)
                    Spacer()
                    Button(L("action.turn_on")) { audio.setPerAppEnabled(true) }.controlSize(.small)
                }
            } else {
                switch audio.permission {
                case .notDetermined:
                    Notice(symbol: "waveform", tint: .accentColor, text: L("permission.onboarding")) {
                        Button(L("permission.request"), action: audio.requestPermission).buttonStyle(.borderedProminent)
                    }
                case .denied:
                    Notice(symbol: "lock.fill", tint: .orange, text: L("permission.denied")) {
                        Button(L("permission.open_settings"), action: audio.openPrivacySettings)
                    }
                case .authorized, .unknown:
                    EmptyView()
                }
                if !audio.conflictingApps.isEmpty {
                    Notice(
                        symbol: "exclamationmark.triangle.fill", tint: .orange,
                        text: LF("conflict.warning", audio.conflictingApps.formatted(.list(type: .and).locale(locale)))
                    ) { EmptyView() }
                }
                if audio.apps.isEmpty {
                    Text(L("tray.no_playing_apps")).foregroundStyle(.secondary).frame(minHeight: 26)
                }
                ForEach(audio.apps) { app in
                    AppRow(app: app) { open(.app(app.id)) }
                }
                if let error = audio.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// An app on one line, so the sliders line up: its name opens its page. A paused app's name is dimmed.
private struct AppRow: View {
    @Environment(AudioController.self) private var audio
    let app: AudioApp
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Button(action: open) {
                    HStack(spacing: Metrics.gap) {
                        AppIcon(icon: app.icon)
                        Text(app.name)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(app.isPlaying ? .primary : .secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .frame(width: 130)
                .help(app.name)
                .accessibilityValue(L(app.isPlaying ? "app.playing" : "app.not_playing"))
                AppLevelControl(app: app)
                DetailButton(label: LF("a11y.app_settings", app.name), action: open)
            }
            .frame(minHeight: 30)
            caption
                .padding(.leading, Metrics.icon + Metrics.gap)
                .padding(.top, -3)
                .padding(.bottom, 4)
        }
        .rowHighlight()
        .contextMenu {
            Button(L("app.hide")) { audio.setHidden(true, app: app.id, name: app.name) }
            Button(L("app.reset")) { audio.resetSettings(forApp: app.id) }
                .disabled(audio.state.apps[app.id] == nil)
        }
    }

    @ViewBuilder private var caption: some View {
        let settings = audio.settings(for: app)
        if let uid = settings.outputUID, audio.appOutputMissing(app.id) {
            Caption(text: nil, warning: LF("guard.app_missing", audio.deviceName(uid: uid)), tint: .red)
        } else if let silent = audio.silentOutput(forApp: app.id) {
            Caption(text: nil, warning: LF(audio.level(of: silent, .output).muted ? "app.output_muted" : "app.output_silent", silent.name))
        } else if let summary = settings.summary(deviceName: audio.deviceName(uid:)) {
            Caption(text: summary)
        }
    }
}

private struct Footer: View {
    @Environment(Updater.self) private var updater

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Only when a newer build is out.
            if let release = updater.available {
                MenuRow(action: updater.showAvailable) {
                    HStack {
                        Text(updateTitle(release))
                        Spacer()
                        if updater.isBusy { ProgressView().controlSize(.small) } else { Circle().fill(.tint).frame(width: 7, height: 7) }
                    }
                }
                .disabled(updater.isBusy)
            }
            MenuRow(shortcut: KeyboardShortcut("t")) {
                VisualizerWindow.shared.show()
            } label: {
                ShortcutLabel(title: L("action.visualizer"), keys: "⌘T")
            }
            MenuRow(shortcut: KeyboardShortcut(",")) {
                SettingsWindow.shared.show()
            } label: {
                ShortcutLabel(title: L("action.settings"), keys: "⌘,")
            }
            MenuRow(shortcut: KeyboardShortcut("q")) {
                NSApp.terminate(nil)
            } label: {
                ShortcutLabel(title: L("action.quit"), keys: "⌘Q")
            }
            Text(updater.build.title)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .padding(.vertical, 4)
        }
        .padding(.horizontal, Metrics.margin)
        .padding(.top, 6)
    }

    private func updateTitle(_ release: Release) -> String {
        switch updater.phase {
        case .downloading(let percent): LF("update.downloading", "\(percent)%")
        case .installing: L("update.installing")
        default: LF("update.tray", release.label)
        }
    }
}

/// A menu item's title with its keyboard shortcut on the right, as menus show them.
private struct ShortcutLabel: View {
    let title: String
    let keys: String

    var body: some View {
        HStack {
            Text(title)
            Spacer()
            Text(keys).foregroundStyle(.tertiary).accessibilityHidden(true)
        }
    }
}

// MARK: - App and device pages

/// Back to the overview, what the page is about, and back to how it was.
private struct PageTitle<Icon: View>: View {
    let title: String
    let detail: String
    let canReset: Bool
    let resetHelp: String
    let reset: () -> Void
    let back: () -> Void
    @ViewBuilder let icon: Icon

    var body: some View {
        HStack(spacing: Metrics.gap) {
            Button(action: back) {
                Image(systemName: "chevron.left")
                    .fontWeight(.semibold)
                    .frame(width: 22, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .keyboardShortcut(.cancelAction)
            .help(L("tray.back"))
            .accessibilityLabel(L("tray.back"))
            icon
            VStack(alignment: .leading, spacing: 0) {
                Text(title).fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button(L("action.reset"), action: reset)
                .controlSize(.small)
                .help(resetHelp)
                .disabled(!canReset)
        }
        .padding(.leading, Metrics.margin - 6)
        .padding(.trailing, Metrics.margin)
        .padding(.vertical, 10)
    }
}

private struct AppPage: View {
    @Environment(AudioController.self) private var audio
    let app: AudioApp
    let back: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            PageTitle(
                title: app.name, detail: L(app.isPlaying ? "app.playing" : "app.not_playing"), canReset: audio.state.apps[app.id] != nil,
                resetHelp: L("app.reset"), reset: { audio.resetSettings(forApp: app.id) }, back: back
            ) { AppIcon(icon: app.icon) }
            PanelForm { AppSections(app: app) }
        }
    }
}

private struct DevicePage: View {
    @Environment(AudioController.self) private var audio
    let device: AudioDevice
    let openEqualizer: () -> Void
    let back: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            PageTitle(
                title: device.name, detail: L("device.processing_hint"), canReset: !audio.deviceSettings(for: device.uid).isDefault,
                resetHelp: L("detail.reset_device"), reset: { audio.resetDeviceSettings(uid: device.uid) }, back: back
            ) { DeviceIcon(symbol: device.symbol, use: .chosen) }
            PanelForm { DeviceSections(device: device, openEqualizer: openEqualizer) }
        }
    }
}

private struct EqualizerPage: View {
    @Environment(AudioController.self) private var audio
    let device: AudioDevice
    let back: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            PageTitle(
                title: L("peq.title"), detail: device.name, canReset: audio.deviceSettings(for: device.uid).correction != nil,
                resetHelp: L("correction.remove"), reset: { audio.updateDeviceSettings(for: device) { $0.correction = nil } }, back: back
            ) { DeviceIcon(symbol: "slider.horizontal.3", use: .chosen) }
            PanelForm { ParametricEqualizer(device: device) }
        }
        // The first number would take the keyboard, and Escape with it.
        .task { NSApp.keyWindow?.makeFirstResponder(nil) }
    }
}

#if DEBUG
/// Lets layout snapshots show the page of an app or an output device.
struct TrayPagePreview: View {
    @Environment(AudioController.self) private var audio
    var appID: String?
    var deviceUID: String?
    var equalizerUID: String?

    var body: some View {
        Group {
            if let app = audio.apps.first(where: { $0.id == appID }) {
                AppPage(app: app) {}
            } else if let device = audio.outputDevices.first(where: { $0.uid == deviceUID }) {
                DevicePage(device: device, openEqualizer: {}) {}
            } else if let device = audio.outputDevices.first(where: { $0.uid == equalizerUID }) {
                EqualizerPage(device: device) {}
            }
        }
        .frame(width: Metrics.panelWidth)
    }
}
#endif
