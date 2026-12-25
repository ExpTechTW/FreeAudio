import SwiftUI
import UniformTypeIdentifiers

/// The row that opens a device's parametric equalizer, with its switch.
struct ParametricEqualizerRow: View {
    let correction: HeadphoneCorrection?
    let onChange: (HeadphoneCorrection?) -> Void
    let open: () -> Void

    var body: some View {
        HStack(spacing: Metrics.gap) {
            Button(action: open) {
                HStack(spacing: Metrics.gap) {
                    RowLabel(title: L("peq.title"), detail: correction.map { "\($0.name) · \(LF("correction.filters", $0.filters.count))" } ?? L("peq.hint"))
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if var correction {
                Toggle(L("peq.title"), isOn: Binding(get: { correction.enabled }, set: { correction.enabled = $0; onChange(correction) }))
                    .toggleStyle(.switch)
                    .controlSize(.mini)
                    .labelsHidden()
            }
        }
    }
}

/// A device's parametric equalizer: its curve with a handle for every filter, over what plays right now, and the
/// filters as numbers.
struct ParametricEqualizer: View {
    @Environment(AudioController.self) private var audio
    let device: AudioDevice
    @State private var selected: Int?
    @State private var failed = false

    var body: some View {
        let correction = audio.deviceSettings(for: device.uid).correction
        Section {
            if let correction {
                let peak = correction.peak
                EqualizerCurve(correction: correction, selected: $selected, live: device == audio.defaultOutput && audio.permission == .authorized ? audio.live : nil) { edit($0) }
                    .opacity(correction.enabled ? 1 : 0.5)
                LabeledContent(L("eq.preamp")) {
                    Slider(value: Binding(get: { correction.preamp }, set: { gain in edit { $0.preamp = (gain * 10).rounded() / 10 } }), in: -24...6) { Text(L("eq.preamp")) }
                        .labelsHidden()
                        .frame(maxWidth: 130)
                    Text("\(signed(correction.preamp)) dB").font(.callout.monospacedDigit()).foregroundStyle(.secondary).frame(width: 58, alignment: .trailing)
                    Button(L("peq.auto")) { edit { $0.preamp = -(max(peak, 0) * 10).rounded(.up) / 10 } }.help(L("peq.auto_help"))
                }
                if peak + correction.preamp > 0.1 {
                    Label(LF("peq.may_clip", signed(peak + correction.preamp)), systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(L("correction.help")).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if failed {
                Label(L("correction.invalid"), systemImage: "exclamationmark.triangle.fill").font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
        }

        Section {
            if let correction, !correction.filters.isEmpty { filterRows(correction) }
            HStack(spacing: 8) {
                Button(L("peq.add"), systemImage: "plus", action: add)
                    .disabled((correction?.filters.count ?? 0) >= FilterSet.correctionCapacity)
                Spacer()
                Menu(L("peq.transfer")) {
                    Button(L("correction.import_file"), action: importFile)
                    Button(L("correction.paste")) { use(NSPasteboard.general.string(forType: .string), name: L("correction.pasted")) }
                    if let correction {
                        Divider()
                        Button(L("peq.copy")) {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(correction.text, forType: .string)
                        }
                    }
                }
                .menuStyle(.button)
                .fixedSize()
            }
        }
    }

    // MARK: Filters

    private func filterRows(_ correction: HeadphoneCorrection) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 6, verticalSpacing: 5) {
            GridRow {
                Text(L("peq.kind"))
                Text("Hz")
                Text("dB")
                Text("Q")
                Color.clear.frame(width: 1, height: 1)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            ForEach(correction.filters.indices, id: \.self) { index in
                let filter = correction.filters[index]
                GridRow {
                    Picker(L("peq.kind"), selection: Binding(get: { filter.kind }, set: { kind in edit { $0.filters[index].kind = kind } })) {
                        ForEach(FilterKind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    .frame(width: 112, alignment: .leading)
                    NumberField(name: "Hz", value: filter.frequency, range: 10...24_000, digits: 0) { value in edit { $0.filters[index].frequency = value } }
                    NumberField(name: "dB", value: filter.gain, range: -24...24, digits: 1) { value in edit { $0.filters[index].gain = value } }
                        .disabled(!filter.kind.hasGain)
                    NumberField(name: "Q", value: filter.q, range: 0.1...20, digits: 2) { value in edit { $0.filters[index].q = value } }
                    IconButton(symbol: "minus.circle", help: LF("peq.remove", index + 1)) { remove(index) }
                }
                .background(selected == index ? AnyShapeStyle(.tint.opacity(0.12)) : AnyShapeStyle(.clear), in: RoundedRectangle(cornerRadius: 5))
            }
        }
    }

    private func edit(_ change: (inout HeadphoneCorrection) -> Void) {
        audio.updateDeviceSettings(for: device) { settings in
            guard var correction = settings.correction else { return }
            change(&correction)
            settings.correction = correction
        }
    }

    private func add() {
        failed = false
        audio.updateDeviceSettings(for: device) { settings in
            var correction = settings.correction ?? HeadphoneCorrection(name: L("peq.own"), preamp: 0, filters: [])
            correction.filters.append(Filter(kind: .peak, frequency: 1_000, gain: 0, q: 1))
            settings.correction = correction
            selected = correction.filters.count - 1
        }
    }

    private func remove(_ index: Int) {
        selected = nil
        edit { $0.filters.remove(at: index) }
    }

    // MARK: Import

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
        let profile = text.flatMap { HeadphoneCorrection.parse($0, name: name.isEmpty ? L("peq.title") : name) }
        failed = profile == nil
        selected = nil
        if let profile { audio.updateDeviceSettings(for: device) { $0.correction = profile } }
    }
}

extension FilterKind {
    var title: String {
        switch self {
        case .peak: L("filter.peak")
        case .lowShelf: L("filter.low_shelf")
        case .highShelf: L("filter.high_shelf")
        case .lowPass: L("filter.low_pass")
        case .highPass: L("filter.high_pass")
        }
    }
}

/// A number to type, kept within its range.
private struct NumberField: View {
    let name: String
    let value: Double
    let range: ClosedRange<Double>
    let digits: Int
    let onChange: (Double) -> Void

    var body: some View {
        TextField(name, value: Binding(get: { value }, set: { onChange($0.clamped(to: range)) }), format: .number.precision(.fractionLength(0...digits)).grouping(.never))
            .textFieldStyle(.roundedBorder)
            .labelsHidden()
            .multilineTextAlignment(.trailing)
            .monospacedDigit()
            .frame(width: digits == 0 ? 66 : 54)
            .accessibilityLabel(name)
    }
}

// MARK: - The curve

private struct EqualizerCurve: View {
    let correction: HeadphoneCorrection
    @Binding var selected: Int?
    /// What plays on the device, if FreeAudio can hear it.
    let live: LiveSound?
    let onChange: ((inout HeadphoneCorrection) -> Void) -> Void
    @State private var dragged: Int?

    private static let height: CGFloat = 150
    private static let labels = [50.0, 200, 1_000, 5_000, 20_000]

    var body: some View {
        GeometryReader { geometry in
            let size = geometry.size, reach = correction.reach
            ZStack {
                if let live { LiveSpectrumShape(live: live) }
                Canvas { context, size in draw(context, size, reach) }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag($0, size, reach) }.onEnded { _ in dragged = nil })
        }
        .frame(height: Self.height)
        .background(.fill.quaternary)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(L("peq.curve"))
    }

    private func draw(_ context: GraphicsContext, _ size: CGSize, _ reach: Double) {
        func y(_ gain: Double) -> CGFloat { size.height / 2 * (1 - gain / reach) }
        for gain in stride(from: -reach + 5, to: reach, by: 5) {
            context.stroke(Path { $0.move(to: CGPoint(x: 0, y: y(gain))); $0.addLine(to: CGPoint(x: size.width, y: y(gain))) },
                           with: .color(.primary.opacity(gain == 0 ? 0.25 : 0.08)), lineWidth: 0.5)
            if gain != 0, Int(gain) % 10 == 0 {
                context.draw(Text(signed(gain, digits: 0)).font(.system(size: 9)).foregroundStyle(.tertiary), at: CGPoint(x: 4, y: y(gain)), anchor: .leading)
            }
        }
        for frequency in Self.labels {
            let x = Spectrum.position(of: frequency) * size.width
            if frequency < 20_000 {
                context.stroke(Path { $0.move(to: CGPoint(x: x, y: 0)); $0.addLine(to: CGPoint(x: x, y: size.height)) }, with: .color(.primary.opacity(0.08)), lineWidth: 0.5)
            }
            let text = frequency < 1_000 ? "\(Int(frequency))" : "\(Int(frequency / 1_000))k"
            context.draw(Text(text).font(.system(size: 9)).foregroundStyle(.tertiary), at: CGPoint(x: x + (frequency < 20_000 ? 3 : -3), y: size.height - 3),
                         anchor: frequency < 20_000 ? .bottomLeading : .bottomTrailing)
        }

        var curve = Path()
        for x in stride(from: 0, through: size.width, by: 2) {
            let point = CGPoint(x: x, y: y(correction.gain(at: Spectrum.frequency(at: x / size.width))))
            if x == 0 { curve.move(to: point) } else { curve.addLine(to: point) }
        }
        var filled = curve
        filled.addLine(to: CGPoint(x: size.width, y: y(0)))
        filled.addLine(to: CGPoint(x: 0, y: y(0)))
        context.fill(filled, with: .color(.accentColor.opacity(0.16)))
        context.stroke(curve, with: .color(.accentColor), lineWidth: 2)

        for (index, filter) in correction.filters.enumerated() {
            let radius: CGFloat = selected == index ? 6 : 4.5
            let handle = Path(ellipseIn: CGRect(origin: position(of: filter, size, reach), size: .zero).insetBy(dx: -radius, dy: -radius))
            context.fill(handle, with: .color(selected == index ? .accentColor : .white))
            context.stroke(handle, with: .color(selected == index ? .white : .accentColor), lineWidth: 1.5)
        }
    }

    private func position(of filter: Filter, _ size: CGSize, _ reach: Double) -> CGPoint {
        CGPoint(x: Spectrum.position(of: filter.frequency).clamped(to: 0...1) * size.width, y: size.height / 2 * (1 - (filter.kind.hasGain ? filter.gain : 0) / reach))
    }

    private func drag(_ value: DragGesture.Value, _ size: CGSize, _ reach: Double) {
        if dragged == nil {
            func distance(_ index: Int) -> CGFloat {
                let point = position(of: correction.filters[index], size, reach)
                return hypot(point.x - value.startLocation.x, point.y - value.startLocation.y)
            }
            selected = correction.filters.indices.min { distance($0) < distance($1) }.flatMap { distance($0) < 16 ? $0 : nil }
            dragged = selected ?? -1
        }
        guard let index = dragged, correction.filters.indices.contains(index), value.translation != .zero else { return }
        let frequency = Spectrum.frequency(at: (value.location.x / size.width).clamped(to: 0...1))
        // Three digits are as fine as the ear, and a detent at 0 dB.
        let step = pow(10, floor(log10(frequency)) - 2)
        var gain = ((1 - value.location.y / (size.height / 2)) * reach * 10).rounded() / 10
        if abs(gain) < 0.4 { gain = 0 }
        onChange {
            $0.filters[index].frequency = (frequency / step).rounded() * step
            if $0.filters[index].kind.hasGain { $0.filters[index].gain = gain.clamped(to: -24...24) }
        }
    }
}

/// What plays right now, faint, from -90 to 0 dBFS.
private struct LiveSpectrumShape: View {
    let live: LiveSound

    var body: some View {
        LiveCanvas(live: live) { context, size in
            context.move(to: CGPoint(x: 0, y: size.height))
            for row in 0..<Spectrum.rows {
                let x = (CGFloat(row) + 0.5) / CGFloat(Spectrum.rows) * size.width
                context.addLine(to: CGPoint(x: x, y: size.height * CGFloat((live.levels[row] / -90).clamped(to: 0...1))))
            }
            context.addLine(to: CGPoint(x: size.width, y: size.height))
            context.setFillColor(NSColor.labelColor.withAlphaComponent(0.1).cgColor)
            context.fillPath()
        }
    }
}
