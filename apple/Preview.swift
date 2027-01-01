import SwiftUI
import Charts

struct Series {
    struct Point: Identifiable {
        let id: Int
        let key: String
        let value: Double
    }
    let category: String
    let metric: String
    let points: [Point]

    init?(_ text: String) {
        let rows = text.split(whereSeparator: \.isNewline).map {
            $0.split(separator: ",", omittingEmptySubsequences: false)
                .map { $0.trimmingCharacters(in: .whitespaces) }
        }
        guard (3...101).contains(rows.count), rows.allSatisfy({ $0.count == 2 }),
              !rows[0][0].isEmpty, !rows[0][1].isEmpty else { return nil }
        var items = [Point]()
        var labels = Set<String>()
        for pair in rows.dropFirst() {
            guard let n = Double(pair[1]), n.isFinite, abs(n) < 1e100,
                  !pair[0].isEmpty, labels.insert(pair[0]).inserted else { return nil }
            items.append(Point(id: items.count, key: pair[0], value: n))
        }
        category = rows[0][0]
        metric = rows[0][1]
        points = items
    }
}

struct ResultPreview: View {
    @ObservedObject var model: StudioModel
    @State private var table = false
    @State private var column = false
    @State private var selected: String?
    @Environment(\.colorScheme) private var scheme
    let compact: Bool
    let accent = Color(red: 0.32, green: 0.30, blue: 0.91)

    private func number(_ n: Double) -> String {
        n.formatted(.number.precision(.fractionLength(0...2)))
    }

    private func stat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label).font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
            Text(value).font(.system(size: compact ? 21 : 26, weight: .semibold, design: .rounded))
                .monospacedDigit().lineLimit(1).minimumScaleFactor(0.65)
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chart(_ data: Series) -> some View {
        Chart(data.points) { item in
            if column {
                BarMark(x: .value(data.category, item.key), y: .value(data.metric, item.value),
                        width: .ratio(0.60)).cornerRadius(6)
                    .foregroundStyle(accent.gradient)
            } else {
                AreaMark(x: .value(data.category, item.key), y: .value(data.metric, item.value))
                    .interpolationMethod(.monotone)
                    .foregroundStyle(LinearGradient(colors: [accent.opacity(0.27), accent.opacity(0.015)],
                                                    startPoint: .top, endPoint: .bottom))
                LineMark(x: .value(data.category, item.key), y: .value(data.metric, item.value))
                    .interpolationMethod(.monotone).foregroundStyle(accent)
                    .lineStyle(StrokeStyle(lineWidth: 3.2, lineCap: .round))
                PointMark(x: .value(data.category, item.key), y: .value(data.metric, item.value))
                    .symbolSize(selected == item.key ? 106 : 48).foregroundStyle(accent)
            }
            if selected == item.key {
                RuleMark(x: .value(data.category, item.key))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 4])).foregroundStyle(accent.opacity(0.5))
                    .annotation(position: .top, overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        Text(item.key + "   " + number(item.value)).font(.caption.bold()).foregroundStyle(.white)
                            .padding(.horizontal, 10).padding(.vertical, 6).background(accent, in: Capsule())
                    }
            }
        }
        .chartXSelection(value: $selected)
        .chartXAxis { AxisMarks { AxisValueLabel() } }
        .chartYAxis {
            AxisMarks(position: .leading, values: .automatic(desiredCount: 5)) { _ in
                AxisGridLine(stroke: StrokeStyle(dash: [3, 4])).foregroundStyle(Color.secondary.opacity(0.2))
                AxisValueLabel()
            }
        }
        .frame(minHeight: compact ? 142 : 170, maxHeight: .infinity)
        .accessibilityRepresentation {
            // The line, point and fill describe the same observation.
            // Reading the marks separately would triple the spoken total.
            VStack {
                Text(data.metric).accessibilityAddTraits(.isHeader)
                ForEach(data.points) { point in
                    Text(point.key + ", " + number(point.value))
                }
            }
        }
    }

    private func report(_ data: Series) -> some View {
        let total = data.points.map(\.value).reduce(0, +)
        let best = data.points.max { $0.value < $1.value }!
        return VStack(alignment: .leading, spacing: compact ? 14 : 22) {
            HStack {
                Text(data.metric).font(.system(size: compact ? 19 : 23, weight: .bold)).lineLimit(1)
                Spacer()
                HStack(spacing: 3) {
                    choice("chart.xyaxis.line", "Line chart", !table && !column) { table = false; column = false }
                    choice("chart.bar.fill", "Bar chart", !table && column) { table = false; column = true }
                    choice("tablecells", "Table", table) { table = true }
                }.padding(3).background(.secondary.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
            }
            if table {
                ScrollView {
                    Grid(horizontalSpacing: 20, verticalSpacing: 11) {
                        GridRow {
                            Text(data.category).fontWeight(.semibold).gridColumnAlignment(.leading)
                            Spacer()
                            Text(data.metric).fontWeight(.semibold).gridColumnAlignment(.trailing)
                        }
                        Divider()
                        ForEach(data.points) { item in
                            GridRow { Text(item.key); Color.clear.frame(height: 1); Text(number(item.value)).monospacedDigit() }
                        }
                    }.textSelection(.enabled)
                }
            } else {
                HStack(spacing: compact ? 12 : 22) {
                    stat("Total", number(total))
                    Divider()
                    stat("Average", number(total / Double(data.points.count)))
                    Divider()
                    stat("Peak · " + best.key, number(best.value))
                }.frame(height: compact ? 49 : 56)
                chart(data).padding(.top, compact ? 6 : 10)
            }
        }
    }

    private func choice(_ icon: String, _ name: String, _ active: Bool, _ select: @escaping () -> Void) -> some View {
        Button(action: select) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium)).frame(width: 34, height: 28)
                .foregroundStyle(active ? accent : .secondary)
                .background(active ? (scheme == .dark ? Color.black : Color.white) : Color.clear,
                            in: RoundedRectangle(cornerRadius: 7))
        }.buttonStyle(.plain).accessibilityLabel(name).help(name)
    }

    var body: some View {
        Group {
            #if os(macOS)
            if let image = model.figure {
                Image(nsImage: image).resizable().scaledToFit().accessibilityLabel("Script figure")
            } else { output }
            #else
            output
            #endif
        }
        .padding(compact ? 16 : 26)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background, in: RoundedRectangle(cornerRadius: compact ? 19 : 0))
        .overlay(RoundedRectangle(cornerRadius: 19).stroke(.secondary.opacity(compact ? 0.14 : 0)))
        .onChange(of: model.name) { _, _ in table = false; column = false; selected = nil }
    }

    @ViewBuilder private var output: some View {
        if let data = Series(model.preview) { report(data) }
        else if !model.preview.isEmpty {
            ScrollView {
                Text(model.preview).font(.system(size: 17, design: .monospaced)).lineSpacing(6)
                    .textSelection(.enabled).frame(maxWidth: .infinity, alignment: .topLeading)
            }
        } else if model.running { ProgressView("Running locally…") }
        else {
            ContentUnavailableView(model.lastSource == nil ? "Ready to run" : "No output",
                systemImage: "play.rectangle", description: Text("Print text or a two-column table to see it here."))
        }
    }
}
