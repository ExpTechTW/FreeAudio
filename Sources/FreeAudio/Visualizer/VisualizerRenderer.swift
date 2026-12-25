import MetalKit

/// Draws the visualizer: one picture a frame while something plays, and nothing while it's silent.
@MainActor
final class VisualizerRenderer: NSObject, MTKViewDelegate {
    /// Matches the shaders' `Uniforms`.
    private struct Uniforms {
        var size = SIMD2<Float>()
        var scale: Float = 1
        var time: Float = 0
        var pulse: Float = 0
        var energy: Float = 0
        var head: Float = 0
        var gain: Float = 1
        var insets = SIMD4<Float>()
        var colors = (SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>(), SIMD4<Float>())
    }

    static let framesPerSecond = 60
    /// Rows the history keeps: 17 seconds.
    private static let historyRows = 1_024
    /// More pixels than this look no better in motion and only make heat.
    private static let mostPixels = 2_560.0 * 1_600

    var style = VisualStyle.bars { didSet { needsDrawing = true } }
    var palette = VisualPalette.ocean { didSet { needsDrawing = true } }
    /// Holds still what turns and drifts by itself; the music still moves it.
    var reducesMotion = false
    /// Whether there's something to see; called when that changes.
    var onMoving: (Bool) -> Void = { _ in }
    /// Stops drawing, e.g. while the window is covered.
    var isPaused = false { didSet { view?.isPaused = isPaused } }
    /// Why it can't draw.
    private(set) var failure: String?

    private weak var view: MTKView?
    private var wasMoving = false
    private let live: LiveSound
    private let device: MTLDevice
    private let queue: MTLCommandQueue
    private let history: MTLTexture
    private var pipelines: [String: MTLRenderPipelineState] = [:]
    private var needsDrawing = true
    private var head = 0
    private var gain: Float = 1
    private var time: Float = 0
    private var lastFrame = 0.0
    private var row = [SIMD2<UInt8>](repeating: .zero, count: Spectrum.rows)

    init?(live: LiveSound) {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        let layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rg8Unorm, width: Spectrum.rows, height: Self.historyRows, mipmapped: false)
        layout.usage = .shaderRead
        guard let history = device.makeTexture(descriptor: layout) else { return nil }
        (self.live, self.device, self.queue, self.history) = (live, device, queue, history)
        super.init()
        let empty = [UInt8](repeating: 0, count: Spectrum.rows * Self.historyRows * 2)
        history.replace(region: MTLRegionMake2D(0, 0, Spectrum.rows, Self.historyRows), mipmapLevel: 0, withBytes: empty, bytesPerRow: Spectrum.rows * 2)
    }

    func makeView() -> MTKView {
        let view = MTKView(frame: .zero, device: device)
        view.colorPixelFormat = .bgra8Unorm
        view.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
        view.clearColor = MTLClearColor(red: 0.02, green: 0.02, blue: 0.03, alpha: 1)
        view.preferredFramesPerSecond = Self.framesPerSecond
        view.autoResizeDrawable = false
        view.delegate = self
        view.isPaused = isPaused
        self.view = view
        return view
    }

    /// Compiles the shaders away from the main thread, so the window opens at once.
    func prepare() async {
        do {
            let library = try await device.makeLibrary(source: Shaders.source, options: nil)
            for (vertex, fragment) in [("ridgeLine", "ridges"), ("cover", "empty")] + VisualStyle.allCases.filter({ $0 != .ridges }).map({ ("cover", $0.rawValue) }) {
                let layout = MTLRenderPipelineDescriptor()
                layout.vertexFunction = library.makeFunction(name: vertex)
                layout.fragmentFunction = library.makeFunction(name: fragment)
                layout.colorAttachments[0].pixelFormat = .bgra8Unorm
                pipelines[fragment] = try await device.makeRenderPipelineState(descriptor: layout)
            }
            needsDrawing = true
        } catch {
            failure = error.localizedDescription
            Log.error("visualizer", "著色器編譯失敗：\(error.localizedDescription)")
        }
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { needsDrawing = true }

    func draw(in view: MTKView) {
        let now = ProcessInfo.processInfo.systemUptime
        live.update(at: now)
        if live.isMoving != wasMoving {
            wasMoving = live.isMoving
            onMoving(wasMoving)
        }
        // Silent, there's nothing new to draw; it only looks for sound now and then.
        view.preferredFramesPerSecond = live.isMoving ? Self.framesPerSecond : 10
        let scale = fit(view)
        guard live.isMoving || needsDrawing, !pipelines.isEmpty, scale > 0 else { return }
        advance(to: now)
        guard let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable, let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encode(encoder, size: view.bounds.size, scale: scale)
        encoder.endEncoding()
        commands.present(drawable)
        commands.commit()
        needsDrawing = false
    }

    /// Sizes the drawable to the view, coarser on very large ones; returns its pixels per point.
    private func fit(_ view: MTKView) -> Double {
        let size = view.bounds.size, full = Double(view.window?.backingScaleFactor ?? 2)
        guard size.width >= 1, size.height >= 1 else { return 0 }
        let scale = min(full, (Self.mostPixels / (size.width * size.height)).squareRoot())
        let pixels = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        if view.drawableSize != pixels {
            view.drawableSize = pixels
            needsDrawing = true
        }
        return scale
    }

    private func advance(to now: Double) {
        let elapsed = Float(min(now - lastFrame, 0.1))
        lastFrame = now
        if !reducesMotion { time += elapsed * (0.6 + live.bars.energy) }

        var peak: Float = 0
        for i in 0..<LiveSound.waveLength { peak = max(peak, abs(live.waveLeft[i]), abs(live.waveRight[i])) }
        let wanted = 0.92 / max(peak, 0.03)
        gain += (wanted - gain) * (1 - expf(-elapsed / (wanted < gain ? 0.05 : 1.2)))

        guard live.isMoving else { return }
        // The red part is the level from -96 to 0 dBFS, the green one the bars, drawn through.
        head = (head + 1) % Self.historyRows
        let levels = live.isPlaying ? live.spectrum.levels : live.levels, bars = live.bars.heights, perBar = Float(Spectrum.rows / Bars.count)
        for i in 0..<Spectrum.rows {
            let along = max((Float(i) + 0.5) / perBar - 0.5, 0), bar = min(Int(along), Bars.count - 2), part = min(along - Float(bar), 1)
            let height = bars[bar] + (bars[bar + 1] - bars[bar]) * part * part * (3 - 2 * part)
            row[i] = SIMD2(UInt8((Self.height(levels[i]) * 255).rounded()), UInt8((height * 255).rounded()))
        }
        history.replace(region: MTLRegionMake2D(0, head, Spectrum.rows, 1), mipmapLevel: 0, withBytes: row, bytesPerRow: Spectrum.rows * 2)
    }

    /// Where a level in dBFS sits on the analyser's scale, 0…1.
    private static func height(_ level: Float) -> Float {
        let range = VisualScale.levels
        return ((level - Float(range.lowerBound)) / Float(range.upperBound - range.lowerBound)).clamped(to: 0...1)
    }

    private func encode(_ encoder: MTLRenderCommandEncoder, size: CGSize, scale: Double) {
        let colors = palette.stops.map { SIMD4($0, 1) }
        var uniforms = Uniforms(
            size: SIMD2(Float(size.width), Float(size.height)), scale: Float(scale), time: time, pulse: live.bars.pulse, energy: live.bars.energy,
            head: (Float(head) + 0.5) / Float(Self.historyRows), gain: gain,
            insets: SIMD4(Float(VisualScale.top), Float(VisualScale.left), Float(VisualScale.bottom), Float(VisualScale.right)),
            colors: (colors[0], colors[1], colors[2], colors[3])
        )
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setVertexTexture(history, index: 0)
        encoder.setFragmentTexture(history, index: 0)
        func pass(_ values: [SIMD2<Float>], _ index: Int) {
            let length = values.count * MemoryLayout<SIMD2<Float>>.stride
            // Metal copies up to 4 KB itself.
            if length <= 4_096 {
                encoder.setFragmentBytes(values, length: length, index: index)
            } else if let buffer = device.makeBuffer(bytes: values, length: length) {
                encoder.setFragmentBuffer(buffer, offset: 0, index: index)
            }
        }
        func draw(_ name: String) {
            guard let pipeline = pipelines[name] else { return }
            encoder.setRenderPipelineState(pipeline)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        }
        if style != .spectrogram { pass(zip(live.bars.heights, live.bars.caps).map { SIMD2($0, $1) }, 1) }
        switch style {
        case .ridges:
            draw("empty")
            if let pipeline = pipelines["ridges"] {
                encoder.setRenderPipelineState(pipeline)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: Spectrum.rows * 2, instanceCount: 60)
            }
        case .wave, .ring:
            pass(zip(live.waveLeft, live.waveRight).map { SIMD2($0, $1) }, 2)
            draw(style.rawValue)
        case .analyzer:
            pass(zip(live.levels, live.peaks).map { SIMD2(Self.height($0), Self.height($1)) }, 3)
            draw(style.rawValue)
        case .bars, .aurora, .spectrogram:
            draw(style.rawValue)
        }
    }
}

#if DEBUG
extension VisualizerRenderer {
    /// Moves on by a frame and returns it as a picture, for looking at the styles without a window.
    func snapshot(at now: Double, size: CGSize, scale: Double) -> CGImage? {
        live.update(at: now)
        advance(to: now)
        let width = Int(size.width * scale), height = Int(size.height * scale)
        let layout = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        layout.usage = [.renderTarget, .shaderRead]
        layout.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: layout), let commands = queue.makeCommandBuffer() else { return nil }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return nil }
        encode(encoder, size: size, scale: scale)
        encoder.endEncoding()
        commands.commit()
        commands.waitUntilCompleted()
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        texture.getBytes(&pixels, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        let info = CGBitmapInfo.byteOrder32Little.rawValue | CGImageAlphaInfo.noneSkipFirst.rawValue
        return CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                         space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info)?.makeImage()
    }
}
#endif
