import AppKit
import SwiftUI

/// Window > Print Queue and History: the sheets waiting to be printed, the sheets printed (to
/// print again exactly as they were), and what is left in the printer.
struct PrintQueueView: View {
    static let windowID = "print-queue"

    @Environment(AppSettings.self) private var settings
    @Environment(PaperReload.self) private var paperReload: PaperReload?
    let model: PrintQueueModel
    @State private var confirmingClear = false

    private var store: PrintRecordStore { model.store }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: Design.l) {
                    SuppliesSection(model: model)
                    queueSection
                    historySection
                }
                .padding(Design.l)
            }
            if let paperReload, paperReload.isAsking {
                PaperReloadBanner(reload: paperReload, store: store)
                    .padding(.horizontal, Design.l)
                    .padding(.vertical, Design.s)
            }
            Divider()
            StatusLine(text: statusText, kind: statusKind)
                .padding(.horizontal, Design.l)
                .padding(.vertical, Design.s)
        }
        .frame(minWidth: 640, minHeight: 480)
        .background(settings.theme.palette.windowBackground)
        .themed(settings.theme)
        .modifier(PaperReloadWatch(reader: model.printerSettings))
        .task { await model.refreshPrinterSupplies(settings: settings) }
        .confirmationDialog(tr("Clear the history?"), isPresented: $confirmingClear) {
            Button(tr("Clear the history"), role: .destructive) { store.clearHistory() }
        } message: {
            Text(tr("The printed sheets kept for printing again are deleted, and the checks with the scanner with all their measurements. The queue, the originals and the saved copies are not touched."))
        }
    }

    /// The latest message, and any problem with the stored queue and history next to it (it
    /// stays until the problem is gone, also after other messages).
    private var statusText: String {
        let parts = [model.status, store.storageWarning].compactMap { $0 }
        return parts.isEmpty ? defaultStatus : parts.joined(separator: " ")
    }

    private var statusKind: MessageKind {
        if model.isPrinting { return .progress }
        let kind = model.status != nil ? model.statusKind : .info
        return store.storageWarning != nil && (kind == .info || kind == .success) ? .warning : kind
    }

    private var defaultStatus: String {
        store.queue.isEmpty
            ? tr("To queue sheets, generate the corrected copies in the main window and choose File > Add to Print Queue.")
            : trn(store.queue.count, one: "1 sheet waiting.", other: "%d sheets waiting.")
    }

    // MARK: Queue

    private var queueSection: some View {
        VStack(alignment: .leading, spacing: Design.s) {
            HStack {
                SectionTitle(text: tr("Waiting to be printed"))
                Spacer()
                Button {
                    Task { await model.printQueue(settings: settings, in: NSApp.keyWindow) }
                } label: {
                    Label(trn(store.queue.count, one: "Print 1 sheet…", other: "Print %d sheets…"), systemImage: "printer")
                }
                .buttonStyle(.borderedProminent)
                .disabled(store.queue.isEmpty || model.isPrinting)
            }
            if store.queue.isEmpty {
                Text(tr("No sheet is waiting. Sheets in the queue stay as they were made, also after the temporary copies are removed."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                let queue = store.queue
                ForEach(Array(queue.enumerated()), id: \.element.id) { index, record in
                    RecordRow(record: record, sheetURL: store.sheetURL(record.id)) {
                        Button { store.move(record.id, by: -1) } label: { Image(systemName: "chevron.up") }
                            .help(tr("Move up"))
                            .disabled(index == 0 || model.isPrinting)
                        Button { store.move(record.id, by: 1) } label: { Image(systemName: "chevron.down") }
                            .help(tr("Move down"))
                            .disabled(index == queue.count - 1 || model.isPrinting)
                        Button {
                            Task { await model.printQueue([record.id], settings: settings, in: NSApp.keyWindow) }
                        } label: { Image(systemName: "printer") }
                            .help(tr("Print this sheet now"))
                            .disabled(model.isPrinting)
                        Button { store.remove([record.id]) } label: { Image(systemName: "trash") }
                            .help(tr("Remove from the queue"))
                            // Not while the queue prints: a sheet sent would leave the history.
                            .disabled(model.isPrinting)
                    }
                }
            }
        }
    }

    // MARK: History

    private var historySection: some View {
        // Sorted once per drawing.
        let history = store.history
        return VStack(alignment: .leading, spacing: Design.s) {
            HStack {
                SectionTitle(text: tr("Printed"))
                Spacer()
                Button(tr("Clear the history…")) { confirmingClear = true }
                    .disabled(history.isEmpty || model.isPrinting)
            }
            if history.isEmpty {
                Text(tr("No sheet printed yet. The sheets you print are listed here with their settings, to print them again exactly as they were."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(history) { record in
                    RecordRow(record: record, sheetURL: record.hasSheet ? store.sheetURL(record.id) : nil) {
                        Button {
                            Task { await model.printAgain(record.id, settings: settings, in: NSApp.keyWindow) }
                        } label: { Label(tr("Print again…"), systemImage: "arrow.clockwise") }
                            .labelStyle(.titleAndIcon)
                            .disabled(!record.hasSheet || model.isPrinting)
                            .help(record.hasSheet ? tr("Prints the same sheet again, exactly as it was") : tr("This sheet is no longer kept: only the most recent ones can be printed again."))
                        Button { model.queueAgain(record.id) } label: { Image(systemName: "text.badge.plus") }
                            .help(tr("Add to the queue again"))
                            .disabled(!record.hasSheet)
                        Button { store.remove([record.id]) } label: { Image(systemName: "trash") }
                            .help(tr("Remove from the history"))
                            // Not while it prints again: its new line is made from this one.
                            .disabled(model.isPrinting)
                    }
                }
                Text(trn(store.keptSheets, one: "Only the most recent sheet is kept for printing again; older ones stay listed.",
                         other: "The %d most recent sheets are kept for printing again; older ones stay listed."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}

/// One sheet: its picture, its photos, the settings and where it stands.
private struct RecordRow<Actions: View>: View {
    let record: PrintRecord
    let sheetURL: URL?
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        Card(padding: Design.s) {
            HStack(alignment: .center, spacing: Design.m) {
                SheetThumbnail(url: sheetURL)
                VStack(alignment: .leading, spacing: Design.xxs) {
                    HStack(spacing: Design.s) {
                        Text(record.title).font(.headline).lineLimit(1)
                        StateBadge(record: record)
                    }
                    if record.photos.count > 1 {
                        Text(record.photos.joined(separator: ", "))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                    Text(record.settingsSummary + (record.profile.isEmpty ? "" : " · " + record.profile))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    Text(placeLine)
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    if record.state == .queued, PhotoEdits.shared.changed(sinceQueued: record.id) {
                        Text(tr("The photo was adjusted again after it joined the queue: the sheet prints as it was."))
                            .font(.caption).foregroundStyle(.orange).lineLimit(2)
                    }
                    if let problem = record.problem {
                        Text(problem).font(.caption).foregroundStyle(record.state == .failed ? .red : .orange).lineLimit(2)
                    }
                }
                Spacer(minLength: Design.s)
                HStack(spacing: Design.xs) { actions() }
                    .buttonStyle(.borderless)
            }
        }
    }

    private var placeLine: String {
        let paper = PrinterSetup.paperTitle(record.paper)
        let when = record.date.localized(date: .abbreviated, time: .shortened)
        let printer = record.printer.isEmpty ? tr("printer not chosen") : record.printer
        return record.state == .queued
            ? trf("Made for %@, %@ · added %@", printer, paper, when)
            : trf("%@, %@ · %@", printer, paper, when)
    }
}

private struct StateBadge: View {
    let record: PrintRecord

    private var text: String {
        switch record.state {
        case .queued: tr("Waiting")
        case .sent: tr("Sent")
        case .printed: tr("Printed")
        case .failed: tr("Not printed")
        }
    }

    private var color: Color {
        switch record.state {
        case .queued: .secondary
        case .sent: .orange
        case .printed: .green
        case .failed: .red
        }
    }

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .padding(.horizontal, Design.xs + 2)
            .padding(.vertical, 1)
            .foregroundStyle(color)
            .overlay(Capsule().strokeBorder(color.opacity(0.6), lineWidth: 1))
    }
}

/// The stored sheet, whole (portrait, as it prints), or a placeholder when it is no longer kept.
private struct SheetThumbnail: View {
    let url: URL?
    @State private var image: CGImage?

    var body: some View {
        ZStack {
            if let image {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.medium)
                    .aspectRatio(contentMode: .fit)
                    .shadow(color: .black.opacity(0.25), radius: 1, y: 0.5)
            } else {
                RoundedRectangle(cornerRadius: 3).fill(.quaternary)
                Image(systemName: url == nil ? "photo.badge.exclamationmark" : "photo")
                    .foregroundStyle(.secondary)
            }
        }
        .frame(width: 44, height: 64)
        .task(id: url) {
            guard let url else { image = nil; return }
            image = await Task.detached(priority: .utility) {
                ThumbnailCache.shared.thumbnail(url: url, maxPixel: 192)
            }.value
        }
        .accessibilityHidden(true)
    }
}

/// The ink and paper left, as counted by the app and as reported by the printer.
private struct SuppliesSection: View {
    @Environment(PaperReload.self) private var paperReload: PaperReload?
    let model: PrintQueueModel

    private var store: PrintRecordStore { model.store }
    private var supplies: Supplies { store.supplies }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.s) {
            SectionTitle(text: tr("Ink and paper left"))
            Card(padding: Design.m) {
                VStack(alignment: .leading, spacing: Design.s) {
                    inkRow
                    paperRow
                    HStack {
                        Text(countLine).font(.callout)
                        Spacer()
                        Button(tr("Reset the count")) { store.updateSupplies { $0.resetCount() } }
                    }
                    Divider()
                    Text(printerLine).font(.caption).foregroundStyle(.secondary)
                    Text(tr("Every sheet the app sends counts as one print and one sheet of paper, given back if it does not print. Prints from other apps or from the printer itself are not counted."))
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    private var inkRow: some View {
        HStack {
            Label(inkLine, systemImage: "drop.halffull")
                .foregroundStyle(supplies.inkLeft == 0 ? Color.red : Color.primary)
            Spacer()
            if let left = supplies.inkLeft, let capacity = supplies.inkCapacity {
                Stepper(tr("Correct"), value: Binding(get: { left }, set: { value in store.updateSupplies { $0.correctInk(to: value) } }),
                        in: 0...capacity)
                    .labelsHidden()
                    .help(tr("Correct the count of prints left"))
            }
            Menu(tr("New ink cassette")) {
                Button(tr("36 prints (KP-36IP, KP-108IN)")) { store.loadInk(prints: 36) }
                Button(tr("54 prints (RP-54, RP-108)")) { store.loadInk(prints: 54) }
                Button(tr("18 prints (Card-size label sets)")) { store.loadInk(prints: 18) }
                Divider()
                Button(tr("Do not count the ink")) { store.updateSupplies { $0.correctInk(to: nil) } }
            }
            .fixedSize()
        }
    }

    private var paperRow: some View {
        HStack {
            Label(paperLine, systemImage: "doc.on.doc")
                .foregroundStyle(supplies.paperLeft == 0 ? Color.red : Color.primary)
            Spacer()
            if let left = supplies.paperLeft {
                Stepper(tr("Correct"), value: Binding(get: { left }, set: { value in store.updateSupplies { $0.correctPaper(to: value) } }),
                        in: 0...Supplies.paperCassetteCapacity)
                    .labelsHidden()
                    .help(tr("Correct the count of sheets left"))
            }
            Menu(tr("Paper loaded")) {
                ForEach([Supplies.paperCassetteCapacity, 10, 5], id: \.self) { sheets in
                    Button(trn(sheets, one: "1 sheet", other: "%d sheets")) {
                        store.loadPaper(sheets: sheets)
                        paperReload?.dismiss()
                    }
                }
                Divider()
                Button(tr("Do not count the paper")) {
                    store.updateSupplies { $0.correctPaper(to: nil) }
                    paperReload?.dismiss()
                }
            }
            .fixedSize()
        }
    }

    private var inkLine: String {
        guard let left = supplies.inkLeft else { return tr("Ink cassette: not counted (choose New ink cassette when you load one)") }
        return trf("Ink cassette: %d of %d prints left", left, supplies.inkCapacity ?? left)
    }

    private var paperLine: String {
        guard let left = supplies.paperLeft else { return tr("Paper cassette: not counted (choose Paper loaded when you fill it)") }
        return trn(left, one: "Paper cassette: 1 sheet left", other: "Paper cassette: %d sheets left")
    }

    private var countLine: String {
        let count = supplies.printedSinceReset
        guard let date = supplies.resetDate else {
            return trn(count, one: "1 sheet sent from this app.", other: "%d sheets sent from this app.")
        }
        return trn(count, one: "1 sheet sent since %@.", other: "%d sheets sent since %@.", date.localized(date: .abbreviated, time: .omitted))
    }

    private var printerLine: String {
        guard let reported = model.printerSupplies else {
            return tr("What the printer itself reports cannot be read at the moment.")
        }
        guard !reported.markers.isEmpty else {
            return trf("%@ reports no ink or paper levels over AirPrint.", reported.printer)
        }
        let parts = reported.markers.map { marker in
            if let level = marker.level { return trf("%@ %d%%", marker.name, level) }
            return marker.someLeft ? trf("%@: some left", marker.name) : trf("%@: level not reported", marker.name)
        }
        return trf("%@ reports: %@", reported.printer, parts.joined(separator: ", "))
    }
}
