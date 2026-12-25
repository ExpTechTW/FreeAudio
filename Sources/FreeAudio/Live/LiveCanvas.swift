import AppKit
import SwiftUI

/// Draws the live sound thirty times a second while it's on screen, and only looks for it now and then while it's silent.
///
/// It's a view of AppKit's with a display link of its own: a `TimelineView` has SwiftUI work out the state of every
/// slider and button around it again for each frame, which takes a whole processor core.
struct LiveCanvas: NSViewRepresentable {
    let live: LiveSound
    /// Draws into a space that starts at the top left.
    let draw: (CGContext, CGSize) -> Void

    func makeNSView(context: Context) -> LiveCanvasView { LiveCanvasView(live: live, drawing: draw) }
    func updateNSView(_ view: LiveCanvasView, context: Context) { view.drawing = draw }
    static func dismantleNSView(_ view: LiveCanvasView, coordinator: ()) { view.stop() }
}

final class LiveCanvasView: NSView {
    var drawing: (CGContext, CGSize) -> Void { didSet { needsDisplay = true } }

    private let live: LiveSound
    private var link: CADisplayLink?
    private var opening: Task<Void, Never>?
    private var isOpen = false
    private var wasMoving = false

    init(live: LiveSound, drawing: @escaping (CGContext, CGSize) -> Void) {
        self.live = live
        self.drawing = drawing
        super.init(frame: .zero)
        setAccessibilityElement(false)
    }

    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        NotificationCenter.default.removeObserver(self)
        guard let window else { return stop() }
        // The panel only hides when it closes, and keeps its views.
        NotificationCenter.default.addObserver(self, selector: #selector(follow), name: NSWindow.didChangeOcclusionStateNotification, object: window)
        follow()
    }

    @objc private func follow() {
        guard let window, window.occlusionState.contains(.visible) else { return stop() }
        guard link == nil else { return }
        let link = displayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
        setPace()
        // Once the panel is open: starting to listen takes a moment.
        opening = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(250))
            guard !Task.isCancelled, let self else { return }
            isOpen = true
            live.open()
        }
    }

    func stop() {
        link?.invalidate()
        link = nil
        opening?.cancel()
        if isOpen { live.close() }
        isOpen = false
    }

    private func setPace() {
        link?.preferredFrameRateRange = wasMoving ? CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30) : CAFrameRateRange(minimum: 5, maximum: 10, preferred: 8)
    }

    @objc private func tick() {
        live.update()
        let moves = live.isMoving
        // Once more after the last move, to show it at rest.
        if moves || wasMoving { needsDisplay = true }
        guard moves != wasMoving else { return }
        wasMoving = moves
        setPace()
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        drawing(context, bounds.size)
    }
}
