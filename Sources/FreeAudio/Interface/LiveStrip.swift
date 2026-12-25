import SwiftUI

/// What plays, dancing along the top of the panel; it opens the visualizer.
struct LiveStrip: View {
    let live: LiveSound
    @State private var hovering = false

    var body: some View {
        Button { VisualizerWindow.shared.show() } label: {
            LiveCanvas(live: live) { context, size in
                let pitch = size.width / CGFloat(Bars.count), width = pitch * 0.62
                for bar in 0..<Bars.count {
                    let height = max(CGFloat(live.bars.heights[bar]) * size.height, width)
                    let rect = CGRect(x: (CGFloat(bar) + 0.5) * pitch - width / 2, y: size.height - height, width: width, height: height)
                    context.addPath(CGPath(roundedRect: rect, cornerWidth: width / 2, cornerHeight: width / 2, transform: nil))
                }
                context.clip()
                let accent = NSColor.controlAccentColor, colors = [accent.cgColor, accent.withAlphaComponent(0.35).cgColor]
                guard let gradient = CGGradient(colorsSpace: nil, colors: colors as CFArray, locations: nil) else { return }
                context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            }
            .frame(height: 38)
            .opacity(hovering ? 0.45 : 1)
            .overlay {
                Label(L("action.visualizer"), systemImage: "arrow.up.left.and.arrow.down.right")
                    .font(.callout.weight(.medium))
                    .opacity(hovering ? 1 : 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .padding(.horizontal, Metrics.margin)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .accessibilityLabel(L("action.visualizer"))
    }
}
