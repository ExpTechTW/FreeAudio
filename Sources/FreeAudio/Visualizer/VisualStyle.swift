import SwiftUI

/// What the visualizer draws.
enum VisualStyle: String, CaseIterable, Identifiable {
    case bars, ring, ridges, aurora
    case wave, spectrogram, analyzer

    /// Pictures that move with the music, and instruments to read.
    static let groups: [[VisualStyle]] = [[.bars, .ring, .ridges, .aurora], [.wave, .spectrogram, .analyzer]]

    var id: Self { self }
    var title: String { L("visual.\(rawValue)") }
    var hasScale: Bool { self == .spectrogram || self == .analyzer }

    var symbol: String {
        switch self {
        case .bars: "chart.bar.fill"
        case .ring: "sun.max"
        case .ridges: "mountain.2"
        case .aurora: "wind"
        case .wave: "waveform.path"
        case .spectrogram: "square.grid.4x3.fill"
        case .analyzer: "chart.xyaxis.line"
        }
    }
}

/// Four colours from quiet or low to loud or high.
enum VisualPalette: String, CaseIterable, Identifiable {
    case ocean, sunset, forest, mono

    var id: Self { self }
    var title: String { L("palette.\(rawValue)") }
    var colors: [Color] { stops.map { Color(.sRGB, red: Double($0.x), green: Double($0.y), blue: Double($0.z)) } }

    var stops: [SIMD3<Float>] {
        switch self {
        case .ocean: [[0.05, 0.27, 0.78], [0.05, 0.52, 1.0], [0.12, 0.80, 0.98], [0.68, 0.98, 0.90]]
        case .sunset: [[0.62, 0.06, 0.24], [0.95, 0.24, 0.20], [1.0, 0.55, 0.16], [1.0, 0.89, 0.50]]
        case .forest: [[0.02, 0.36, 0.30], [0.06, 0.66, 0.42], [0.44, 0.88, 0.38], [0.92, 0.98, 0.60]]
        case .mono: [[0.34, 0.36, 0.40], [0.56, 0.58, 0.62], [0.80, 0.82, 0.85], [1.0, 1.0, 1.0]]
        }
    }
}

/// Where the instruments leave room for their scales, in points, and what those show.
enum VisualScale {
    static let top: CGFloat = 44, left: CGFloat = 48, bottom: CGFloat = 30, right: CGFloat = 18
    /// The analyser's levels in dBFS, bottom to top.
    static let levels = -96.0...0.0
    static let levelMarks = stride(from: -84.0, through: 0, by: 12).map { $0 }
    static let frequencyMarks: [(hertz: Double, title: String)] = [
        (20, "20"), (50, "50"), (100, "100"), (200, "200"), (500, "500"), (1_000, "1k"), (2_000, "2k"), (5_000, "5k"), (10_000, "10k"), (20_000, "20k"),
    ]
}
