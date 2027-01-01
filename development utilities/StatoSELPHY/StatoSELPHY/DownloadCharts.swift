import AppKit
import Charts
import SwiftUI

/// The downloads drawn: one bar for each version, or one line for each version over time. The list beside
/// the chart is its legend, chooses what is drawn and shows the numbers of the day under the pointer.
struct DownloadCharts: View {
    enum Kind { case versions, time }

    let kind: Kind
    let history: DownloadHistory
    /// The choices that differ from the default, as "+tag" and "-tag": a version that comes out later appears by itself.
    @AppStorage("plottedVersions") private var choices = ""
    @State private var hovered: Date?

    var body: some View {
        let days = history.days
        let all = VersionSeries.all(in: history, days: days)
        let chosen = Set(choices.split(separator: " ").map(String.init))
        let shown = all.filter { isShown($0, chosen) }
        let day = (kind == .time ? days.first { $0.date == hovered } : nil) ?? days.last
        HStack(alignment: .top, spacing: 16) {
            Group {
                if shown.isEmpty {
                    ContentUnavailableView("Nessuna versione scelta", systemImage: "checklist",
                                           description: Text("Scegli nell'elenco a destra quali versioni disegnare."))
                } else if kind == .versions {
                    VersionBars(series: shown, day: day)
                } else {
                    TimeLines(series: shown, days: days, hovered: $hovered)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            list(all, chosen, day).frame(width: 290)
        }
    }

    private func list(_ all: [VersionSeries], _ chosen: Set<String>, _ day: Reading?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("Versioni").bold()
                Spacer()
                if let day { Text(DownloadsView.moment(day.date)).foregroundStyle(.secondary).monospacedDigit() }
            }
            HStack {
                Button("Dalla 1.3") { choices = "" }.help("Le versioni dalla 1.3.0 in poi")
                Button("Tutte") { choose(all, true) }
                Button("Nessuna") { choose(all, false) }
            }
            .controlSize(.small)
            List(all) { version in
                Toggle(isOn: Binding(get: { isShown(version, chosen) }, set: { set(version, $0) })) {
                    HStack(spacing: 6) {
                        LineKey(version: version, isLine: kind == .time)
                        Text(version.name).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(day.flatMap { history.count(version.tag, in: $0) }.map(String.init) ?? "–")
                            .monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.checkbox)
            }
        }
    }

    private func isShown(_ version: VersionSeries, _ chosen: Set<String>) -> Bool {
        version.isDefault ? !chosen.contains("-" + version.tag) : chosen.contains("+" + version.tag)
    }

    private func set(_ version: VersionSeries, _ on: Bool) {
        var chosen = Set(choices.split(separator: " ").map(String.init))
        chosen.subtract(["+" + version.tag, "-" + version.tag])
        if on != version.isDefault { chosen.insert((on ? "+" : "-") + version.tag) }
        choices = chosen.sorted().joined(separator: " ")
    }

    private func choose(_ all: [VersionSeries], _ on: Bool) {
        choices = all.filter { $0.isDefault != on }.map { (on ? "+" : "-") + $0.tag }.joined(separator: " ")
    }
}

/// A version as it is drawn. Its look depends only on the version, never on which others are shown.
struct VersionSeries: Identifiable {
    struct Point: Identifiable {
        let date: Date
        let count: Int
        var id: Date { date }
    }

    let tag: String
    /// The eight colours that stay apart for colour-blind readers too come round again every eight versions:
    /// the symbol then changes. The app for macOS 14-26 has the colour of its version and a dashed line.
    let colour: Color
    let symbol: BasicChartSymbolShape
    let isOlderMac: Bool
    /// From 1.3.0 on.
    let isDefault: Bool
    let points: [Point]

    var id: String { tag }
    var name: String { VersionRow.name(tag) }
    var stroke: StrokeStyle { StrokeStyle(lineWidth: 2, lineCap: .butt, lineJoin: .round, dash: isOlderMac ? [5, 3] : []) }

    /// Newest first.
    static func all(in history: DownloadHistory, days: [Reading]) -> [VersionSeries] {
        func version(_ tag: String) -> String { tag.replacing("_macos14-26", with: "") }
        let releases = history.releases.sorted { $0.value < $1.value }
        var places: [String: Int] = [:]
        for (tag, _) in releases where places[version(tag)] == nil { places[version(tag)] = places.count }
        return releases.reversed().map { tag, released in
            // Counted from 1.3.0, the first one shown by default; the older ones have negative places.
            let place = (places[version(tag)] ?? 0) - (places["v1.3.0"] ?? 0)
            let round = Int((Double(place) / Double(colours.count)).rounded(.down))
            var points = days.compactMap { day in day.counts[tag].map { Point(date: day.date, count: $0) } }
            // A version that came out after the first reading starts from zero at that moment. For the older
            // ones nobody knows what happened before the first reading, so nothing is drawn.
            if let first = days.first, released > first.date, !points.isEmpty { points.insert(Point(date: released, count: 0), at: 0) }
            return VersionSeries(
                tag: tag, colour: colours[place - round * colours.count],
                symbol: symbols[((round % symbols.count) + symbols.count) % symbols.count], isOlderMac: tag != version(tag),
                isDefault: version(tag).compare("v1.3.0", options: .numeric) != .orderedAscending, points: points)
        }
    }

    private static let symbols: [BasicChartSymbolShape] = [.circle, .square, .triangle, .diamond, .pentagon, .cross]
    /// In this order neighbours stay distinct, in light and in dark.
    private static let colours: [Color] = [
        (0x257de0, 0x338ced), (0xf47230, 0xe76624), (0x00b894, 0x00a888), (0xf2a600, 0xd28e05),
        (0xee7fac, 0xe24d8b), (0x008a17, 0x0aac23), (0x6a4ce2, 0x9887ef), (0xec4647, 0xeb6263),
    ].map { light, dark in
        Color(nsColor: NSColor(name: nil) { $0.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua ? rgb(dark) : rgb(light) })
    }

    private static func rgb(_ hex: Int) -> NSColor {
        NSColor(srgbRed: CGFloat(hex >> 16 & 255) / 255, green: CGFloat(hex >> 8 & 255) / 255, blue: CGFloat(hex & 255) / 255, alpha: 1)
    }
}

private struct LineKey: View {
    let version: VersionSeries
    let isLine: Bool

    var body: some View {
        ZStack {
            if isLine {
                Path { $0.move(to: CGPoint(x: 0, y: 5)); $0.addLine(to: CGPoint(x: 26, y: 5)) }
                    .stroke(version.colour, style: version.stroke)
                version.symbol.fill(version.colour).frame(width: 8, height: 8)
            } else {
                RoundedRectangle(cornerRadius: 2).fill(version.colour).frame(width: 10, height: 10)
            }
        }
        .frame(width: isLine ? 26 : 10, height: 10)
        .accessibilityHidden(true)
    }
}

/// Total downloads of each version in the newest reading.
private struct VersionBars: View {
    let series: [VersionSeries]
    let day: Reading?

    var body: some View {
        let most = max(1, series.compactMap { day?.counts[$0.tag] }.max() ?? 0)
        ScrollView {
            // Every bar carries its number, so there is no axis to read.
            Grid(alignment: .leading, horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(series) { version in
                    let count = day?.counts[version.tag]
                    GridRow {
                        Text(version.name).gridColumnAlignment(.trailing).fixedSize()
                        GeometryReader { space in
                            // 40 points are kept for the number of the longest bar.
                            let width = max(0, space.size.width - 40) * CGFloat(count ?? 0) / CGFloat(most)
                            HStack(spacing: 6) {
                                UnevenRoundedRectangle(bottomTrailingRadius: 4, topTrailingRadius: 4)
                                    .fill(version.colour).frame(width: width, height: 14)
                                Text(count.map(String.init) ?? "–").monospacedDigit().fixedSize()
                            }
                            .frame(maxHeight: .infinity)
                        }
                        .frame(height: 16)
                    }
                    .accessibilityElement(children: .combine)
                }
            }
            .padding(.trailing, 12)
        }
    }
}

/// Downloads so far at each day's reading.
private struct TimeLines: View {
    let series: [VersionSeries]
    let days: [Reading]
    @Binding var hovered: Date?

    var body: some View {
        let labelled = endLabels
        // Past some weeks the symbols would hide the lines: only the last one stays.
        let hasAllSymbols = days.count <= 31
        Chart {
            if let hovered {
                RuleMark(x: .value("Giorno", hovered)).foregroundStyle(Color.secondary).lineStyle(StrokeStyle(lineWidth: 1))
            }
            ForEach(series) { version in
                ForEach(version.points) { point in
                    LineMark(x: .value("Giorno", point.date), y: .value("Download", point.count), series: .value("Versione", version.tag))
                        .foregroundStyle(version.colour)
                        .lineStyle(version.stroke)
                }
            }
            ForEach(series) { version in
                ForEach(hasAllSymbols ? version.points : version.points.suffix(1)) { point in
                    PointMark(x: .value("Giorno", point.date), y: .value("Download", point.count))
                        .foregroundStyle(version.colour)
                        .symbol(version.symbol)
                        .symbolSize(50)
                        .annotation(position: .trailing, spacing: 4) {
                            if point.date == version.points.last?.date, labelled.contains(version.tag) {
                                Text(version.name).font(.caption)
                            }
                        }
                }
            }
        }
        .chartLegend(.hidden)
        .chartXScale(range: .plotDimension(startPadding: 8, endPadding: 48))
        .chartYScale(domain: .automatic(includesZero: true))
        .chartXAxis {
            AxisMarks(values: .stride(by: .day, count: dayStep)) {
                AxisGridLine()
                AxisValueLabel(format: .dateTime.day().month(.abbreviated).locale(Locale(identifier: "it_IT")))
            }
        }
        .chartYAxis { AxisMarks(position: .leading) }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Rectangle().fill(.clear).contentShape(.rect)
                    .onContinuousHover { phase in
                        guard case .active(let place) = phase, let frame = proxy.plotFrame,
                              let date = proxy.value(atX: place.x - geometry[frame].minX, as: Date.self) else { hovered = nil; return }
                        hovered = days.min { abs($0.date.timeIntervalSince(date)) < abs($1.date.timeIntervalSince(date)) }?.date
                    }
            }
        }
    }

    private var dayStep: Int {
        guard let first = days.first, let last = days.last else { return 1 }
        return max(1, Int((last.date.timeIntervalSince(first.date) / 86_400 / 7).rounded(.up)))
    }

    /// The versions named at the end of their line: only those with room around it, from the top down. The list names them all.
    private var endLabels: Set<String> {
        let ends = series.compactMap { version in
            version.points.last.flatMap { $0.date == days.last?.date && !version.isOlderMac ? (tag: version.tag, count: $0.count) : nil }
        }
        let gap = max(1, (ends.map(\.count).max() ?? 0) / 14)
        var result: Set<String> = []
        var lowest = Int.max
        for end in ends.sorted(by: { $0.count > $1.count }) where lowest - end.count >= gap {
            result.insert(end.tag)
            lowest = end.count
        }
        return result
    }
}
