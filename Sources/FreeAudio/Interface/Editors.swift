import SwiftUI
import UniformTypeIdentifiers

/// Shows a form's sections in the menu bar panel: plain rows with a line between sections. Settings shows the same
/// sections in a `Form`.
struct PanelForm<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            ForEach(sections: content) { section in
                Divider().padding(.horizontal, Metrics.margin)
                VStack(alignment: .leading, spacing: 8) {
                    if !section.header.isEmpty { section.header.panelHeader() }
                    section.content
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Metrics.margin)
                .padding(.vertical, 10)
            }
        }
        .labeledContentStyle(PanelRowStyle())
        .toggleStyle(PanelToggleStyle())
        .controlSize(.small)
    }
}

extension View {
    /// The small gray title over a section of the panel.
    func panelHeader() -> some View {
        font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
    }
}

/// A label on the left and its control on the right.
private struct PanelRowStyle: LabeledContentStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Metrics.gap) {
            configuration.label.layoutPriority(1)
            Spacer(minLength: 4)
            configuration.content
        }
        .frame(minHeight: 22)
    }
}

/// A label on the left and a switch on the right.
private struct PanelToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Metrics.gap) {
            configuration.label
            Spacer(minLength: 4)
            Toggle(isOn: configuration.$isOn) { configuration.label }.toggleStyle(.switch).labelsHidden().controlSize(.mini)
        }
        .frame(minHeight: 22)
    }
}

// MARK: - An app

/// Everything about one app's sound, as a form's sections: its volume, where it plays, its sound and its equalizer.
struct AppSections: View {
    @Environment(AudioController.self) private var audio
    let app: AudioApp

    var body: some View {
        let settings = audio.settings(for: app)
        Section { AppLevelControl(app: app) }

        Section(L("section.output")) {
            if let silent = audio.silentOutput(forApp: app.id) { SilentOutputNotice(device: silent) }
            LabeledContent(L("app.output_device")) { outputPicker(settings) }
            // Where the app plays: its own device if that's connected, otherwise the system's.
            let own = audio.outputDevices.first { $0.uid == settings.outputUID }?.uid ?? audio.defaultOutput?.uid
            let others = audio.outputDevices.filter { $0.uid != own }
            if !others.isEmpty {
                Text(L("detail.also_play_on")).font(.caption).foregroundStyle(.secondary)
                ForEach(others) { device in
                    DeviceCheckRow(device: device, checked: settings.multiOutput && settings.extraOutputUIDs.contains(device.uid)) {
                        change { $0.toggleExtraOutput(device.uid) }
                    }
                }
            }
            // Only matters while sound plays on several devices, or to undo it.
            if !audio.extraOutputs.isEmpty || settings.excludeFromGlobal {
                Toggle(L("app.exclude_global"), isOn: bind(settings.excludeFromGlobal) { $0.excludeFromGlobal = $1 })
            }
        }

        Section(L("detail.sound")) {
            BalanceRow(value: bind(settings.balance) { $0.balance = $1 })
            ChannelRow(mode: bind(settings.channels) { $0.channels = $1 })
            LevelingRow(isOn: bind(settings.leveling) { $0.leveling = $1 })
        }

        Section {
            EqualizerPanel(settings: settings.eq) { eq in change { $0.eq = eq } }
        }

        Section {
            Toggle(isOn: Binding(get: { audio.isHidden(app.id) }, set: { audio.setHidden($0, app: app.id, name: app.name) })) {
                RowLabel(title: L("app.hide"), detail: L("app.hide_hint"))
            }
        }
    }

    private func outputPicker(_ settings: AppAudioSettings) -> some View {
        Picker(L("app.output_device"), selection: bind(settings.outputUID) { $0.outputUID = $1 }) {
            Label(L("device.follow_system"), systemImage: "rectangle.on.rectangle").tag(String?.none)
            Divider()
            ForEach(audio.outputDevices) { device in
                Label(device.name, systemImage: device.symbol).tag(Optional(device.uid))
            }
            if let uid = settings.outputUID, !audio.outputDevices.contains(where: { $0.uid == uid }) {
                Text(LF("device.unavailable", audio.deviceName(uid: uid))).tag(Optional(uid))
            }
        }
        .labelsHidden()
        .fixedSize()
    }

    private func change(_ edit: (inout AppAudioSettings) -> Void) { audio.updateSettings(for: app, edit) }

    private func bind<Value>(_ value: Value, _ set: @escaping (inout AppAudioSettings, Value) -> Void) -> Binding<Value> {
        Binding(get: { value }, set: { new in change { set(&$0, new) } })
    }
}

/// The device an app is sent to is muted or at zero, so the app can't be heard; with a way to turn it back up.
private struct SilentOutputNotice: View {
    @Environment(AudioController.self) private var audio
    let device: AudioDevice

    var body: some View {
        let muted = audio.level(of: device, .output).muted
        HStack(spacing: Metrics.gap) {
            Label(LF(muted ? "app.output_muted" : "app.output_silent", device.name), systemImage: "speaker.slash.fill")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            if muted { Button(L("action.unmute")) { audio.toggleMute(device, .output) } }
        }
    }
}

// MARK: - An output device

/// Everything FreeAudio does to what plays on one output device, as a form's sections.
struct DeviceSections: View {
    @Environment(AudioController.self) private var audio
    let device: AudioDevice

    var body: some View {
        let settings = audio.deviceSettings(for: device.uid)
        Section { DeviceLevelControl(device: device, direction: .output) }

        Section(L("detail.sound")) {
            BalanceRow(value: bind(settings.balance) { $0.balance = $1 })
            ChannelRow(mode: bind(settings.channels) { $0.channels = $1 })
            LevelingRow(isOn: bind(settings.leveling) { $0.leveling = $1 })
            LabeledContent(L("delay.title")) {
                Slider(
                    value: bind(settings.delay * 1_000) { $0.delay = ($1 / 10).rounded() / 100 }, in: 0...DelayLine.maximum * 1_000
                ) { Text(L("delay.title")) }
                    .labelsHidden()
                    .frame(maxWidth: 170)
                Text("\(Int((settings.delay * 1_000).rounded())) ms")
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .frame(width: 48, alignment: .trailing)
            }
            .help(L("delay.help"))
        }

        Section {
            EqualizerPanel(settings: settings.eq) { eq in change { $0.eq = eq } }
            CorrectionRow(correction: settings.correction) { correction in change { $0.correction = correction } }
        }
    }

    private func change(_ edit: (inout DeviceAudioSettings) -> Void) { audio.updateDeviceSettings(for: device, edit) }

    private func bind<Value>(_ value: Value, _ set: @escaping (inout DeviceAudioSettings, Value) -> Void) -> Binding<Value> {
        Binding(get: { value }, set: { new in change { set(&$0, new) } })
    }
}

// MARK: - Rows both have

/// Left/right balance: a native slider filled from the centre.
private struct BalanceRow: View {
    @Binding var value: Double

    var body: some View {
        LabeledContent(L("balance.help")) {
            Slider(value: Binding(get: { value }, set: { value = abs($0) < 0.04 ? 0 : ($0 * 100).rounded() / 100 }), in: -1...1, neutralValue: 0) {
                Text(L("balance.help"))
            } minimumValueLabel: {
                Text(L("balance.left"))
            } maximumValueLabel: {
                Text(L("balance.right"))
            } ticks: {
                SliderTick(0)
            }
            .labelsHidden()
            .frame(maxWidth: 220)
        }
    }
}

/// Stereo, mono, or left and right swapped.
private struct ChannelRow: View {
    @Binding var mode: ChannelMode

    var body: some View {
        LabeledContent(L("channels.title")) {
            Picker(L("channels.title"), selection: $mode) {
                ForEach(ChannelMode.allCases) { Text($0.title).tag($0) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }
}

private struct LevelingRow: View {
    @Binding var isOn: Bool

    var body: some View {
        Toggle(L("leveling.title"), isOn: $isOn).help(L("leveling.help"))
    }
}

/// Headphone correction from an AutoEq profile.
private struct CorrectionRow: View {
    let correction: HeadphoneCorrection?
    let onChange: (HeadphoneCorrection?) -> Void
    @State private var failed = false

    var body: some View {
        LabeledContent(L("correction.title")) {
            Menu(correction?.name ?? L("correction.none")) {
                Button(L("correction.import_file"), action: importFile)
                Button(L("correction.paste")) {
                    use(NSPasteboard.general.string(forType: .string), name: L("correction.pasted"))
                }
                if correction != nil {
                    Divider()
                    Button(L("correction.remove"), role: .destructive) { onChange(nil) }
                }
            }
            .menuStyle(.button)
            .fixedSize()
            if var correction {
                Toggle(L("correction.title"), isOn: Binding(get: { correction.enabled }, set: { correction.enabled = $0; onChange(correction) }))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
            }
        }
        Text(failed ? L("correction.invalid") : correction.map { LF("correction.filters", $0.filters.count) } ?? L("correction.help"))
            .font(.caption)
            .foregroundStyle(failed ? AnyShapeStyle(.orange) : AnyShapeStyle(.secondary))
            .fixedSize(horizontal: false, vertical: true)
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.plainText]
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return }
        // "Sennheiser HD 600 ParametricEQ.txt" is the Sennheiser HD 600.
        let name = url.deletingPathExtension().lastPathComponent.replacingOccurrences(of: "ParametricEQ", with: "")
            .trimmingCharacters(in: .whitespaces.union(.punctuationCharacters))
        use(try? String(contentsOf: url, encoding: .utf8), name: name)
    }

    private func use(_ text: String?, name: String) {
        let profile = text.flatMap { HeadphoneCorrection.parse($0, name: name.isEmpty ? L("correction.title") : name) }
        failed = profile == nil
        if let profile { onChange(profile) }
    }
}
