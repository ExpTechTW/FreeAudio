import SwiftUI

struct StatisticsPage: View {
    @Environment(UsageStats.self) private var usage
    @State private var selected: Date

    init(day: Date = Date()) {
        _selected = State(initialValue: Calendar.current.startOfDay(for: day))
    }

    var body: some View {
        let day = usage.day(selected)
        let hours = usage.hours(selected)
        // Time something played or recorded, however many devices at once.
        let playing = hours.reduce(0) { $1.direction == .output ? $0 + $1.minutes : $0 } * 60
        let recording = hours.reduce(0) { $1.direction == .input ? $0 + $1.minutes : $0 } * 60
        let output = day.total(.output)
        let runs = Dictionary(uniqueKeysWithValues: usage.lanes(selected, limit: .max).map { ($0.source, $0.runs) })
        Form {
            Section {
                WeekOverview(
                    selected: $selected,
                    headline: playing > 0 ? durationText(playing) : L("stats.silent_day"),
                    facts: [
                        recording > 0 ? LF("stats.fact_recorded", durationText(recording)) : nil,
                        output.averageVolume.map { LF("stats.fact_volume", percent($0)) },
                        output.mutedSeconds >= 60 ? LF("stats.fact_muted", durationText(output.mutedSeconds)) : nil,
                    ].compactMap(\.self),
                    value: { usage.day($0).total(.output).seconds },
                    caption: { shortDuration(usage.day($0).total(.output).seconds) }
                )
                HourChart(hours: hours)
            }

            SourceSection(title: L("stats.apps"), items: apps(day), runs: runs)
            SourceSection(title: L("stats.devices"), items: devices(day), runs: runs)
            RecordsSection(selected: selected)
        }
    }

    private func devices(_ day: UsageDay) -> [SourceItem] {
        day.records.filter { $0.key.kind == .output || $0.key.kind == .input }.map { key, record in
            var detail = [L(key.kind == .output ? "stats.output" : "stats.input")]
            if let average = record.averageVolume { detail.append(LF("stats.fact_volume", percent(average))) }
            if record.mutedSeconds >= 60 { detail.append(LF("stats.fact_muted", durationText(record.mutedSeconds))) }
            return SourceItem(source: key, name: record.name, seconds: record.seconds, detail: detail)
        }
    }

    private func apps(_ day: UsageDay) -> [SourceItem] {
        day.apps.map { key, record in
            let devices = record.devices.sorted { $0.value > $1.value }.prefix(2).map { day.records[$0.key]?.name ?? $0.key.key }
            return SourceItem(
                source: key, name: record.name, seconds: record.seconds,
                detail: [L(key.kind == .playingApp ? "stats.app_playing" : "stats.app_recording")] + devices
            )
        }
    }
}

extension SourceKey.Kind {
    /// Sound going out is the accent colour, and sound coming in is orange, as macOS marks the microphone.
    fileprivate var tint: Color { self == .output || self == .playingApp ? .accentColor : .orange }
}

/// How many minutes of each hour something played, and something recorded; pointing at an hour shows its minutes.
private struct HourChart: View {
    let hours: [UsageStats.Hour]
    @State private var pointed: Int?

    var body: some View {
        let output = hours.filter { $0.direction == .output }.map(\.minutes), input = hours.filter { $0.direction == .input }.map(\.minutes)
        let records = input.contains { $0 > 0 }
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Text(L("stats.by_hour"))
                Spacer()
                if let pointed {
                    Text(LF("stats.hour_readout", String(format: "%02d:00", pointed), durationText(output[pointed] * 60), durationText(input[pointed] * 60)))
                        .monospacedDigit()
                } else if records {
                    legend(L("stats.app_playing"), .playingApp)
                    legend(L("stats.app_recording"), .recordingApp)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            GeometryReader { geometry in
                Canvas { context, size in
                    let column = size.width / 24
                    for share in [0, 0.5, 1] {
                        let line = CGRect(x: 0, y: (size.height - 1) * share, width: size.width, height: 1)
                        context.fill(Path(line), with: .style(.quaternary))
                    }
                    if let pointed {
                        context.fill(Path(CGRect(x: column * Double(pointed), y: 0, width: column, height: size.height)), with: .style(.quaternary))
                    }
                    // Side by side when there's anything recorded that day.
                    let width = records ? (column - 5) / 2 : column - 6
                    func bar(_ minutes: Double, hour: Int, offset: Double, _ kind: SourceKey.Kind) {
                        guard minutes > 0 else { return }
                        let height = max(size.height * min(minutes / 60, 1), 2)
                        let rect = CGRect(x: column * Double(hour) + offset, y: size.height - height, width: width, height: height)
                        context.fill(Path(roundedRect: rect, cornerRadius: min(2.5, height / 2)), with: .color(kind.tint))
                    }
                    for hour in 0..<24 {
                        bar(output[hour], hour: hour, offset: records ? 2 : 3, .output)
                        if records { bar(input[hour], hour: hour, offset: 3 + width, .input) }
                    }
                }
                .onContinuousHover { phase in
                    let hour: Int? = if case .active(let point) = phase { min(max(Int(point.x / geometry.size.width * 24), 0), 23) } else { nil }
                    if hour != pointed { pointed = hour }
                }
            }
            .frame(height: 64)
            DayAxis()
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("stats.by_hour"))
    }

    private func legend(_ title: String, _ kind: SourceKey.Kind) -> some View {
        HStack(spacing: 4) {
            Circle().fill(kind.tint).frame(width: 6, height: 6)
            Text(title)
        }
    }
}

/// A device or app used that day.
private struct SourceItem: Identifiable {
    let source: SourceKey
    let name: String
    let seconds: Double
    let detail: [String]
    var id: SourceKey { source }
}

/// One kind of source, most used first, each with how long and when during the day.
private struct SourceSection: View {
    let title: String
    let items: [SourceItem]
    let runs: [SourceKey: [Range<Int>]]

    var body: some View {
        Section(title) {
            if items.isEmpty { Text(L("stats.nothing")).foregroundStyle(.secondary) }
            let shown = items.sorted { $0.seconds > $1.seconds }.prefix(8)
            ForEach(shown) { item in
                HStack(alignment: .top, spacing: 10) {
                    SourceIcon(source: item.source).frame(width: 24, height: 24)
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(alignment: .firstTextBaseline, spacing: Metrics.gap) {
                            Text(item.name).lineLimit(1).truncationMode(.middle)
                            Text(item.detail.joined(separator: " · ")).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                            Spacer(minLength: 4)
                            Text(durationText(item.seconds)).foregroundStyle(.secondary).monospacedDigit().lineLimit(1).layoutPriority(1)
                        }
                        DayTrack(runs: runs[item.source] ?? [], tint: item.source.kind.tint)
                        if item.id == shown.last?.id { DayAxis() }
                    }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}

private struct SourceIcon: View {
    @Environment(AudioController.self) private var audio
    let source: SourceKey

    var body: some View {
        switch source.kind {
        case .playingApp, .recordingApp:
            AppIcon(icon: AppCatalog.app(source.key).icon, size: 24)
        case .output:
            Image(systemName: audio.outputDevices.first { $0.uid == source.key }?.symbol ?? "hifispeaker").foregroundStyle(.secondary)
        case .input:
            Image(systemName: audio.inputDevices.first { $0.uid == source.key }?.symbol ?? "mic").foregroundStyle(.secondary)
        }
    }
}

/// When during the day something was in use, to the minute.
private struct DayTrack: View {
    let runs: [Range<Int>]
    let tint: Color

    var body: some View {
        Canvas { context, size in
            context.fill(Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2), with: .style(.quaternary))
            let minute = size.width / 1_440
            var used = Path()
            for run in runs {
                used.addRect(CGRect(x: Double(run.lowerBound) * minute, y: 0, width: max(Double(run.count) * minute, 1.5), height: size.height))
            }
            context.clip(to: Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height / 2))
            context.fill(used, with: .color(tint))
        }
        .frame(height: 6)
        .accessibilityHidden(true)
    }
}

private struct RecordsSection: View {
    @Environment(UsageStats.self) private var usage
    let selected: Date
    @State private var confirmingReset = false

    var body: some View {
        Section(L("stats.records")) {
            Toggle(isOn: Binding(get: { usage.settings.tracking }, set: { usage.setTracking($0) })) {
                Text(L("stats.tracking"))
                Text(L("stats.tracking_hint"))
            }
            LabeledContent {
                Menu(L("stats.export")) {
                    Button(L("stats.export_week")) { export(usage.csv(week: selected), name: "FreeAudio Statistics (minutes).csv") }
                    Button(L("stats.export_all")) { export(usage.csv(), name: "FreeAudio Statistics.csv") }
                }
                .fixedSize()
                Button(L("stats.reset"), role: .destructive) { confirmingReset = true }
            } label: {
                Text(L("stats.storage"))
                Text(usage.storedBytes.map { LF("stats.storage_detail", ByteCountFormatter.string(fromByteCount: Int64($0), countStyle: .file)) } ?? " ")
            }
        }
        .confirmationDialog(L("stats.reset_confirm"), isPresented: $confirmingReset) {
            Button(L("stats.reset_action"), role: .destructive) { usage.reset() }
        }
    }
}
