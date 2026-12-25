import AppKit
import SwiftUI

/// The Music app's equalizer: on/off, preset menu, preamp, a dB scale and ten band sliders.
struct EqualizerPanel: View {
    let settings: EQSettings
    let onChange: (EQSettings) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text(L("eq.title"))
                Spacer(minLength: 8)
                if settings.preamp != 0 || settings.gains.contains(where: { $0 != 0 }) {
                    IconButton(symbol: "arrow.counterclockwise", help: L("action.reset")) { change { $0.apply(.flat) } }
                }
                Picker(L("eq.preset"), selection: Binding(get: { settings.preset }, set: { preset in change { $0.apply(preset) } })) {
                    // Like the Music app: "Manual" first, then the presets in alphabetical order.
                    if settings.preset == .custom {
                        Text(EQPreset.custom.title).tag(EQPreset.custom)
                        Divider()
                    }
                    ForEach(presets) { Text($0.title).tag($0) }
                }
                .labelsHidden()
                .pickerStyle(.menu)
                .controlSize(.small)
                .fixedSize()
                Toggle(L("eq.title"), isOn: Binding(get: { settings.enabled }, set: { on in change { $0.enabled = on } }))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
            }

            HStack(alignment: .top, spacing: 0) {
                band(title: L("eq.preamp"), value: settings.preamp) { value in change { $0.setPreamp(value) } }
                    .frame(width: 44)

                VStack(alignment: .trailing) {
                    Text("+12 dB")
                    Spacer()
                    Text("0 dB")
                    Spacer()
                    Text("−12 dB")
                }
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(height: EQSlider.height)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.trailing, 4)

                ForEach(0..<Equalizer.bandCount, id: \.self) { index in
                    band(title: Equalizer.labels[index], value: settings.gains[index], unit: "Hz") { value in
                        change { $0.setGain(value, band: index) }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .opacity(settings.enabled ? 1 : 0.5)
        }
    }

    private var presets: [EQPreset] {
        EQPreset.allCases.filter { $0 != .custom }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    private func band(title: String, value: Double, unit: String = "", onChange: @escaping (Double) -> Void) -> some View {
        VStack(spacing: 4) {
            EQSlider(value: value, label: unit.isEmpty ? title : "\(title) \(unit)", onChange: onChange)
                .frame(height: EQSlider.height)
            Text(title)
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private func change(_ edit: (inout EQSettings) -> Void) {
        var next = settings
        edit(&next)
        onChange(next)
    }
}

/// A native vertical slider, filled from 0 dB (SwiftUI's `Slider` can't be vertical on macOS).
struct EQSlider: NSViewRepresentable {
    static let height: CGFloat = 108

    let value: Double
    let label: String
    let onChange: (Double) -> Void

    func makeNSView(context: Context) -> NSSlider {
        let slider = NSSlider(
            value: value,
            minValue: Equalizer.gainRange.lowerBound,
            maxValue: Equalizer.gainRange.upperBound,
            target: context.coordinator,
            action: #selector(Coordinator.changed(_:))
        )
        slider.isVertical = true
        slider.isContinuous = true
        slider.neutralValue = 0
        // Eleven accent-filled tracks side by side would overpower the panel.
        slider.tintProminence = .secondary
        slider.controlSize = .small
        slider.setContentHuggingPriority(.defaultHigh, for: .horizontal)
        return slider
    }

    func updateNSView(_ slider: NSSlider, context: Context) {
        context.coordinator.onChange = onChange
        if slider.doubleValue != value { slider.doubleValue = value }
        slider.toolTip = String(format: "%@  %+.1f dB", label, value)
        slider.setAccessibilityLabel(label)
    }

    func makeCoordinator() -> Coordinator { Coordinator(onChange: onChange) }

    @MainActor
    final class Coordinator: NSObject {
        var onChange: (Double) -> Void
        init(onChange: @escaping (Double) -> Void) { self.onChange = onChange }

        @objc func changed(_ sender: NSSlider) {
            // Tenth-of-a-decibel steps, with a detent at 0 dB.
            var value = (sender.doubleValue * 10).rounded() / 10
            if abs(value) < 0.4 { value = 0 }
            onChange(value)
        }
    }
}
