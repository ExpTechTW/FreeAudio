import SwiftUI

/// Reads a device's output format, and again whenever it changes.
struct OutputFormatReader<Content: View>: View {
    let device: AudioDevice
    @ViewBuilder let content: (OutputFormat) -> Content
    @State private var format = OutputFormat()
    @State private var listeners: [PropertyListener] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) { content(format) }
            .onChange(of: device.id, initial: true) {
                format = OutputFormat(of: device.id)
                listeners = OutputFormat.listeners(on: device.id) { format = OutputFormat(of: device.id) }
            }
            .onDisappear { listeners = [] }
    }
}

/// The sample rate and depth an output runs at, to choose where it has several.
struct OutputFormatRows: View {
    let device: AudioDevice

    var body: some View {
        OutputFormatReader(device: device) { format in
            LabeledContent(L("format.rate")) {
                if format.rates.count > 1 {
                    Picker(L("format.rate"), selection: Binding(get: { format.rate }, set: { OutputFormat.setRate($0, on: device.id) })) {
                        ForEach(format.rates, id: \.self) { Text(OutputFormat.title(ofRate: $0)).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                } else {
                    Text(format.rate > 0 ? OutputFormat.title(ofRate: format.rate) : "—").foregroundStyle(.secondary)
                }
            }
            if let depth = format.depth {
                LabeledContent(L("format.depth")) {
                    if format.depths.count > 1 {
                        Picker(L("format.depth"), selection: Binding(get: { depth }, set: { OutputFormat.setDepth($0, on: device.id) })) {
                            ForEach(format.depths, id: \.self) { Text($0.title).tag($0) }
                        }
                        .labelsHidden()
                        .fixedSize()
                    } else {
                        Text(depth.title).foregroundStyle(.secondary)
                    }
                }
            }
            if format.rates.count > 1 {
                Text(L("format.help")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension OutputFormat {
    static func title(ofRate rate: Double) -> String { "\((rate / 1_000).formatted(.number.precision(.fractionLength(0...2)))) kHz" }

    /// "48 kHz · 24-bit integer"; empty while nothing is known.
    var summary: String { ([rate > 0 ? Self.title(ofRate: rate) : nil, depth?.title] as [String?]).compactMap(\.self).joined(separator: " · ") }
}

extension OutputFormat.Depth {
    var title: String { LF(isFloat ? "format.float" : "format.integer", Int(bits)) }
}
