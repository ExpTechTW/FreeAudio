import AppKit
import SwiftUI

/// A notice over whatever is on screen: it never takes focus, shows over full-screen apps, and fades away by itself.
/// A new one replaces the last.
@MainActor
private final class FloatingPanel {
    enum Place { case top, topRight }

    private let panel: NSPanel
    private let place: Place
    private var hiding: Task<Void, Never>?
    /// Counts showings, so fading out one doesn't hide the next.
    private var generation = 0

    init(_ place: Place, takesClicks: Bool) {
        self.place = place
        panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.ignoresMouseEvents = !takesClicks
        panel.isReleasedWhenClosed = false
    }

    func show(_ content: some View, on screen: NSScreen?, seconds: Double, fadeIn: TimeInterval = 0) {
        generation += 1
        let host = FirstClickHostingView(rootView: content)
        let size = host.fittingSize
        panel.contentView = host
        if let area = screen?.visibleFrame {
            let x = place == .top ? area.midX - size.width / 2 : area.maxX - size.width - 16
            panel.setFrame(NSRect(origin: NSPoint(x: x, y: area.maxY - size.height - 12), size: size), display: true)
        }
        panel.alphaValue = fadeIn > 0 ? 0 : 1
        panel.orderFrontRegardless()
        if fadeIn > 0 { NSAnimationContext.runAnimationGroup { $0.duration = fadeIn; panel.animator().alphaValue = 1 } }
        hiding?.cancel()
        hiding = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            if !Task.isCancelled { self?.hide() }
        }
    }

    func hide() {
        hiding?.cancel()
        let shown = generation
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; panel.animator().alphaValue = 0 }) {
            MainActor.assumeIsolated { [weak self] in
                guard let self, generation == shown else { return }
                panel.orderOut(nil)
                // Nothing is left behind to redraw.
                panel.contentView = nil
            }
        }
    }
}

/// The panel never becomes the key window, so a button in it has to take the first click.
private final class FirstClickHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// What a notice looks like: a symbol, a title and a line under it.
struct FloatingNotice: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String?
    var symbolSize: CGFloat = 22

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: symbolSize, weight: .medium))
                .foregroundStyle(tint)
                .frame(width: symbolSize * 1.3)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.semibold)
                if let detail { Text(detail).font(.callout).foregroundStyle(.secondary) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .accessibilityElement(children: .combine)
    }
}

/// A brief notice at the top of the screen, like the system's volume HUD. Clicking it dismisses it and runs `onClick`.
@MainActor
final class HUD {
    static let shared = HUD()

    private lazy var panel = FloatingPanel(.top, takesClicks: true)

    func show(symbol: String, tint: Color, title: String, message: String, onClick: (() -> Void)? = nil) {
        let button = Button { [weak self] in
            self?.panel.hide()
            onClick?()
        } label: {
            FloatingNotice(symbol: symbol, tint: tint, title: title, detail: message, symbolSize: 26)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 380, alignment: .leading)
                .contentShape(Rectangle())
        }
        panel.show(
            button.buttonStyle(.plain).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous)),
            on: .main, seconds: 8, fadeIn: 0.2
        )
    }
}

/// A small badge in the top-right corner of the screen saying what a shortcut just did, like the system's volume and
/// brightness indicators.
@MainActor
final class OSD {
    static let shared = OSD()

    private lazy var panel = FloatingPanel(.topRight, takesClicks: false)

    func show(symbol: String, tint: Color, title: String, detail: String?) {
        // The screen with the mouse, which is the one being looked at.
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? .main
        panel.show(OSDView(symbol: symbol, tint: tint, title: title, detail: detail), on: screen, seconds: 1.5)
    }
}

struct OSDView: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String?

    var body: some View {
        FloatingNotice(symbol: symbol, tint: tint, title: title, detail: detail)
            .lineLimit(1)
            .truncationMode(.middle)
            .frame(minWidth: 200, maxWidth: 300, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
