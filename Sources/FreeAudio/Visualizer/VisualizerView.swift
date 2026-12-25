import MetalKit
import SwiftUI

struct VisualizerView: View {
    @Environment(AudioController.self) private var audio
    @Environment(\.accessibilityReduceMotion) private var reducesMotion
    let model: VisualizerModel
    let live: LiveSound

    var body: some View {
        HStack(spacing: 0) {
            picture
            if model.showsMeters {
                MetersPanel(live: live, isMoving: model.isMoving).transition(.move(edge: .trailing))
            }
        }
        .background(.black)
        .ignoresSafeArea()
        .preferredColorScheme(.dark)
        .onChange(of: reducesMotion, initial: true) { model.renderer?.reducesMotion = reducesMotion }
    }

    private var picture: some View {
        ZStack {
            if let renderer = model.renderer { MetalPicture(renderer: renderer) }
            if model.style.hasScale { Scales(style: model.style, live: live) }
            message
        }
        .overlay(alignment: .bottom) {
            VStack(spacing: 8) {
                Text(model.style.title).font(.caption.weight(.medium)).foregroundStyle(.white.opacity(0.75)).shadow(color: .black, radius: 3)
                VisualizerControls(model: model)
            }
            // Above the instruments' scale.
            .padding(.bottom, model.style.hasScale ? VisualScale.bottom + 10 : 18)
            .opacity(model.showsControls ? 1 : 0)
            .animation(.easeInOut(duration: 0.25), value: model.showsControls)
        }
        .contentShape(Rectangle())
        .onContinuousHover { if case .active = $0 { model.showControls() } }
        .gesture(WindowDragGesture())
        .simultaneousGesture(TapGesture(count: 2).onEnded { model.toggleFullScreen() })
        .clipped()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(model.style.title)
    }

    /// Why there's nothing to see.
    @ViewBuilder private var message: some View {
        if let failure = model.failure {
            Notice(symbol: "exclamationmark.triangle.fill", tint: .orange, text: failure) { EmptyView() }.frame(maxWidth: 360)
        } else if audio.permission == .denied {
            Notice(symbol: "lock.fill", tint: .orange, text: L("permission.denied")) {
                Button(L("permission.open_settings"), action: audio.openPrivacySettings)
            }
            .frame(maxWidth: 360)
        } else if audio.permission == .notDetermined {
            Notice(symbol: "waveform", tint: .accentColor, text: L("visual.needs_permission")) {
                Button(L("permission.request"), action: audio.requestPermission).buttonStyle(.borderedProminent)
            }
            .frame(maxWidth: 360)
        } else if !model.isMoving {
            Label(L("visual.silent"), systemImage: "music.note").font(.title3).foregroundStyle(.secondary)
        }
    }
}

private struct MetalPicture: NSViewRepresentable {
    let renderer: VisualizerRenderer
    func makeNSView(context: Context) -> MTKView { renderer.makeView() }
    func updateNSView(_ view: MTKView, context: Context) {}
}

// MARK: - Controls

/// The styles, the colours and the window's switches, on a bar of glass; menus take their place where it's narrow.
private struct VisualizerControls: View {
    @Bindable var model: VisualizerModel

    var body: some View {
        ViewThatFits(in: .horizontal) {
            bar { styles; separator; palettes; separator; switches }
            bar { menus; separator; switches }
        }
        // Stays while the pointer is on it.
        .onContinuousHover { phase in
            if case .active = phase { model.showControls(held: true) } else { model.showControls() }
        }
    }

    private func bar(@ViewBuilder _ content: () -> some View) -> some View {
        HStack(spacing: 2, content: content)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .glassEffect(.regular, in: Capsule())
            .fixedSize()
    }

    private var separator: some View { Divider().frame(height: 18).padding(.horizontal, 6) }

    @ViewBuilder private var styles: some View {
        ForEach(VisualStyle.groups, id: \.self) { group in
            if group != VisualStyle.groups.first { separator }
            ForEach(group) { style in
                let key = (VisualStyle.allCases.firstIndex(of: style) ?? 0) + 1
                ControlButton(symbol: style.symbol, title: style.title, key: "\(key)", isOn: model.style == style) { model.style = style }
            }
        }
    }

    private var palettes: some View {
        ForEach(VisualPalette.allCases) { palette in
            Button { model.palette = palette } label: {
                Circle()
                    .fill(LinearGradient(colors: Array(palette.colors.dropFirst()), startPoint: .bottomLeading, endPoint: .topTrailing))
                    .frame(width: 14, height: 14)
                    .padding(3)
                    .overlay { Circle().strokeBorder(.white, lineWidth: 1.5).opacity(model.palette == palette ? 1 : 0) }
                    .frame(width: 24, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("\(palette.title) (C)")
            .accessibilityLabel(palette.title)
            .accessibilityAddTraits(model.palette == palette ? .isSelected : [])
        }
    }

    private var menus: some View {
        Menu {
            Picker(L("visual.title"), selection: $model.style) {
                ForEach(VisualStyle.allCases) { Label($0.title, systemImage: $0.symbol).tag($0) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Picker(L("visual.palette"), selection: $model.palette) { ForEach(VisualPalette.allCases) { Text($0.title).tag($0) } }.pickerStyle(.inline)
        } label: {
            Image(systemName: model.style.symbol)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .frame(height: 28)
        .padding(.horizontal, 6)
        .accessibilityLabel(L("visual.title"))
    }

    @ViewBuilder private var switches: some View {
        ControlButton(symbol: "gauge.with.dots.needle.67percent", title: L("meters.title"), key: "M", isOn: model.showsMeters) {
            withAnimation(.snappy) { model.showsMeters.toggle() }
        }
        ControlButton(symbol: model.staysOnTop ? "pin.fill" : "pin", title: L("visual.on_top"), key: "T", isOn: model.staysOnTop) { model.staysOnTop.toggle() }
        ControlButton(
            symbol: model.isFullScreen ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right", title: L("visual.full_screen"), key: "F",
            isOn: false, action: model.toggleFullScreen
        )
    }
}

private struct ControlButton: View {
    let symbol: String
    let title: String
    let key: String
    let isOn: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isOn ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .frame(width: 32, height: 28)
                .background(isOn ? AnyShapeStyle(.white.opacity(0.18)) : AnyShapeStyle(.clear), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("\(title) (\(key))")
        .accessibilityLabel(title)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}

// MARK: - Scales

/// The instruments' lines and numbers; pointing at the analyser reads it off.
private struct Scales: View {
    let style: VisualStyle
    let live: LiveSound
    @State private var pointer: CGPoint?
    /// The level under the pointer.
    @State private var level: Float = Spectrum.floor

    var body: some View {
        GeometryReader { geometry in
            let area = CGRect(
                x: VisualScale.left, y: VisualScale.top, width: max(geometry.size.width - VisualScale.left - VisualScale.right, 1),
                height: max(geometry.size.height - VisualScale.top - VisualScale.bottom, 1)
            )
            Canvas { context, _ in draw(context, area) }
            if style == .analyzer, let pointer, area.contains(pointer) { readout(at: pointer, area) }
        }
        .onContinuousHover { phase in
            if case .active(let point) = phase { pointer = point } else { pointer = nil }
        }
    }

    private func draw(_ context: GraphicsContext, _ area: CGRect) {
        func label(_ text: String, at point: CGPoint, _ anchor: UnitPoint) {
            context.draw(Text(text).font(.system(size: 10).monospacedDigit()).foregroundStyle(.white.opacity(0.5)), at: point, anchor: anchor)
        }
        func line(from: CGPoint, to: CGPoint, _ opacity: Double) {
            context.stroke(Path { $0.move(to: from); $0.addLine(to: to) }, with: .color(.white.opacity(opacity)), lineWidth: 0.5)
        }
        for mark in VisualScale.frequencyMarks {
            let position = Spectrum.position(of: mark.hertz)
            if style == .analyzer {
                let x = area.minX + position * area.width
                line(from: CGPoint(x: x, y: area.minY), to: CGPoint(x: x, y: area.maxY), 0.12)
                label(mark.title, at: CGPoint(x: x, y: area.maxY + 7), .top)
            } else {
                let y = area.maxY - position * area.height
                line(from: CGPoint(x: area.minX - 4, y: y), to: CGPoint(x: area.minX, y: y), 0.4)
                label(mark.title, at: CGPoint(x: area.minX - 8, y: y), .trailing)
            }
        }
        guard style == .analyzer else { return }
        for level in VisualScale.levelMarks {
            let y = area.maxY - (level - VisualScale.levels.lowerBound) / (VisualScale.levels.upperBound - VisualScale.levels.lowerBound) * area.height
            line(from: CGPoint(x: area.minX, y: y), to: CGPoint(x: area.maxX, y: y), level == 0 ? 0.3 : 0.12)
            label(level == 0 ? "0 dB" : signed(level, digits: 0), at: CGPoint(x: area.minX - 8, y: y), .trailing)
        }
    }

    private func readout(at point: CGPoint, _ area: CGRect) -> some View {
        let position = (point.x - area.minX) / area.width, frequency = Spectrum.frequency(at: position)
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(.white.opacity(0.35)).frame(width: 0.5, height: area.height).offset(x: point.x, y: area.minY)
            Text("\(hertz(frequency)) · \(Pitch.name(of: frequency)) · \(level <= -96 ? "—" : signed(Double(level), digits: 0)) dB")
                .font(.caption.monospacedDigit())
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(.black.opacity(0.6), in: Capsule())
                .fixedSize()
                .offset(x: min(point.x + 8, area.maxX - 150), y: area.minY + 6)
        }
        .task(id: point) {
            repeat {
                level = live.levels[Int(position * Double(Spectrum.rows)).clamped(to: 0...Spectrum.rows - 1)]
                try? await Task.sleep(for: .milliseconds(100))
            } while !Task.isCancelled
        }
        .allowsHitTesting(false)
    }
}

/// Names of notes, with A4 at 440 Hz.
enum Pitch {
    private static let names = ["C", "C♯", "D", "D♯", "E", "F", "F♯", "G", "G♯", "A", "A♯", "B"]

    static func name(of frequency: Double) -> String {
        let note = Int((69 + 12 * log2(frequency / 440)).rounded())
        return names[((note % 12) + 12) % 12] + "\(Int((Double(note) / 12).rounded(.down)) - 1)"
    }
}

/// "440 Hz", "1.25 kHz".
func hertz(_ frequency: Double) -> String {
    frequency < 1_000 ? "\(Int(frequency.rounded())) Hz" : String(format: frequency < 10_000 ? "%.2f kHz" : "%.1f kHz", frequency / 1_000)
}

/// A number with a real minus sign, as wide as the plus.
func signed(_ value: Double, digits: Int = 1) -> String {
    String(format: "%.\(digits)f", value).replacingOccurrences(of: "-", with: "−")
}
