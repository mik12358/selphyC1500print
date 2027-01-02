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

    /// The paper the sheets of this session are printed on: the one the user chose to go on with;
    /// else the one every sheet printed so far is on (a sheet printed again matches the others,
    /// also in a session printed with an earlier version); else the borderless Postcard.
    var sessionPaper: String {
        if let accepted = data.acceptedPaper { return accepted }
        let papers = papersUsed
        return papers.count == 1 ? papers[0].paper : PrinterSetup.borderlessPostcard
    }

    /// The session goes on with the Postcard with a border: it must be asked for, or the borderless
    /// one would be proposed again for every sheet.
    var sessionHasBorder: Bool { PrinterSetup.isBorderedPostcard(PrinterSetup.canonicalPaper(sessionPaper)) }

    /// The same for a Card or L paper: the Postcard would be proposed in its place.
    var sessionOtherPaper: String? {
        let paper = PrinterSetup.canonicalPaper(sessionPaper)
        return PrinterSetup.isSELPHYPaper(paper) && !PrinterSetup.isPostcard(paper) ? paper : nil
    }

    /// The known papers of the printed sheets, each with its sheets in code order.
    var papersUsed: [(paper: String, codes: [String])] {
        var byPaper: [String: [String]] = [:]
        for item in data.plan {
            guard let sheet = data.printed[item.code], sheet.paper != Self.printedElsewhere else { continue }
            byPaper[sheet.paper, default: []].append(item.code)
        }
        return byPaper.map { ($0.key, $0.value) }.sorted { $0.codes.count > $1.codes.count || ($0.codes.count == $1.codes.count && $0.paper < $1.paper) }
    }

    /// Sheets on different papers: the comparisons between them would not be fair.
    var hasMixedPapers: Bool { papersUsed.count > 1 }

    /// When the papers are mixed, the sheets that are not on the paper of most sheets (the
    /// borderless Postcard when it is as common as another).
    var sheetsOffTheMainPaper: [String] {
        let papers = papersUsed
        guard papers.count > 1 else { return [] }
        let most = papers[0].codes.count
        let main = papers.first { $0.paper == PrinterSetup.borderlessPostcard && $0.codes.count == most }?.paper ?? papers[0].paper
        return data.plan.map(\.code).filter { code in papers.contains { $0.paper != main && $0.codes.contains(code) } }
    }

    /// For the report: the paper the sheets were printed on, when it is not simply the borderless Postcard.
    var paperForReport: String? {
        let papers = papersUsed
        if papers.count > 1 {
            return "mixed — " + papers.map { "\($0.paper): \($0.codes.joined(separator: ", "))" }.joined(separator: "; ")
        }
        if let only = papers.first, only.paper != PrinterSetup.borderlessPostcard {
            return "\(only.paper) for every sheet (not the borderless Postcard: each sheet slightly reduced; the patches are measured in their centre)"
        }
        return nil
    }

    /// When the last sheet was printed; the prints are scanned 24 hours later.
    var lastPrinted: Date? { data.printed.values.map(\.date).max() }
    var restUntil: Date? {
        guard !data.plan.isEmpty, data.plan.allSatisfy({ data.printed[$0.code] != nil }), let last = lastPrinted else { return nil }
        return last.addingTimeInterval(24 * 60 * 60)
    }

    /// Prints the selected sheets again (they are marked as not printed, then printed in code order).
    func printAgain(_ codes: Set<String>) {
        guard !codes.isEmpty, !isOccupied else { return }
        for code in codes { data.printed[code] = nil }
        if data.printed.isEmpty { data.acceptedPaper = nil }
        reprintSelection = []
        startPrintingSheets()
    }

    func startPrintingSheets() {
        guard !isOccupied else { return }
        printTask = Task { await printSheets() }
    }

    /// Between two sheets it stops at once. While one prints, that sheet still comes out: it is followed, so that it is
    /// not taken for one to print again. Pressed once more: the user says whether it came out.
    func stopPrintingSheets() {
        if let followTask {
            if stopsAfterSheet { followTask.cancel() }
            stopsAfterSheet = true
            return
        }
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
        data.acceptedPaper = nil
        reprintSelection = []
    }

    /// For sheets printed another way (from Preview with an earlier version): recorded as printed
    /// on an unknown paper, which the print step then points out.
    func markAllPrintedElsewhere() {
        for item in data.plan where data.printed[item.code] == nil {
            data.printed[item.code] = PrintedSheet(date: Date(), printer: "", paper: Self.printedElsewhere)
        }
    }

    nonisolated static let printedElsewhere = "printed elsewhere"

    /// The folder written by `exportPrintSet`: by its name in the folder chosen then, which the bookmark finds also
    /// after it was moved or renamed.
    nonisolated static func exportedFolder(_ path: String, in parent: URL) -> URL {
        parent.appendingPathComponent(URL(fileURLWithPath: path).lastPathComponent, isDirectory: true)
    }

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
            followTask = nil
            stopsAfterSheet = false
        }
        guard data.exportedAt != nil, let parent = Bookmarks.resolve(data.exportFolderBookmark), let path = data.exportFolderName else {
            errorMessage = tr("Export the files to print first (step Files to print).")
            return
        }
        let access = parent.startAccessingSecurityScopedResource()
        defer { if access { parent.stopAccessingSecurityScopedResource() } }
        let folder = Self.exportedFolder(path, in: parent)
        var first = true
        // The sheet printed just before in this run: its code goes on its back.
        var justPrinted: String?
        while !Task.isCancelled, !stopsAfterSheet, let item = nextSheetToPrint {
            guard let file = Self.sheetFile(code: item.code, in: folder) else {
                errorMessage = trf("%@ is not in the exported folder %@: export the files again.", item.code, folder.lastPathComponent)
                return
            }
            guard await confirmSheet(item, justPrinted: justPrinted) else { return }
            // The paper of the session (the borderless Postcard unless the user chose to go on with
            // another), whatever paper was used last in the main window.
            let remembered = PrintChoice(printer: settings.printChoice.printer, paper: sessionPaper)
            var problem: String?
            if first {
                // The printer is asked, which takes some seconds: not under "Waiting for the print dialog".
                printStatus = tr("Checking the printer…")
                problem = await PrintMonitor.problemBeforePrinting(printService.proposedPrinter(remembered: remembered),
                                                                   onPostcard: PrinterSetup.isForPostcard(sessionPaper))
                printStatus = nil
                // Stopped meanwhile: nothing is printed.
                if Task.isCancelled { return }
            }
            if let problem {
                let alert = NSAlert()
                alert.messageText = tr("Check the printer before printing")
                alert.informativeText = problem
                alert.addButton(withTitle: tr("Print anyway"))
                alert.addButton(withTitle: tr("Cancel"))
                guard alert.runModal() == .alertFirstButtonReturn else { return }
            }
            // The sheets are made at the size of the Postcard: "fit" prints them dot for dot.
            let outcome = await printService.print(files: [file], fit: .fit, remembered: remembered, showsPanel: first,
                                                   withBorder: sessionHasBorder, keeping: sessionOtherPaper, in: PaperReloadPopUp.windowInUse)
            if let last = outcome.sent.last { settings.printChoice = PrintChoice(printer: last.printer, paper: last.paper) }
            guard case .sent = outcome, let sheet = outcome.printed.first else {
                if case .failed(let error, _) = outcome {
                    errorMessage = error.localizedDescription
                } else {
                    message = outcome.sent.isEmpty ? tr("Printing cancelled.") : PrintService.savedAsPDF
                }
                return
            }
            first = false
            printStatus = trf("Printing %@…", item.code)
            // On its own: stopping the assistant does not stop following the sheet already sent.
            let following = Task {
                await PrintMonitor.follow(sheet) { progress in
                    switch progress {
                    case .connecting: printStatus = trf("Connecting to the printer… (%@)", item.code)
                    case .printing(let explanation):
                        printStatus = explanation.map { trf("Printing %@…", item.code) + " " + $0 } ?? trf("Printing %@…", item.code)
                    case .completed, .failed, .unconfirmed, .unknown: break
                    }
                }
            }
            followTask = following
            let result = await following.value
            followTask = nil
            switch result {
            case .completed:
                markPrinted(item.code, sheet: sheet)
                switch checkPaper(of: item.code, sheet: sheet) {
                case .fine: justPrinted = item.code
                case .stop: return
                case .printAgain:
                    // The sheet again, with the print dialog to choose the borderless Postcard.
                    data.printed[item.code] = nil
                    first = true
                    continue
                }
            case .failed(let reason):
                errorMessage = trf("%@ was not printed: %@ Print it again.", item.code, reason)
                return
            case .connecting, .printing, .unconfirmed, .unknown:
                // The job cannot be followed: the user says whether the sheet came out.
                guard askWhetherPrinted(item.code) else { return }
                markPrinted(item.code, sheet: sheet)
                justPrinted = item.code
            }
        }
        if nextSheetToPrint == nil, let last = lastCodePrinted, let rest = restUntil {
            message = trf("All the sheets are printed. Write %@ on the back of the last one (the code only), and let them rest until %@ before scanning (24 hours).",
                          last, rest.localized(date: .abbreviated, time: .shortened))
        }
    }

    /// The sheet printed most recently.
    private var lastCodePrinted: String? {
        data.printed.max { $0.value.date < $1.value.date }?.key
    }

    private enum PaperCheck { case fine, stop, printAgain }

    /// After a sheet has come out: all the sheets must be on one paper, by default the borderless Postcard.
    private func checkPaper(of code: String, sheet: PrintService.SentSheet) -> PaperCheck {
        let earlier = Set(data.printed.filter { $0.key != code && $0.value.paper != Self.printedElsewhere }.map(\.value.paper))
        if let other = earlier.first(where: { $0 != sheet.paper }) {
            errorMessage = trf("%@ came out on “%@”, but the sheets printed before are on “%@”. Printing stopped: every sheet must be on the same paper. Select the sheets on the other paper below and print them again.",
                               code, PrinterSetup.paperTitle(sheet.paper), PrinterSetup.paperTitle(other))
            reprintSelection = Set(sheetsOffTheMainPaper)
            return .stop
        }
        guard sheet.paper != sessionPaper else { return .fine }
        let title = PrinterSetup.paperTitle(sheet.paper)
        let alert = NSAlert()
        alert.messageText = trf("%@ came out on “%@”", code, title)
        alert.informativeText = tr("The test is designed for the borderless Postcard. On another paper each sheet is only slightly reduced and the patches are measured in their centre, so the measurements are not affected as long as every sheet is printed on the same paper: what matters is not to mix papers. The report notes the paper.")
        alert.addButton(withTitle: trf("Go on with “%@”", title))
        alert.addButton(withTitle: tr("Print it again on the borderless Postcard"))
        alert.addButton(withTitle: tr("Stop"))
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            data.acceptedPaper = sheet.paper
            return .fine
        case .alertSecondButtonReturn:
            data.acceptedPaper = nil
            return .printAgain
        default:
            return .stop
        }
    }

    /// A sheet that came out just now: a scan there was under its code is of the sheet printed before.
    func markPrinted(_ code: String, sheet: PrintService.SentSheet) {
        data.scans[code] = nil
        alignmentImages[code] = nil
        data.printed[code] = PrintedSheet(date: Date(), printer: sheet.printer, paper: sheet.paper)
        sheetPrinted?(max(1, sheet.copies))
    }

    /// Before every sheet: the Image Optimize setting on the printer, in a sheet of the window.
    private func confirmSheet(_ item: PlanItem, justPrinted: String?) async -> Bool {
        let index = data.plan.firstIndex { $0.code == item.code } ?? 0
        let previous = index > 0 ? data.plan[index - 1] : nil
        answerSheetPrompt(print: false)
        sheetPrompt = SheetPrompt(code: item.code, position: index + 1, count: data.plan.count,
                                  imageOptimizeOn: item.imageOptimizeOn,
                                  changes: previous.map { $0.imageOptimizeOn != item.imageOptimizeOn } ?? false,
                                  firstOfSession: data.printed.isEmpty, justPrinted: justPrinted)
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
    /// No sheet of the session is printed yet: the printer and the pack are checked first.
    var firstOfSession = false
    /// The sheet that has just come out, whose code is to be written on its back.
    var justPrinted: String?

    var id: String { code }
}
