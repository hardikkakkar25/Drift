import Charts
import DriftCore
import SwiftUI

struct Dashboard: View {
    @EnvironmentObject var model: Model

    var body: some View {
        let s = model.summary
        ScrollView {
            VStack(alignment: .leading, spacing: 32) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("\(duration(s.drift)) drifting").font(.largeTitle.bold())
                    Text(subtitle(s)).font(.title3).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)

                section("When You Drifted") { DayTape(summary: s, devices: model.devices) }

                Grid(alignment: .topLeading, horizontalSpacing: 40, verticalSpacing: 32) {
                    GridRow {
                        section("Last 7 Days") { WeekChart(week: model.week, selected: model.day) }
                        section("By Device") { DeviceSplit(summary: s, devices: model.devices) }
                    }
                    GridRow {
                        section("Top Distractions") { AppList(apps: s.apps.filter(\.drifting), empty: "Nothing distracting recorded.") }
                        section("Everything Else") { AppList(apps: s.apps.filter { !$0.drifting }, empty: "Nothing recorded yet.") }
                    }
                }
            }
            .padding(28)
            .frame(maxWidth: 1100, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .navigationTitle("Dashboard")
        .navigationSubtitle(model.isToday ? "Today" : model.day.formatted(date: .complete, time: .omitted))
        .toolbar {
            ToolbarItemGroup {
                Button { model.move(-1) } label: { Label("Previous Day", systemImage: "chevron.left") }.help("Previous Day")
                Button("Today") { model.goToday() }.disabled(model.isToday)
                Button { model.move(1) } label: { Label("Next Day", systemImage: "chevron.right") }.disabled(model.isToday).help("Next Day")
            }
        }
    }

    private func subtitle(_ s: DaySummary) -> String {
        guard s.total > 0 else { return "No activity recorded on this day." }
        return "out of \(duration(s.total)) on your devices, or \(Int((Double(s.drift) / Double(s.total) * 100).rounded()))%"
    }

    private func section(_ title: String, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title).font(.headline).accessibilityAddTraits(.isHeader)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

/// One lane per device over 24 hours. Ordinary use is a thin line; drifting stands up from it,
/// so the difference shows in height as well as color.
struct DayTape: View {
    var summary: DaySummary
    var devices: [Device]
    @EnvironmentObject var model: Model

    var body: some View {
        let drifting = Set(summary.apps.filter(\.drifting).map(\.name))
        VStack(alignment: .leading, spacing: 10) {
            ForEach(devices) { d in
                let mine = summary.sessions.filter { $0.device == d.id }
                HStack(spacing: 12) {
                    Text(d.name).font(.callout).lineLimit(1).frame(width: 130, alignment: .leading)
                    Canvas { ctx, size in
                        let span = Double(summary.to - summary.from)
                        ctx.fill(Path(CGRect(x: 0, y: size.height - 1, width: size.width, height: 1)), with: .color(Color(nsColor: .separatorColor)))
                        for on in [false, true] {
                            for s in mine where drifting.contains(s.name) == on {
                                let x = Double(s.start - summary.from) / span * size.width
                                let w = max(1.5, Double(s.end - s.start) / span * size.width)
                                let h = on ? size.height : 5
                                ctx.fill(Path(roundedRect: CGRect(x: x, y: size.height - h, width: w, height: h), cornerRadius: on ? min(2, w / 2) : 0),
                                         with: .color(on ? .orange : .secondary))
                            }
                        }
                    }
                    .frame(height: 34)
                    .accessibilityElement()
                    .accessibilityLabel(d.name)
                    .accessibilityValue(spoken(mine, drifting))
                }
            }
            HStack(spacing: 0) {
                ForEach([0, 6, 12, 18], id: \.self) { h in
                    Text(hour(h)).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .font(.caption).foregroundStyle(.secondary).padding(.leading, 142).accessibilityHidden(true)
        }
    }

    private func hour(_ h: Int) -> String {
        Calendar.current.date(byAdding: .hour, value: h, to: Date(timeIntervalSince1970: Double(summary.from) / 1000))!
            .formatted(.dateTime.hour())
    }
    private func spoken(_ s: [Session], _ on: Set<String>) -> String {
        let t = s.reduce(Millis(0)) { $0 + $1.end - $1.start }
        let d = s.filter { on.contains($0.name) }.reduce(Millis(0)) { $0 + $1.end - $1.start }
        return "\(duration(d)) drifting out of \(duration(t))"
    }
}

struct WeekChart: View {
    var week: [(day: Date, drift: Millis, total: Millis)]
    var selected: Date

    var body: some View {
        Chart(week, id: \.day) { d in
            BarMark(x: .value("Day", d.day, unit: .day), y: .value("Drifting", Double(d.drift) / 3_600_000), width: .ratio(0.55))
                .foregroundStyle(.orange.opacity(d.day == selected ? 1 : 0.55))
                .cornerRadius(3)
                .accessibilityLabel(d.day.formatted(.dateTime.weekday(.wide)))
                .accessibilityValue("\(duration(d.drift)) drifting")
        }
        .chartXAxis { AxisMarks(values: .stride(by: .day)) { _ in AxisValueLabel(format: .dateTime.weekday(.abbreviated), centered: true) } }
        .chartYAxis { AxisMarks(values: .automatic(desiredCount: 3)) { v in
            AxisGridLine()
            AxisValueLabel { if let h = v.as(Double.self) { Text("\(h.formatted()) hr") } }
        } }
        .frame(height: 160)
    }
}

struct DeviceSplit: View {
    var summary: DaySummary
    var devices: [Device]

    var body: some View {
        let drifting = Set(summary.apps.filter(\.drifting).map(\.name))
        VStack(alignment: .leading, spacing: 14) {
            ForEach(devices) { d in
                let mine = summary.sessions.filter { $0.device == d.id }
                let total = mine.reduce(Millis(0)) { $0 + $1.end - $1.start }
                let drift = mine.filter { drifting.contains($0.name) }.reduce(Millis(0)) { $0 + $1.end - $1.start }
                HStack(alignment: .firstTextBaseline) {
                    Label(d.name, systemImage: d.kind == "mac" ? "laptopcomputer" : "smartphone").lineLimit(1)
                    Spacer()
                    Text("\(duration(drift)) of \(duration(total))").foregroundStyle(.secondary).monospacedDigit()
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(d.name), \(duration(drift)) drifting out of \(duration(total))")
            }
            if devices.count == 1 { Text("Add your phones under Devices to see them here.").font(.callout).foregroundStyle(.secondary) }
        }
    }
}

struct AppList: View {
    var apps: [AppTotal]
    var empty: String
    @EnvironmentObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if apps.isEmpty { Text(empty).foregroundStyle(.secondary) }
            ForEach(apps.prefix(8)) { a in
                HStack {
                    Text(a.name).lineLimit(1)
                    Spacer()
                    Text(duration(a.millis)).foregroundStyle(.secondary).monospacedDigit()
                }
                .frame(minHeight: 28)
                .contentShape(Rectangle())
                .contextMenu {
                    Button(a.drifting ? "Mark as Not Distracting" : "Mark as Distracting") { model.setDistracting(a.name, !a.drifting) }
                }
                .accessibilityElement(children: .combine)
            }
        }
    }
}
