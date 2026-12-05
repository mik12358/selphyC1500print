import AppKit
import Foundation

/// Printing the sheets from the assistant, through the same path as the Print button of the main
/// window (PrintService): what the validation measures is what the app prints. Sheet by sheet in
/// code order, each one after the printer's Image Optimize setting has been confirmed, the next
/// one only once the previous has come out.
extension ValidationModel {
    /// The first sheet of the plan not printed yet.
    var nextSheetToPrint: PlanItem? {
        data.plan.first { data.printed[$0.code] == nil }
    }

    /// The papers the sheets were printed on, when they are not all the borderless Postcard.
    var unexpectedPapers: [String] {
        Array(Set(data.printed.values.map(\.paper)).subtracting([PrinterSetup.borderlessPostcard])).sorted()
    }

    func startPrintingSheets() {
        guard !printingSheets else { return }
        printTask = Task { await printSheets() }
    }

    func stopPrintingSheets() {
        printTask?.cancel()
    }

    func clearPrinted() {
        data.printed = [:]
    }

    /// For sheets printed another way (from Preview with an earlier version): recorded as printed
    /// on an unknown paper, which the print step then points out.
    func markAllPrintedElsewhere() {
        for item in data.plan where data.printed[item.code] == nil {
            data.printed[item.code] = PrintedSheet(date: Date(), printer: "", paper: Self.printedElsewhere)
        }
    }

    nonisolated static let printedElsewhere = "printed elsewhere"

    /// The exported file of a sheet in the folder written by `exportPrintSet`.
    nonisolated static func sheetFile(code: String, in folder: URL) -> URL? {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return files.first { $0.deletingPathExtension().lastPathComponent == code && ["png", "jpg", "jpeg", "tif", "tiff"].contains($0.pathExtension.lowercased()) }
    }

    private func printSheets() async {
        printingSheets = true
        errorMessage = nil
        message = nil
        defer {
            printingSheets = false
            printStatus = nil
            printTask = nil
        }
        guard data.exportedAt != nil, let parent = Bookmarks.resolve(data.exportFolderBookmark), let path = data.exportFolderName else {
            errorMessage = tr("Export the files to print first (step Files to print).")
            return
        }
        let access = parent.startAccessingSecurityScopedResource()
        defer { if access { parent.stopAccessingSecurityScopedResource() } }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        var first = true
        while !Task.isCancelled, let item = nextSheetToPrint {
            guard let file = Self.sheetFile(code: item.code, in: folder) else {
                errorMessage = trf("%@ is not in the exported folder %@: export the files again.", item.code, folder.lastPathComponent)
                return
            }
            guard confirmSheet(item) else { return }
            let remembered = settings.printChoice
            if first, let problem = await PrintMonitor.problemBeforePrinting(printService.proposedPrinter(remembered: remembered)) {
                let alert = NSAlert()
                alert.messageText = tr("The printer reports a problem")
                alert.informativeText = problem
                alert.addButton(withTitle: tr("Print anyway"))
                alert.addButton(withTitle: tr("Cancel"))
                guard alert.runModal() == .alertFirstButtonReturn else { return }
            }
            // The sheets are made at the size of the borderless Postcard: "fit" prints them dot for dot.
            let outcome = await printService.print(files: [file], fit: .fit, remembered: remembered, showsPanel: first, in: NSApp.keyWindow)
            if let last = outcome.sent.last { settings.printChoice = PrintChoice(printer: last.printer, paper: last.paper) }
            guard case .sent(let sheets) = outcome, let sheet = sheets.first else {
                if case .failed(let error, _) = outcome { errorMessage = error.localizedDescription } else { message = tr("Printing cancelled.") }
                return
            }
            first = false
            printStatus = trf("Printing %@…", item.code)
            let result = await PrintMonitor.follow(sheet) { progress in
                guard case .printing(let explanation) = progress else { return }
                printStatus = explanation.map { trf("Printing %@…", item.code) + " " + $0 } ?? trf("Printing %@…", item.code)
            }
            switch result {
            case .completed:
                markPrinted(item.code, sheet: sheet)
            case .failed(let reason):
                errorMessage = trf("%@ was not printed: %@ Print it again.", item.code, reason)
                return
            case .printing, .unknown:
                if Task.isCancelled { return }
                // The job cannot be followed: the user says whether the sheet came out.
                guard askWhetherPrinted(item.code) else { return }
                markPrinted(item.code, sheet: sheet)
            }
        }
        if nextSheetToPrint == nil { message = tr("All the sheets are printed. Let them rest for at least 24 hours before scanning.") }
    }

    private func markPrinted(_ code: String, sheet: PrintService.SentSheet) {
        data.printed[code] = PrintedSheet(date: Date(), printer: sheet.printer, paper: sheet.paper)
    }

    /// Before every sheet: the Image Optimize setting on the printer.
    private func confirmSheet(_ item: PlanItem) -> Bool {
        let index = (data.plan.firstIndex { $0.code == item.code } ?? 0)
        let previous = index > 0 ? data.plan[index - 1] : nil
        let alert = NSAlert()
        alert.messageText = trf("Sheet %@ (%d of %d)", item.code, index + 1, data.plan.count)
        var text = item.imageOptimizeOn
            ? tr("On the printer set Image Optimize to ON (Setup > Print settings > Image Optimize).")
            : tr("On the printer set Image Optimize to OFF (Setup > Print settings > Image Optimize).")
        if let previous, previous.imageOptimizeOn != item.imageOptimizeOn {
            text += " " + tr("It changes from the previous sheet.")
        }
        alert.informativeText = text
        alert.addButton(withTitle: trf("Print %@", item.code))
        alert.addButton(withTitle: tr("Stop"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private func askWhetherPrinted(_ code: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = trf("Has %@ come out of the printer?", code)
        alert.informativeText = tr("The state of the print job cannot be read from here. Answer when the sheet is out.")
        alert.addButton(withTitle: tr("Yes, printed"))
        alert.addButton(withTitle: tr("No, stop"))
        return alert.runModal() == .alertFirstButtonReturn
    }
}
