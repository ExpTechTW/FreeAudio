import Charts
import SwiftUI

struct HearingPage: View {
    @Environment(HearingMonitor.self) private var hearing
    @State private var selected: Date

    init(day: Date = Date()) {
        _selected = State(initialValue: Calendar.current.startOfDay(for: day))
    }

    var body: some View {
        Form {
            Section {
                Toggle(isOn: hearing.binding(\.monitoring)) {
                    Text(L("hearing.estimate"))
                    Text(L("hearing.estimate_hint"))
                }
                if hearing.settings.monitoring { LiveLevel().padding(.vertical, 6) }
            }
            DaySection(selected: $selected)
            AllowanceSection()
            RemindersSection()
            CalibrationSection()
            RecordsSection()
        }
    }
}

extension HearingMonitor {
    /// A setting, for a control.
    fileprivate func binding<Value>(_ setting: WritableKeyPath<HearingSettings, Value>) -> Binding<Value> {
        Binding(get: { self.settings[keyPath: setting] }, set: { value in self.update { $0[keyPath: setting] = value } })
    }
}

extension Exposure {
    /// Green while well within the day's (or week's) share, orange as it nears it, red past it.
    static func doseColor(_ percent: Double) -> Color {
        percent < 50 ? .green : percent < 100 ? .orange : .red
    }

    static func doseStatus(_ percent: Double) -> String {
        L(percent < 50 ? "hearing.dose_low" : percent < 100 ? "hearing.dose_near" : "hearing.dose_over")
    }
}

// MARK: - Now

/// Today's dose as a ring, and beside it what's heard now with the last minute's trend. Changes every second, so it
/// keeps to itself what does.
private struct LiveLevel: View {
    @Environment(HearingMonitor.self) private var hearing

    var body: some View {
        let live = hearing.live
        HStack(spacing: 20) {
            DoseRing(dose: hearing.day(Date()).dose)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    Text(live?.level.map { "\(Int($0.rounded()))" } ?? "—").font(.largeTitle.weight(.semibold)).monospacedDigit()
                    Text("dB").foregroundStyle(.secondary)
                    if let level = live?.level { Text(Self.feel(level)).foregroundStyle(.secondary).padding(.leading, 4) }
                }
                Sparkline(levels: hearing.lastMinute, threshold: Double(hearing.settings.threshold)).frame(height: 32)
                Text(live.map { "\($0.device) · \(percent($0.volume))" } ?? L("hearing.nothing_now"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    private static func feel(_ level: Double) -> String {
        L(level < 70 ? "hearing.feel_soft" : level < 80 ? "hearing.feel_moderate" : level < 90 ? "hearing.feel_loud" : "hearing.feel_very_loud")
    }
}

/// How much of today's safe listening is used, as a ring that fills up.
private struct DoseRing: View {
    let dose: Double

    var body: some View {
        let color = Exposure.doseColor(dose)
        ZStack {
            Circle().stroke(.fill.tertiary, lineWidth: 8)
            Circle()
                .trim(from: 0, to: min(dose / 100, 1))
                .stroke(color, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
            VStack(spacing: 0) {
                Text("\(Int(dose.rounded()))%").font(.title2.weight(.semibold)).monospacedDigit()
                Text(L("hearing.dose_today")).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(width: 92, height: 92)
        .padding(4)
        .help(Exposure.doseStatus(dose))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L("hearing.dose_today"))
        .accessibilityValue("\(Int(dose.rounded()))%, \(Exposure.doseStatus(dose))")
    }
}

/// The last minute's levels as a line from 40 to 100 dB, with the reminder's threshold. Drawn by hand: it's drawn
/// again every second, which a chart is too costly for.
private struct Sparkline: View {
    let levels: [Double?]
    let threshold: Double

    var body: some View {
        Canvas { context, size in
            func y(_ level: Double) -> Double { size.height * (1 - (level.clamped(to: 40...100) - 40) / 60) }
            var limit = Path()
            limit.move(to: CGPoint(x: 0, y: y(threshold)))
            limit.addLine(to: CGPoint(x: size.width, y: y(threshold)))
            context.stroke(limit, with: .color(.orange.opacity(0.5)))

            let step = size.width / 59
            var line = Path()
            var last: CGPoint?
            for (second, level) in levels.enumerated() {
                guard let level else { last = nil; continue }
                let point = CGPoint(x: Double(second) * step, y: y(level))
                // A second on its own is a dot.
                if last == nil { line.move(to: point); line.addLine(to: point) } else { line.addLine(to: point) }
                last = point
            }
            context.stroke(line, with: .color(.accentColor), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
        }
        .accessibilityHidden(true)
    }
}

// MARK: - A day

private struct DaySection: View {
    @Environment(HearingMonitor.self) private var hearing
    @Binding var selected: Date

    var body: some View {
        let tally = hearing.day(selected)
        let threshold = hearing.settings.threshold
        let above = tally.seconds(from: threshold)
        Section(L("hearing.by_day")) {
            WeekOverview(
                selected: $selected,
                headline: tally.monitored > 0 ? LF("hearing.dose_of_day", Int(tally.dose.rounded())) : L("hearing.no_listening"),
                facts: tally.monitored == 0 ? [] : [
                    LF("hearing.fact_listened", durationText(tally.monitored)),
                    tally.average.map { LF("hearing.fact_average", Int($0.rounded())) },
                    LF("hearing.fact_loudest", Int(tally.peak.rounded())),
                    above >= 1 ? LF("hearing.fact_above", threshold, durationText(above)) : nil,
                ].compactMap(\.self),
                value: { hearing.day($0).dose },
                caption: { date in
                    let day = hearing.day(date)
                    return day.monitored > 0 ? "\(Int(day.dose.rounded()))%" : "—"
                },
                tint: { Exposure.doseColor(hearing.day($0).dose) }
            )
            if tally.monitored > 0 {
                LevelCurve(minutes: hearing.minutes(selected), threshold: threshold)
                Distribution(levels: tally.levels, threshold: threshold)
            }
        }
    }
}

/// How the day's listening time spreads over levels, a bar per dB, with the reminder's threshold; pointing at a bar
/// shows its time.
private struct Distribution: View {
    let levels: [Int: Double]
    let threshold: Int
    @State private var pointed: Int?

    var body: some View {
        let low = min(levels.keys.min() ?? 50, 50), high = max(levels.keys.max() ?? 90, threshold + 5)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(L("hearing.distribution"))
                Spacer()
                if let pointed {
                    Text(LF("hearing.distribution_readout", pointed, durationText(levels[pointed] ?? 0)))
                        .monospacedDigit()
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Chart {
                ForEach(levels.sorted { $0.key < $1.key }, id: \.key) { level, seconds in
                    RectangleMark(
                        xStart: .value("from", Double(level) + 0.1), xEnd: .value("to", Double(level) + 0.9),
                        yStart: .value("none", 0.0), yEnd: .value("minutes", seconds / 60)
                    )
                    .foregroundStyle(level >= threshold ? Color.orange : Color.accentColor.opacity(0.75))
                    .cornerRadius(1.5)
                }
                RuleMark(x: .value("threshold", threshold)).foregroundStyle(.orange.opacity(0.7)).lineStyle(StrokeStyle(lineWidth: 1))
            }
            .chartXScale(domain: Double(low)...Double(high + 1), range: .plotDimension(endPadding: 12))
            .chartXAxis {
                AxisMarks(values: .stride(by: 10)) { value in
                    AxisValueLabel(anchor: .top) { Text("\(Int(value.as(Double.self) ?? 0)) dB") }
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { value in
                    AxisGridLine()
                    AxisValueLabel { Text((value.as(Double.self) ?? 0) > 0 ? durationText((value.as(Double.self) ?? 0) * 60) : "0") }
                }
            }
            .chartXSelection(value: Binding(get: { pointed.map(Double.init) }, set: { pointed = $0.map { Int($0.rounded(.down)) } }))
            .frame(height: 120)
        }
        .padding(.vertical, 4)
    }
}

/// The average level through the day, a point every five minutes; the line breaks where nothing was heard. Pointing at
/// it shows the numbers.
private struct LevelCurve: View {
    let minutes: [(minute: Int, level: Double, peak: Double)]
    let threshold: Int
    @State private var pointed: Double?

    var body: some View {
        // Spans in a row make one line; a gap in listening breaks it.
        let stretches = runs(minutes.map { $0.minute / 5 }).map { $0.lowerBound * 5..<$0.upperBound * 5 }
        let low = min((minutes.map(\.level).min() ?? 50) - 5, 50), high = max((minutes.map(\.peak).max() ?? 90) + 3, Double(threshold) + 5)
        let shown = pointed.flatMap { hour in minutes.min { abs(Double($0.minute) / 60 - hour) < abs(Double($1.minute) / 60 - hour) } }
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(L("hearing.curve"))
                Spacer()
                if let shown {
                    let end = shown.minute + 5
                    Text(LF("hearing.minute_readout", String(format: "%02d:%02d–%02d:%02d", shown.minute / 60, shown.minute % 60, end / 60 % 24, end % 60),
                            Int(shown.level.rounded()), Int(shown.peak.rounded())))
                        .monospacedDigit()
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            Chart {
                RuleMark(y: .value("threshold", threshold))
                    .foregroundStyle(.orange.opacity(0.7))
                    .lineStyle(StrokeStyle(lineWidth: 1))
                    .annotation(position: .top, alignment: .leading, spacing: 2) {
                        Text(LF("hearing.threshold_line", threshold)).font(.caption2).foregroundStyle(.secondary)
                    }
                ForEach(Array(stretches.enumerated()), id: \.offset) { index, stretch in
                    ForEach(minutes.filter { stretch.contains($0.minute) }, id: \.minute) { minute in
                        LineMark(x: .value("time", Double(minute.minute) / 60), y: .value("level", minute.level), series: .value("stretch", index))
                            .foregroundStyle(.tint)
                            .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.monotone)
                        if stretch.count == 1 {
                            PointMark(x: .value("time", Double(minute.minute) / 60), y: .value("level", minute.level))
                                .foregroundStyle(.tint)
                                .symbolSize(20)
                        }
                    }
                }
                if let shown {
                    RuleMark(x: .value("time", Double(shown.minute) / 60)).foregroundStyle(.secondary.opacity(0.4))
                    PointMark(x: .value("time", Double(shown.minute) / 60), y: .value("level", shown.level))
                        .foregroundStyle(.tint)
                        .symbolSize(50)
                }
            }
            .chartXScale(domain: 0...24)
            .chartXAxis {
                AxisMarks(values: [0, 6, 12, 18, 24]) { value in
                    AxisGridLine()
                    AxisValueLabel { Text(String(format: "%02d:00", Int(value.as(Double.self) ?? 0))) }
                }
            }
            .chartYScale(domain: low...high)
            .chartYAxis {
                AxisMarks(position: .leading) { value in
                    AxisGridLine()
                    AxisValueLabel { Text("\(value.as(Int.self) ?? 0) dB") }
                }
            }
            .chartXSelection(value: $pointed)
            .frame(height: 160)
        }
    }
}

// MARK: - The week and the settings

private struct AllowanceSection: View {
    @Environment(HearingMonitor.self) private var hearing

    var body: some View {
        let week = Day.lastSeven(until: Date()).map { hearing.day($0) }
        let allowance = Exposure.weeklyDose(energy: week.reduce(0) { $0 + $1.energy })
        Section(L("hearing.this_week")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text(LF("hearing.allowance_used", Int(allowance.rounded())))
                    Spacer()
                    Text(LF("hearing.fact_listened", durationText(week.reduce(0) { $0 + $1.monitored }))).foregroundStyle(.secondary)
                }
                Meter(fraction: allowance / 100, tint: Exposure.doseColor(allowance))
                Text(L("hearing.allowance_hint")).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.vertical, 2)
        }
    }
}

private struct RemindersSection: View {
    @Environment(HearingMonitor.self) private var hearing
    @Environment(\.locale) private var locale

    var body: some View {
        Section(L("hearing.reminders")) {
            Toggle(isOn: hearing.binding(\.alerts)) {
                Text(L("hearing.remind"))
                Text(L("hearing.remind_hint"))
            }
            if hearing.settings.alerts {
                LabeledContent(L("hearing.remind_when")) {
                    Picker(L("hearing.remind_level"), selection: hearing.binding(\.threshold)) {
                        ForEach(Exposure.thresholds, id: \.self) { Text(LF("hearing.over_level", $0)).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Picker(L("hearing.remind_duration"), selection: hearing.binding(\.alertDelay)) {
                        ForEach(Exposure.alertDelays, id: \.self) { Text(LF("hearing.for_duration", durationText($0))).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
            Toggle(isOn: hearing.binding(\.weeklySummary)) {
                Text(L("hearing.weekly"))
                Text(L("hearing.weekly_hint"))
            }
            if hearing.settings.weeklySummary {
                LabeledContent(L("hearing.weekly_when")) {
                    Picker(L("hearing.weekly_when"), selection: hearing.binding(\.summaryWeekday)) {
                        ForEach(Array(weekdays.enumerated()), id: \.offset) { Text($1).tag($0 + 1) }
                    }
                    .labelsHidden()
                    .fixedSize()
                    Picker(L("hearing.weekly_when"), selection: hearing.binding(\.summaryHour)) {
                        ForEach(0..<24, id: \.self) { Text(hourName($0)).tag($0) }
                    }
                    .labelsHidden()
                    .fixedSize()
                }
            }
        }
    }

    private var weekdays: [String] {
        var calendar = Calendar.current
        calendar.locale = locale
        return calendar.weekdaySymbols
    }

    private func hourName(_ hour: Int) -> String {
        let date = Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: Date()) ?? Date()
        return date.formatted(.dateTime.hour().minute().locale(locale))
    }
}

private struct CalibrationSection: View {
    @Environment(HearingMonitor.self) private var hearing
    @Environment(AudioController.self) private var audio
    @State private var expanded = false

    var body: some View {
        let calibration = hearing.settings.calibration
        Section {
            DisclosureGroup(isExpanded: $expanded) {
                Text(L("hearing.calibrate_hint")).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(audio.outputDevices) { device in
                    row(device.uid, device.name, LF("hearing.reference", kindName(device.kind), Int(Exposure.reference(for: device.kind))), device.symbol)
                }
                // Calibrated ones that aren't connected.
                ForEach(calibration.keys.filter { uid in !audio.outputDevices.contains { $0.uid == uid } }.sorted(), id: \.self) { uid in
                    row(uid, audio.deviceName(uid: uid), L("device.not_connected"), "hifispeaker")
                }
            } label: {
                LabeledContent(L("hearing.calibrate")) {
                    Text(calibration.isEmpty ? L("hearing.not_calibrated") : LF("hearing.calibrated_count", calibration.count))
                }
            }
        }
    }

    private func row(_ uid: String, _ name: String, _ detail: String, _ symbol: String) -> some View {
        let value = hearing.calibration(for: uid)
        return LabeledContent {
            Stepper(value: Binding(get: { value }, set: { new in hearing.update { $0.calibration[uid] = new } }), in: Exposure.calibrationRange, step: 0.5) {
                Text(String(format: "%+.1f dB", value)).monospacedDigit()
            }
        } label: {
            Label {
                Text(name)
                Text(detail)
            } icon: {
                Image(systemName: symbol)
            }
        }
    }

    private func kindName(_ kind: AudioDevice.Kind) -> String {
        switch kind {
        case .headphones: L("hearing.kind_headphones")
        case .builtInSpeakers: L("hearing.kind_builtin")
        case .speakers: L("hearing.kind_speakers")
        }
    }
}

private struct RecordsSection: View {
    @Environment(HearingMonitor.self) private var hearing
    @State private var confirmingReset = false

    var body: some View {
        Section {
            LabeledContent(L("stats.records")) {
                Menu(L("stats.export")) {
                    Button(L("hearing.export_week")) { export(hearing.csv(week: Date()), name: "FreeAudio Hearing (minutes).csv") }
                    Button(L("stats.export_all")) { export(hearing.csv(), name: "FreeAudio Hearing.csv") }
                }
                .fixedSize()
                Button(L("hearing.reset"), role: .destructive) { confirmingReset = true }
            }
        }
        .confirmationDialog(L("hearing.reset_confirm"), isPresented: $confirmingReset) {
            Button(L("hearing.reset_action"), role: .destructive) { hearing.reset() }
        }
    }
}
