import SwiftUI

/// How many times each version was downloaded: compared between two days, or drawn.
struct DownloadsView: View {
    let downloads: Downloads
    @AppStorage("downloadsShow") private var show = "table"
    /// Nil follows the newest day and the one before it.
    @State private var chosenBefore: Date?
    @State private var chosenAfter: Date?
    @State private var order = [KeyPathComparator(\VersionRow.released, order: .reverse)]

    private struct DayRow: Identifiable {
        let reading: Reading
        let previous: Reading?
        var id: Date { reading.date }
    }

    var body: some View {
        let days = downloads.history.days
        let after = days.first { $0.date == chosenAfter } ?? days.last
        let before = days.first { $0.date == chosenBefore } ?? days.last { $0.date < after?.date ?? .distantPast } ?? days.first
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button("Leggi adesso", systemImage: "arrow.clockwise") { Task { await downloads.read() } }
                    .disabled(downloads.isReading)
                if downloads.isReading { ProgressView().controlSize(.small) }
                if let last = downloads.history.readings.last {
                    Text("Ultima lettura: \(moment(last.date))").foregroundStyle(.secondary)
                }
                Spacer()
                Picker("Mostra", selection: $show) {
                    Text("Confronto").tag("table")
                    Text("Per versione").tag("versions")
                    Text("Nel tempo").tag("time")
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                Spacer()
                Button("Esporta CSV…") { downloads.export() }.disabled(days.isEmpty)
            }
            if let problem = downloads.problem {
                Label(problem, systemImage: "exclamationmark.triangle").foregroundStyle(.orange).textSelection(.enabled)
            }
            if show != "table", !days.isEmpty {
                DownloadCharts(kind: show == "time" ? .time : .versions, history: downloads.history)
            } else if let before, let after {
                HStack {
                    dayPicker("Confronta", days, before) { chosenBefore = $0 }
                    dayPicker("con", days, after) { chosenAfter = $0 }
                    Spacer()
                    Text("\(before.total) → \(after.total) download, \(signed(after.total - before.total))").bold().monospacedDigit()
                }
                HStack(alignment: .top, spacing: 16) {
                    versions(downloads.history.compare(before, after).sorted(using: order), before, after)
                    dayTable(days).frame(width: 290)
                }
            } else {
                ContentUnavailableView("Nessuna lettura", systemImage: "arrow.down.circle")
            }
            if show == "time" {
                Text("Una linea per versione, con i download totali a ogni lettura. Passa il puntatore sul grafico per leggere i numeri di un giorno nell'elenco. I colori si ripetono ogni otto versioni con un simbolo diverso; il tratteggio è l'app per macOS 14-26.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text("Conta gli zip dell'app, non i file .sha256. Sono download, non persone. Le letture si salvano quando apri l'app e ogni sei ore finché resta aperta; per ogni giorno vale l'ultima.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding()
    }

    private func dayPicker(_ title: String, _ days: [Reading], _ selected: Reading, choose: @escaping @MainActor @Sendable (Date) -> Void) -> some View {
        Picker(title, selection: Binding(get: { selected.date }, set: { choose($0) })) {
            ForEach(days.reversed(), id: \.date) { Text(moment($0.date)).tag($0.date) }
        }
        .fixedSize()
    }

    private func versions(_ rows: [VersionRow], _ before: Reading, _ after: Reading) -> some View {
        Table(rows, sortOrder: $order) {
            TableColumn("Versione", value: \.released) { Text($0.name) }.width(min: 150)
            TableColumn("Uscita", value: \.released) { Text(day($0.released)).foregroundStyle(.secondary) }.width(90)
            TableColumn(day(before.date), value: \.beforeKey) { number($0.before.map(String.init)) }.width(90)
            TableColumn(day(after.date), value: \.afterKey) { number($0.after.map(String.init)) }.width(90)
            TableColumn("Differenza", value: \.differenceKey) { row in
                number(row.difference.map(signed)).bold((row.difference ?? 0) != 0)
            }.width(80)
        }
    }

    private func dayTable(_ days: [Reading]) -> some View {
        let rows = days.indices.reversed().map { DayRow(reading: days[$0], previous: $0 > 0 ? days[$0 - 1] : nil) }
        return Table(rows) {
            TableColumn("Giorno") { Text(moment($0.reading.date)) }
            TableColumn("Totale") { number(String($0.reading.total)) }.width(50)
            TableColumn("In più") { row in
                number(row.previous.map { signed(row.reading.total - $0.total) })
                    .help(row.previous.map { "Dalla lettura del \(moment($0.date))" } ?? "Prima lettura")
            }.width(50)
        }
    }

    private func number(_ text: String?) -> Text { Text(text ?? "–").monospacedDigit() }
    private func signed(_ value: Int) -> String { value > 0 ? "+\(value)" : String(value) }
    private func day(_ date: Date) -> String { Self.day(date) }
    private func moment(_ date: Date) -> String { Self.moment(date) }
    static func day(_ date: Date) -> String {
        date.formatted(.dateTime.day().month(.abbreviated).year(.twoDigits).locale(Locale(identifier: "it_IT")))
    }
    static func moment(_ date: Date) -> String {
        "\(day(date)), \(date.formatted(.dateTime.hour().minute().locale(Locale(identifier: "it_IT"))))"
    }
}
