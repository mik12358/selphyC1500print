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

    /// The sheets printed on a known paper other than the borderless Postcard, in code order.
    var sheetsOnOtherPaper: [(code: String, paper: String)] {
        data.plan.compactMap { item in
            guard let sheet = data.printed[item.code], sheet.paper != PrinterSetup.borderlessPostcard,
                  sheet.paper != Self.printedElsewhere else { return nil }
            return (item.code, sheet.paper)
        }
    }

    /// Marks the sheets printed on another paper as not printed, to print them again.
    func reprintSheetsOnOtherPaper() {
        for sheet in sheetsOnOtherPaper { data.printed[sheet.code] = nil }
    }

    func startPrintingSheets() {
        guard !printingSheets else { return }
        printTask = Task { await printSheets() }
    }

    func stopPrintingSheets() {
        printTask?.cancel()
        answerSheetPrompt(print: false)
    }

    /// The answer to the sheet prompt: print the sheet, or stop.
    func answerSheetPrompt(print: Bool) {
        let answer = sheetPromptAnswer
        sheetPromptAnswer = nil
        sheetPrompt = nil
        answer?.resume(returning: print)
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
            guard await confirmSheet(item) else { return }
            // The test needs the borderless Postcard: proposed whatever paper was used last.
            let remembered = PrintChoice(printer: settings.printChoice.printer, paper: PrinterSetup.borderlessPostcard)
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
                if sheet.paper != PrinterSetup.borderlessPostcard {
                    // Every following sheet would use the same paper: stop at once.
                    errorMessage = trf("%@ was printed on “%@”, not on the borderless Postcard. Printing stopped: print it again choosing “Postcard (borderless)” in the print dialog.",
                                       item.code, PrinterSetup.paperTitle(sheet.paper))
                    return
                }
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

    /// Before every sheet: the Image Optimize setting on the printer, in a sheet of the window.
    private func confirmSheet(_ item: PlanItem) async -> Bool {
        let index = data.plan.firstIndex { $0.code == item.code } ?? 0
        let previous = index > 0 ? data.plan[index - 1] : nil
        answerSheetPrompt(print: false)
        sheetPrompt = SheetPrompt(code: item.code, position: index + 1, count: data.plan.count,
                                  imageOptimizeOn: item.imageOptimizeOn,
                                  changes: previous.map { $0.imageOptimizeOn != item.imageOptimizeOn } ?? false)
        return await withCheckedContinuation { sheetPromptAnswer = $0 }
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

/// What the printer needs before a sheet of the assistant is printed.
struct SheetPrompt: Identifiable, Equatable {
    var code: String
    var position: Int
    var count: Int
    var imageOptimizeOn: Bool
    /// Whether the setting differs from the previous sheet's.
    var changes: Bool

    var id: String { code }
}
