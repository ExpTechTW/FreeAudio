import AppKit
import SwiftUI

/// What the visualizer window shows, remembered for the next time.
@MainActor
@Observable
final class VisualizerModel {
    var style: VisualStyle { didSet { UserDefaults.standard.set(style.rawValue, forKey: "visualizer.style"); renderer?.style = style } }
    var palette: VisualPalette { didSet { UserDefaults.standard.set(palette.rawValue, forKey: "visualizer.palette"); renderer?.palette = palette } }
    var showsMeters: Bool { didSet { UserDefaults.standard.set(showsMeters, forKey: "visualizer.meters"); onChange() } }
    var staysOnTop: Bool { didSet { UserDefaults.standard.set(staysOnTop, forKey: "visualizer.onTop"); onChange() } }

    /// The controls show while the pointer moves.
    private(set) var showsControls = true
    fileprivate(set) var isFullScreen = false
    fileprivate(set) var isMoving = false
    fileprivate(set) var failure: String?

    @ObservationIgnored let renderer: VisualizerRenderer?
    @ObservationIgnored fileprivate var onChange: () -> Void = {}
    @ObservationIgnored var toggleFullScreen: () -> Void = {}
    @ObservationIgnored private var hiding: Task<Void, Never>?

    init(live: LiveSound) {
        let defaults = UserDefaults.standard
        style = defaults.string(forKey: "visualizer.style").flatMap(VisualStyle.init(rawValue:)) ?? .bars
        palette = defaults.string(forKey: "visualizer.palette").flatMap(VisualPalette.init(rawValue:)) ?? .ocean
        showsMeters = defaults.bool(forKey: "visualizer.meters")
        staysOnTop = defaults.bool(forKey: "visualizer.onTop")
        renderer = VisualizerRenderer(live: live)
        renderer?.style = style
        renderer?.palette = palette
        failure = renderer == nil ? L("visual.no_metal") : nil
    }

    /// Shows the controls, and hides them again once the pointer rests; `held` keeps them.
    func showControls(held: Bool = false) {
        if !showsControls { showsControls = true; onChange() }
        hiding?.cancel()
        guard !held else { return }
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.5))
            guard !Task.isCancelled, let self else { return }
            showsControls = false
            onChange()
        }
    }

    func step(by offset: Int) {
        let all = VisualStyle.allCases
        style = all[((all.firstIndex(of: style) ?? 0) + offset + all.count) % all.count]
    }

    func nextPalette() {
        let all = VisualPalette.allCases
        palette = all[((all.firstIndex(of: palette) ?? 0) + 1) % all.count]
    }
}

/// The visualizer: a dark window that shows what plays, with meters beside it when asked.
@MainActor
final class VisualizerWindow: NSObject, NSWindowDelegate {
    static let shared = VisualizerWindow()

    /// What the window shows; handed over once at launch.
    var models: SettingsWindow.Models?
    private var window: KeyWindow?
    private var model: VisualizerModel?
    private var isWatching = false
    /// Keeps the loudness going while the window is covered and draws nothing.
    private var pump: Timer?
    /// Keeps the display on while it plays in full screen.
    private var awake: NSObjectProtocol?

    func show() {
        guard let models else { return }
        let window = self.window ?? makeWindow(models)
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        // Visible even when macOS doesn't hand FreeAudio the focus.
        window.orderFrontRegardless()
        model?.showControls()
        update()
    }

    private func makeWindow(_ models: SettingsWindow.Models) -> KeyWindow {
        let model = VisualizerModel(live: models.audio.live)
        let window = KeyWindow(
            contentRect: NSRect(x: 0, y: 0, width: 960, height: 600),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView], backing: .buffered, defer: true
        )
        window.isReleasedWhenClosed = false
        window.title = L("visual.title")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        window.collectionBehavior = [.fullScreenPrimary, .managed]
        window.contentMinSize = NSSize(width: 560, height: 340)
        let content = NSHostingView(rootView: VisualizerView(model: model, live: models.audio.live)
            .environment(models.audio).environment(\.locale, models.language.language.locale))
        content.sizingOptions = []
        window.contentView = content
        window.center()
        window.setFrameAutosaveName("FreeAudio.visualizer")
        window.delegate = self
        window.onKey = { [weak self] in self?.press($0) ?? false }

        model.onChange = { [weak self] in self?.update() }
        model.toggleFullScreen = { [weak window] in window?.toggleFullScreen(nil) }
        model.renderer?.onMoving = { [weak self] moving in
            self?.model?.isMoving = moving
            self?.update()
        }
        Task {
            await model.renderer?.prepare()
            if let failure = model.renderer?.failure { model.failure = failure }
        }
        self.model = model
        self.window = window
        return window
    }

    /// Brings everything that depends on what the window shows up to date.
    private func update() {
        guard let models, let model, let window else { return }
        let live = models.audio.live
        let visible = window.occlusionState.contains(.visible)
        model.renderer?.isPaused = !visible
        // Covered, only the meters still need the sound.
        let watches = visible || model.showsMeters
        if watches != isWatching {
            isWatching = watches
            if watches { live.open() } else { live.close() }
        }
        if model.showsMeters, !live.measuresLoudness { live.resetLoudness() }
        live.measuresLoudness = model.showsMeters
        if model.showsMeters, !visible {
            if pump == nil {
                pump = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in MainActor.assumeIsolated { live.update() } }
            }
        } else {
            pump?.invalidate()
            pump = nil
        }

        window.level = model.staysOnTop && !model.isFullScreen ? .floating : .normal
        let buttons = window.standardWindowButton(.closeButton)?.superview
        let alpha: CGFloat = model.showsControls || model.isFullScreen ? 1 : 0
        if buttons?.alphaValue != alpha { buttons?.animator().alphaValue = alpha }
        if model.isFullScreen, !model.showsControls { NSCursor.setHiddenUntilMouseMoves(true) }

        let keepsAwake = model.isFullScreen && model.isMoving && visible
        if keepsAwake, awake == nil {
            awake = ProcessInfo.processInfo.beginActivity(options: .idleDisplaySleepDisabled, reason: "Visualizer in full screen")
        } else if !keepsAwake, let activity = awake {
            ProcessInfo.processInfo.endActivity(activity)
            awake = nil
        }
    }

    /// Whether the key did something.
    private func press(_ event: NSEvent) -> Bool {
        guard let model, event.modifierFlags.isDisjoint(with: [.command, .control, .option]) else { return false }
        switch event.specialKey {
        case .leftArrow: model.step(by: -1)
        case .rightArrow: model.step(by: 1)
        default:
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "c": model.nextPalette()
            case "f": model.toggleFullScreen()
            case "m": withAnimation(.snappy) { model.showsMeters.toggle() }
            case "t": model.staysOnTop.toggle()
            case "r" where model.showsMeters: models?.audio.live.resetLoudness()
            case "\u{1B}" where model.isFullScreen: model.toggleFullScreen()
            case let key?:
                guard let number = Int(key), VisualStyle.allCases.indices.contains(number - 1) else { return false }
                model.style = VisualStyle.allCases[number - 1]
            case nil: return false
            }
        }
        model.showControls()
        return true
    }

    func windowDidChangeOcclusionState(_ notification: Notification) { update() }

    func windowDidEnterFullScreen(_ notification: Notification) {
        model?.isFullScreen = true
        update()
    }

    func windowDidExitFullScreen(_ notification: Notification) {
        model?.isFullScreen = false
        update()
    }

    func windowWillClose(_ notification: Notification) {
        guard let live = models?.audio.live else { return }
        pump?.invalidate()
        pump = nil
        if let awake { ProcessInfo.processInfo.endActivity(awake) }
        awake = nil
        live.measuresLoudness = false
        if isWatching { live.close() }
        isWatching = false
        // Let go, so nothing of it keeps drawing behind the scenes.
        model?.onChange = {}
        model?.renderer?.isPaused = true
        window?.contentView = NSView()
        model = nil
        window = nil
    }
}

/// Hands key presses over first.
final class KeyWindow: NSWindow {
    var onKey: (NSEvent) -> Bool = { _ in false }

    override func keyDown(with event: NSEvent) {
        if !onKey(event) { super.keyDown(with: event) }
    }
}
