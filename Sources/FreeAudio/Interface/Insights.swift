import SwiftUI
import UniformTypeIdentifiers

/// The day being looked at, the number it comes down to and what goes with it, over its week as a row of bars. Clicking
/// a bar picks that day, and the arrows move a week.
struct WeekOverview: View {
    @Environment(\.locale) private var locale
    @Binding var selected: Date
    /// What the selected day comes down to.
    let headline: String
    var facts: [String] = []
    /// How much a day had, and how that's written; the bars are scaled to the week's largest.
    let value: (Date) -> Double
    let caption: (Date) -> String
    /// The bar's colour for a day.
    var tint: (Date) -> Color = { _ in .accentColor }

    var body: some View {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let days = Day.week(of: selected, calendar: calendar)
        let values = days.map(value)
        let largest = max(values.max() ?? 0, 1e-9)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(dayName(today: today)).foregroundStyle(.secondary)
                    Text(headline).font(.title.weight(.semibold)).monospacedDigit()
                    if !facts.isEmpty {
                        Text(facts.joined(separator: " · ")).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                .accessibilityElement(children: .combine)
                Spacer(minLength: 12)
                ControlGroup {
                    Button { move(-7, today: today) } label: { Label(L("stats.previous_week"), systemImage: "chevron.left") }
                    Button { move(7, today: today) } label: { Label(L("stats.next_week"), systemImage: "chevron.right") }
                        .disabled(days.last.map { $0 >= today } ?? true)
                }
                .labelStyle(.iconOnly)
                .fixedSize()
            }
            HStack(alignment: .bottom, spacing: 0) {
                ForEach(Array(zip(days, values)), id: \.0) { date, amount in
                    DayBar(
                        weekday: date.formatted(.dateTime.weekday(.abbreviated).locale(locale)), caption: date > today ? " " : caption(date),
                        fraction: amount / largest, tint: tint(date), selected: date == selected
                    ) { selected = date }
                        .disabled(date > today)
                        .accessibilityLabel(date.formatted(.dateTime.month().day().weekday(.wide).locale(locale)))
                }
            }
        }
        .padding(.vertical, 6)
    }

    private func dayName(today: Date) -> String {
        let date = selected.formatted(.dateTime.month().day().weekday(.wide).locale(locale))
        return selected == today ? "\(L("stats.today")) · \(date)" : date
    }

    /// Keeps to days that have been.
    private func move(_ days: Int, today: Date) {
        if let date = Calendar.current.date(byAdding: .day, value: days, to: selected) { selected = min(date, today) }
    }
}

private struct DayBar: View {
    private static let height = 72.0

    let weekday: String
    let caption: String
    let fraction: Double
    let tint: Color
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                Text(caption).font(.caption2.monospacedDigit()).foregroundStyle(selected ? .primary : .secondary).lineLimit(1)
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .fill(fraction > 0 ? AnyShapeStyle(tint.opacity(selected ? 1 : hovering ? 0.55 : 0.35)) : AnyShapeStyle(.fill.tertiary))
                    .frame(width: 30, height: fraction > 0 ? max(Self.height * fraction, 4) : 2)
                Text(weekday).font(.caption.weight(selected ? .semibold : .regular)).foregroundStyle(selected ? .primary : .secondary)
            }
            .frame(maxWidth: .infinity, minHeight: Self.height + 38, alignment: .bottom)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityValue(caption)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// The hours under something that shows a day from left to right.
struct DayAxis: View {
    var body: some View {
        HStack(spacing: 0) {
            ForEach([0, 6, 12, 18, 24], id: \.self) { hour in
                if hour > 0 { Spacer(minLength: 0) }
                Text(String(format: "%02d", hour))
            }
        }
        .font(.caption2.monospacedDigit())
        .foregroundStyle(.tertiary)
        .accessibilityHidden(true)
    }
}

/// A share of something, on a track.
struct Meter: View {
    let fraction: Double
    let tint: Color

    var body: some View {
        GeometryReader { geometry in
            Capsule().fill(.fill.tertiary)
            Capsule().fill(tint).frame(width: fraction > 0 ? max(geometry.size.width * min(fraction, 1), 6) : 0)
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

/// Minutes and hours as they read best under a bar: "45m" under an hour, "4.7h" above it.
func shortDuration(_ seconds: Double) -> String {
    guard seconds >= 60 else { return seconds > 0 ? "<1m" : "—" }
    if seconds < 3_600 { return "\(Int((seconds / 60).rounded()))m" }
    return String(format: "%.1fh", seconds / 3_600)
}

/// Saves `text` where the user picks.
@MainActor
func export(_ text: String, name: String) {
    let panel = NSSavePanel()
    panel.allowedContentTypes = [.commaSeparatedText]
    panel.nameFieldStringValue = name
    guard panel.runModal() == .OK, let url = panel.url else { return }
    try? text.write(to: url, atomically: true, encoding: .utf8)
}
