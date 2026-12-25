import SwiftUI

/// The numbers beside the picture: loudness as streaming services measure it, the channels, how they relate, and what
/// the output gets.
struct MetersPanel: View {
    static let width: CGFloat = 272
    let live: LiveSound
    let isMoving: Bool
    @State private var reading = LoudnessMeter.Reading()

    var body: some View {
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 18) {
                LoudnessReadout(reading: reading) {
                    live.resetLoudness()
                    reading = live.meter.reading
                }
                ChannelMeters(live: live, reading: reading)
                OutputReadout()
            }
            .padding(16)
        }
        .scrollIndicators(.never)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: Self.width)
        .background(Color(white: 0.075))
        // Five times a second is as fast as numbers can be followed. (A `TimelineView` would keep a core busy.)
        .task(id: isMoving) {
            repeat {
                reading = live.meter.reading
                try? await Task.sleep(for: .milliseconds(200))
            } while isMoving && !Task.isCancelled
        }
        .overlay(alignment: .leading) { Rectangle().fill(.white.opacity(0.08)).frame(width: 1) }
    }
}

private func title(_ text: String) -> some View {
    Text(text).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).accessibilityAddTraits(.isHeader)
}

// MARK: - Loudness

private struct LoudnessReadout: View {
    let reading: LoudnessMeter.Reading
    let reset: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                title(L("meters.loudness"))
                Spacer()
                IconButton(symbol: "arrow.counterclockwise", help: "\(L("meters.reset")) (R)", action: reset)
            }
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(number(reading.integrated)).font(.system(size: 40, weight: .medium).monospacedDigit())
                    Text("LUFS").foregroundStyle(.secondary)
                }
                Text(LF("meters.integrated", Duration.seconds(reading.seconds).formatted(.time(pattern: .minuteSecond))))
                    .font(.caption).foregroundStyle(.secondary)
            }
            .help(L("meters.integrated_help"))
            .accessibilityElement(children: .combine)
            VStack(spacing: 7) {
                LoudnessBar(title: L("meters.momentary"), value: reading.momentary)
                LoudnessBar(title: L("meters.short_term"), value: reading.shortTerm)
            }
            HStack(alignment: .top, spacing: 0) {
                // The range settles only after a while.
                figure(L("meters.range"), number(reading.seconds < 10 ? nil : reading.range), "LU", help: L("meters.range_help"))
                figure(L("meters.true_peak"), number(reading.truePeak), "dBTP", help: L("meters.true_peak_help"), warns: (reading.truePeak ?? -1) > 0)
                figure(L("meters.plr"), number(reading.peakToLoudness), "dB", help: L("meters.plr_help"))
            }
        }
    }

    private func number(_ value: Double?) -> String { value.map { signed($0) } ?? "—" }

    private func figure(_ name: String, _ value: String, _ unit: String, help: String, warns: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(name).font(.caption).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.title3.weight(.medium).monospacedDigit()).foregroundStyle(warns ? AnyShapeStyle(.orange) : AnyShapeStyle(.primary))
                Text(unit).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(help)
        .accessibilityElement(children: .combine)
    }
}

/// From -48 to 0 LUFS, with a mark at -14, where most streaming services turn music down to.
private struct LoudnessBar: View {
    let title: String
    let value: Double?

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.caption).foregroundStyle(.secondary).frame(width: 58, alignment: .leading)
            GeometryReader { geometry in
                let width = geometry.size.width
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.1))
                    Capsule().fill(.tint).frame(width: width * (((value ?? -48) + 48) / 48).clamped(to: 0...1))
                    Rectangle().fill(.white.opacity(0.7)).frame(width: 1.5, height: 10).offset(x: width * 34 / 48)
                }
                .frame(height: 6)
                .frame(maxHeight: .infinity)
            }
            .help(L("meters.target_help"))
            Text(value.map { signed($0) } ?? "—").font(.caption.monospacedDigit()).frame(width: 38, alignment: .trailing)
        }
        .frame(height: 14)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Channels

/// Both channels' levels, how alike they are, and the picture they make together.
private struct ChannelMeters: View {
    let live: LiveSound
    /// The numbers; what's drawn follows the live sound itself.
    let reading: LoudnessMeter.Reading

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            title(L("meters.channels"))
            VStack(spacing: 5) {
                level(L("balance.left"), \.left)
                level(L("balance.right"), \.right)
            }
            .help(L("meters.level_help"))
            LiveCanvas(live: live, draw: drawImage)
                .frame(height: 148)
                .help(L("meters.stereo_help"))
                .accessibilityHidden(true)
            correlation
        }
    }

    private func level(_ name: String, _ channel: KeyPath<LoudnessMeter.Reading, LoudnessMeter.Channel>) -> some View {
        HStack(spacing: 8) {
            Text(name).font(.caption).foregroundStyle(.secondary).frame(width: 16, alignment: .leading)
            LiveCanvas(live: live) { context, size in drawLevel(live.meter.reading[keyPath: channel], context, size) }.frame(height: 8)
            let peak = reading[keyPath: channel].peak
            Text(peak > -100 ? signed(peak) : "—").font(.caption.monospacedDigit()).frame(width: 38, alignment: .trailing)
        }
        .accessibilityElement(children: .combine)
    }

    private var correlation: some View {
        VStack(spacing: 3) {
            HStack {
                Text(L("meters.correlation")).foregroundStyle(.secondary)
                Spacer()
                Text(reading.correlation.map { ($0 > 0 ? "+" : "") + signed($0, digits: 2) } ?? "—").monospacedDigit()
            }
            LiveCanvas(live: live) { context, size in drawCorrelation(live.meter.reading.correlation ?? 0, context, size) }.frame(height: 6)
            HStack { Text("−1"); Spacer(); Text("0"); Spacer(); Text("+1") }.foregroundStyle(.tertiary)
        }
        .font(.caption)
        .help(L("meters.correlation_help"))
        .accessibilityElement(children: .combine)
    }

    // MARK: Drawing

    /// The empty groove everything on a bar is drawn within.
    private func groove(_ context: CGContext, _ size: CGSize) {
        context.addPath(CGPath(roundedRect: CGRect(origin: .zero, size: size), cornerWidth: size.height / 2, cornerHeight: size.height / 2, transform: nil))
        context.clip()
        context.setFillColor(gray: 1, alpha: 0.1)
        context.fill(CGRect(origin: .zero, size: size))
    }

    /// The average filled, the peak as a line, from -60 to 0 dBFS.
    private func drawLevel(_ channel: LoudnessMeter.Channel, _ context: CGContext, _ size: CGSize) {
        func x(_ level: Double) -> CGFloat { size.width * ((level + 60) / 60).clamped(to: 0...1) }
        groove(context, size)
        let colors = [NSColor.systemGreen, .systemGreen, .systemYellow, .systemRed].map(\.cgColor)
        if let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: [0, 0.68, 0.86, 1]) {
            context.saveGState()
            context.clip(to: CGRect(x: 0, y: 0, width: x(channel.average), height: size.height))
            context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: 0), options: [])
            context.restoreGState()
        }
        if channel.peak > -60 {
            context.setFillColor(.white)
            context.fill(CGRect(x: x(channel.peak) - 2, y: 0, width: 2, height: size.height))
        }
    }

    /// From -1 to 1; left of the middle the channels cancel each other out in mono.
    private func drawCorrelation(_ value: Double, _ context: CGContext, _ size: CGSize) {
        groove(context, size)
        let middle = size.width / 2, length = value * middle
        context.setFillColor((value < 0 ? NSColor.systemOrange : .controlAccentColor).cgColor)
        context.fill(CGRect(x: min(middle, middle + length), y: 0, width: abs(length), height: size.height))
        context.setFillColor(gray: 1, alpha: 0.6)
        context.fill(CGRect(x: middle - 0.5, y: 0, width: 1, height: size.height))
    }

    /// A goniometer: left against right, turned so mono stands upright. The wider it spreads, the wider the stereo image.
    private func drawImage(_ context: CGContext, _ size: CGSize) {
        let middle = CGPoint(x: size.width / 2, y: size.height / 2), reach = min(size.width, size.height) / 2 - 4
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: middle.x + x * reach, y: middle.y + y * reach) }
        context.addLines(between: [point(0, -1), point(1, 0), point(0, 1), point(-1, 0)])
        context.closePath()
        context.addLines(between: [point(-0.5, -0.5), point(0.5, 0.5)])
        context.addLines(between: [point(0.5, -0.5), point(-0.5, 0.5)])
        context.setStrokeColor(gray: 1, alpha: 0.15)
        context.setLineWidth(0.75)
        context.strokePath()

        var peak: Float = 0.05
        for i in 0..<LiveSound.waveLength { peak = max(peak, abs(live.waveLeft[i]) + abs(live.waveRight[i])) }
        // Every other sample shows the same shape for half the work.
        let trace = stride(from: 0, to: LiveSound.waveLength, by: 2).map { i in
            point(CGFloat((live.waveRight[i] - live.waveLeft[i]) / peak), CGFloat(-(live.waveRight[i] + live.waveLeft[i]) / peak))
        }
        context.setLineJoin(.bevel)
        context.setStrokeColor(NSColor.controlAccentColor.cgColor)
        context.setLineWidth(1)
        context.addLines(between: trace)
        context.strokePath()
    }
}

// MARK: - Output

/// The device, what it's fed, and what FreeAudio changes on the way.
private struct OutputReadout: View {
    @Environment(AudioController.self) private var audio

    var body: some View {
        if let device = audio.defaultOutput {
            let processing = audio.deviceSettings(for: device.uid).processing
            VStack(alignment: .leading, spacing: 6) {
                title(L("section.output"))
                Label(device.name, systemImage: device.symbol).lineLimit(1)
                OutputFormatReader(device: device) { format in
                    if !format.summary.isEmpty { row(L("format.title"), format.summary) }
                }
                row(L("meters.processing"), processing.isEmpty ? L("meters.untouched") : processing.joined(separator: "\n"))
            }
            .font(.callout)
            .help(L("meters.output_help"))
        }
    }

    private func row(_ name: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(name).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(value).multilineTextAlignment(.trailing).fixedSize(horizontal: false, vertical: true)
        }
        .font(.caption)
        .accessibilityElement(children: .combine)
    }
}
