import AppKit
import ApplicationServices
import UniformTypeIdentifiers
import ImageIO
import XCTest
@testable import SELPHYCP1500Print

@MainActor
final class PrintServiceTests: XCTestCase {
    private let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

    // MARK: Layout

    func testFitKeepsTheWholeImageAndCentresIt() {
        let sheet = CGRect(x: 0, y: 0, width: 283, height: 420)             // Postcard, portrait
        let rect = PrintLayout.imageRect(imageSize: CGSize(width: 3000, height: 2000), in: sheet, fit: .fit)
        XCTAssertEqual(rect.width, 283, accuracy: 0.01)
        XCTAssertEqual(rect.height, 283 * 2000 / 3000, accuracy: 0.01)
        XCTAssertEqual(rect.midX, sheet.midX, accuracy: 0.01)
        XCTAssertEqual(rect.midY, sheet.midY, accuracy: 0.01)
        XCTAssertTrue(sheet.contains(rect), "fit never leaves the sheet")
    }

    func testFillCoversTheSheetAndCropsTheOverflow() {
        let sheet = CGRect(x: 0, y: 0, width: 283, height: 420)
        let rect = PrintLayout.imageRect(imageSize: CGSize(width: 3000, height: 2000), in: sheet, fit: .fill)
        XCTAssertEqual(rect.height, 420, accuracy: 0.01)
        XCTAssertEqual(rect.width, 420 * 3000 / 2000, accuracy: 0.01)
        XCTAssertTrue(rect.contains(sheet), "fill covers the whole sheet")
        XCTAssertEqual(rect.midX, sheet.midX, accuracy: 0.01)
    }

    func testDegenerateSizesDoNotCrash() {
        let sheet = CGRect(x: 0, y: 0, width: 100, height: 100)
        XCTAssertEqual(PrintLayout.imageRect(imageSize: .zero, in: sheet, fit: .fit), sheet)
        XCTAssertEqual(PrintLayout.imageRect(imageSize: CGSize(width: 10, height: 10), in: .zero, fit: .fill), .zero)
    }

    // MARK: Printer and paper

    func testTheSELPHYAndItsBorderlessPostcardAreProposed() {
        let printers = ["Office Laser", "Canon SELPHY CP1500", "Canon SELPHY CP1500 (2)"]
        XCTAssertEqual(PrinterSetup.printer(remembered: "", available: printers), "Canon SELPHY CP1500")
        XCTAssertEqual(PrinterSetup.printer(remembered: "Office Laser", available: printers), "Office Laser", "the printer chosen last time")
        XCTAssertEqual(PrinterSetup.printer(remembered: "Gone", available: printers), "Canon SELPHY CP1500", "a printer no longer set up")
        XCTAssertNil(PrinterSetup.printer(remembered: "", available: ["Office Laser"]), "no SELPHY: the system's choice")
        XCTAssertTrue(PrinterSetup.isSELPHY("Canon_SELPHY_CP1500"))
        XCTAssertTrue(PrinterSetup.isSELPHY("CP1500f3f310"))
        XCTAssertFalse(PrinterSetup.isSELPHY("Office Laser"))

        let none = PrintChoice(printer: "", paper: "")
        XCTAssertEqual(PrinterSetup.paper(for: "Canon SELPHY CP1500", remembered: none), "Postcard.Fullbleed")
        XCTAssertNil(PrinterSetup.paper(for: "Office Laser", remembered: none), "another printer keeps its own paper")
        let card = PrintChoice(printer: "Canon SELPHY CP1500", paper: "54x86mm.Fullbleed")
        XCTAssertEqual(PrinterSetup.paper(for: "Canon SELPHY CP1500", remembered: card), "Postcard.Fullbleed", "Card and L are not laid out by the app yet")
        // The Postcard with a border is not proposed again on the SELPHY (owner's report, 2026-12-13:
        // remembered from an earlier print, unseen in the dialog, it led to an off-centre sheet).
        let bordered = PrintChoice(printer: "Canon SELPHY CP1500", paper: "Postcard")
        XCTAssertEqual(PrinterSetup.paper(for: "Canon SELPHY CP1500", remembered: bordered), "Postcard.Fullbleed")
        // Nor a paper the SELPHY does not have, left from another printer (issue #3).
        for name in ["A4", "iso-a4", "Letter", "na-letter"] {
            let large = PrintChoice(printer: "Canon SELPHY CP1500", paper: name)
            XCTAssertEqual(PrinterSetup.paper(for: "Canon SELPHY CP1500", remembered: large), "Postcard.Fullbleed", name)
            XCTAssertEqual(PrinterSetup.paper(for: "Canon SELPHY CP1500", remembered: large, withBorder: true), "Postcard", name)
        }
        XCTAssertEqual(PrinterSetup.paper(for: "Office Laser", remembered: PrintChoice(printer: "Office Laser", paper: "A4")), "A4")
        let office = PrintChoice(printer: "Office Laser", paper: "Postcard")
        XCTAssertEqual(PrinterSetup.paper(for: "Office Laser", remembered: office), "Postcard", "another printer keeps its paper")
        // Asked for (AppSettings.printsWithBorder), the Postcard with a border is the one proposed.
        for remembered in [none, bordered, PrintChoice(printer: "Canon SELPHY CP1500", paper: "Postcard.Fullbleed")] {
            XCTAssertEqual(PrinterSetup.paper(for: "Canon SELPHY CP1500", remembered: remembered, withBorder: true), "Postcard")
        }
        XCTAssertEqual(PrinterSetup.paper(for: "Canon SELPHY CP1500", remembered: card, withBorder: true), "Postcard")
        XCTAssertNil(PrinterSetup.paper(for: "Office Laser", remembered: none, withBorder: true))
        // Another paper chosen in the dialog: the sheet is not one of the Postcard with a border.
        XCTAssertTrue(PrinterSetup.keepsBorder(asked: true, paper: "Postcard"))
        XCTAssertFalse(PrinterSetup.keepsBorder(asked: true, paper: "Postcard-fullbleed"))
        XCTAssertFalse(PrinterSetup.keepsBorder(asked: true, paper: "A4"))
        XCTAssertFalse(PrinterSetup.keepsBorder(asked: false, paper: "Postcard"))
    }

    /// macOS names a borderless paper by its PrintCore id ("Postcard-fullbleed"); the app keeps the
    /// PPD name, and a sheet that went to the SELPHY on the other Postcard than the one asked for is warned about.
    func testPaperNamesAndTheBorderedPostcardWarning() {
        XCTAssertEqual(PrinterSetup.canonicalPaper("Postcard-fullbleed"), "Postcard.Fullbleed")
        XCTAssertEqual(PrinterSetup.canonicalPaper("54x86mm-fullbleed"), "54x86mm.Fullbleed")
        XCTAssertEqual(PrinterSetup.canonicalPaper("Postcard.Fullbleed"), "Postcard.Fullbleed")
        XCTAssertEqual(PrinterSetup.canonicalPaper("Postcard"), "Postcard")
        XCTAssertEqual(PrinterSetup.canonicalPaper("-fullbleed"), "-fullbleed")
        XCTAssertEqual(PrinterSetup.paperTitle("Postcard-fullbleed"), "Postcard (borderless)")
        let remembered = PrintChoice(printer: "Canon SELPHY CP1500", paper: "Postcard-fullbleed")
        XCTAssertEqual(PrinterSetup.paper(for: "Canon SELPHY CP1500", remembered: remembered), "Postcard.Fullbleed")

        let borderless = PrintService.SentSheet(file: URL(fileURLWithPath: "/tmp/a.jpg"), title: "a", printer: "Canon SELPHY CP1500",
                                                paper: PrinterSetup.borderlessPostcard, sentAt: Date())
        XCTAssertNil(PrintService.Outcome.sent([borderless]).paperWarning)
        var bordered = borderless
        bordered.paper = "Postcard"
        XCTAssertEqual(PrintService.Outcome.sent([borderless, bordered]).paperWarning, PrintService.otherPaperWarning("Postcard"))
        var chosen = bordered
        chosen.borderAsked = true
        XCTAssertNil(PrintService.Outcome.sent([chosen]).paperWarning, "the paper asked for")
        // The other way round: asked for with a border, sent borderless.
        chosen.paper = PrinterSetup.borderlessPostcard
        XCTAssertEqual(PrintService.Outcome.sent([chosen]).paperWarning, PrintService.otherPaperWarning(PrinterSetup.borderlessPostcard))
        chosen.paper = "54x86mm"
        XCTAssertEqual(PrintService.Outcome.sent([chosen]).paperWarning, PrintService.otherPaperWarning("54x86mm"), "a Card chosen in the dialog")
        var office = bordered
        office.printer = "Office Laser"
        XCTAssertNil(PrintService.Outcome.sent([office]).paperWarning, "another printer: its own Postcard")
    }

    /// On a print queue made from the SELPHY's own PPD (the owner's CP1500, Tests/Fixtures; set up
    /// by the CI), the borderless Postcard is really selected. Before, `paperName` was set to
    /// "Postcard.Fullbleed" and macOS kept the Postcard with a border: every sheet went out on it,
    /// off-centre (owner's prints, 2026-12-13 to 2026-12-20).
    func testTheBorderlessPostcardIsSelectedOnASELPHYQueue() throws {
        guard let name = NSPrinter.printerNames.first(where: PrinterSetup.isSELPHY) else {
            if ProcessInfo.processInfo.environment["SELPHY_TEST_PRINT_QUEUE"] != nil {
                XCTFail("the CI should have set up a SELPHY print queue")
            }
            throw XCTSkip("no SELPHY print queue on this Mac")
        }
        func isWholeSheet(_ info: NSPrintInfo) -> Bool {
            let imageable = info.imageablePageBounds
            return abs(imageable.minX) < 0.01 && abs(imageable.minY) < 0.01
                && abs(imageable.width - info.paperSize.width) < 0.01 && abs(imageable.height - info.paperSize.height) < 0.01
        }
        // As the app proposes it, after a print on the Postcard with a border was remembered.
        let info = PrintService.defaultPrintInfo()
        PrinterSetup.apply(PrintChoice(printer: name, paper: "Postcard"), to: info)
        XCTAssertEqual(PrinterSetup.choice(in: info).paper, PrinterSetup.borderlessPostcard)
        XCTAssertEqual(info.paperSize.width, 283.46, accuracy: 0.01)
        XCTAssertEqual(info.paperSize.height, 419.53, accuracy: 0.01)
        XCTAssertTrue(isWholeSheet(info), "borderless: the whole sheet is printable (\(info.imageablePageBounds))")
        XCTAssertEqual(PrintRaster.printableArea(paper: info.paperSize, imageable: info.imageablePageBounds).width, 1181)
        // Kept by what the app does next: margins and scaling off, the copy each print operation gets.
        PrintService.removeMargins(info)
        let copy = (info.copy() as? NSPrintInfo) ?? NSPrintInfo()
        XCTAssertEqual(PrinterSetup.choice(in: copy).paper, PrinterSetup.borderlessPostcard)
        XCTAssertTrue(isWholeSheet(copy))

        // The Postcard with a border (as the dialog may leave it): proposed borderless again for the next print.
        XCTAssertTrue(PrinterSetup.select(paper: "Postcard", in: info))
        XCTAssertEqual(PrinterSetup.choice(in: info).paper, "Postcard")
        XCTAssertFalse(isWholeSheet(info))
        PrinterSetup.proposePostcard(in: info)
        XCTAssertEqual(PrinterSetup.choice(in: info).paper, PrinterSetup.borderlessPostcard)
        XCTAssertTrue(isWholeSheet(info))

        // The sheet is the printer's own raster; made again from the history it is the same.
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: url) }
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try makeBandsImage(), nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        let photos = try PrintService.makeOperation(for: url, fit: .fit, printInfo: info, showsPanel: false)
        XCTAssertEqual((photos.view as? PrintImageView)?.raster?.borderless, .postcard)
        let made = try XCTUnwrap((photos.view as? PrintImageView)?.raster?.bitmap)
        let stored = try PrintService.makeOperation(stored: made, title: "a", printInfo: info, showsPanel: false)
        XCTAssertTrue((stored.view as? PrintImageView)?.raster?.bitmap == made)
        // One made for another paper is fitted whole into what stays on this one.
        for other in [SheetPaper.printableWithBorder, SheetPaper.sentWithBorder] {
            let refitted = try PrintService.makeOperation(stored: PrintRaster.Bitmap(white: other.width, other.height), title: "a",
                                                          printInfo: info, showsPanel: false)
            XCTAssertEqual((refitted.view as? PrintImageView)?.raster?.borderless, .postcard)
        }

        // Another paper of the printer, by its PPD name; an unknown one is refused.
        XCTAssertTrue(PrinterSetup.select(paper: "54x86mm.Fullbleed", in: info))
        XCTAssertEqual(info.paperSize.width, 153.07, accuracy: 0.01)
        XCTAssertFalse(PrinterSetup.select(paper: "A4", in: info))
    }

    /// The pages that go on the SELPHY's papers: those of its AirPrint description, no larger ones.
    func testOnlyPagesOfTheSELPHYsSizeFitIt() {
        for size in [CGSize(width: 283.46, height: 419.53), CGSize(width: 419.53, height: 283.46), CGSize(width: 252.28, height: 337.32),
                     CGSize(width: 153.07, height: 243.78), CGSize(width: 283, height: 420)] {
            XCTAssertTrue(PrinterSetup.isSizeOfSELPHYPaper(size), "\(size)")
        }
        // The last three are the 4 x 6 in and 10 x 15 cm papers of other printers, and the largest the SELPHY takes.
        for size in [CGSize(width: 288, height: 432), CGSize(width: 283.46, height: 425.2), CGSize(width: 289, height: 434),
                     CGSize(width: 595, height: 842), CGSize(width: 612, height: 792), CGSize(width: 297.6, height: 419.5), CGSize(width: 842, height: 595)] {
            XCTAssertFalse(PrinterSetup.isSizeOfSELPHYPaper(size), "\(size)")
        }
    }

    /// Issue #3: another printer first, then the SELPHY chosen in the print dialog. The paper of the
    /// first one (A4 or Letter, from the generic driver of the CI's second queue) must not stay: the
    /// SELPHY printed its bottom-left corner only.
    func testThePaperOfAnotherPrinterDoesNotStayOnTheSELPHY() throws {
        let names = NSPrinter.printerNames
        guard let selphy = names.first(where: PrinterSetup.isSELPHY), names.contains("Office_Generic"), let printer = NSPrinter(name: selphy) else {
            if ProcessInfo.processInfo.environment["SELPHY_TEST_PRINT_QUEUE"] != nil {
                XCTFail("the CI should have set up a SELPHY print queue and a generic one: \(names)")
            }
            throw XCTSkip("no SELPHY and generic print queues on this Mac")
        }
        for (withBorder, postcard) in [(false, PrinterSetup.borderlessPostcard), (true, PrinterSetup.borderedPostcard)] {
            let info = PrintService.defaultPrintInfo()
            PrinterSetup.apply(PrintChoice(printer: "Office_Generic", paper: ""), to: info)
            XCTAssertEqual(info.printer.name, "Office_Generic")
            let large = PrinterSetup.choice(in: info).paper
            XCTAssertFalse(PrinterSetup.isSizeOfSELPHYPaper(info.paperSize), "\(large) \(info.paperSize)")
            // Another printer keeps its paper; a SELPHY's queue without the Postcard is refused.
            XCTAssertTrue(PrinterSetup.keepToItsPapers(info, withBorder: withBorder))
            XCTAssertEqual(PrinterSetup.choice(in: info).paper, large)
            let generic = try XCTUnwrap(info.copy() as? NSPrintInfo)
            XCTAssertFalse(PrinterSetup.keepToItsPapers(generic, withBorder: withBorder, isSELPHY: true))

            info.printer = printer
            diagnostic("Format check (paper after changing printer): \(large) -> \(PrinterSetup.choice(in: info).paper) \(info.paperSize)")
            XCTAssertTrue(PrinterSetup.keepToItsPapers(info, withBorder: withBorder))
            XCTAssertTrue(PrinterSetup.isSizeOfSELPHYPaper(info.paperSize))
            PrinterSetup.proposePostcard(withBorder: withBorder, in: info)
            XCTAssertEqual(PrinterSetup.choice(in: info).paper, postcard)
        }
        // The photo papers of other printers, a little larger than the Postcard: they passed for one of the SELPHY's.
        for (width, height) in [(288.0, 432.0), (283.0, 425.0)] {
            let info = PrintService.defaultPrintInfo()
            PrinterSetup.apply(PrintChoice(printer: "Office_Generic", paper: ""), to: info)
            info.paperSize = CGSize(width: width, height: height)
            info.printer = printer
            XCTAssertTrue(PrinterSetup.keepToItsPapers(info, withBorder: false), "\(width) x \(height)")
            XCTAssertEqual(PrinterSetup.choice(in: info).paper, PrinterSetup.borderlessPostcard, "\(width) x \(height)")
        }
        // A Card or L chosen in the dialog holds for that print (with a warning); the next proposes the Postcard.
        let small = PrintService.defaultPrintInfo()
        PrinterSetup.apply(PrintChoice(printer: selphy, paper: "89x119mm.Fullbleed"), to: small)
        XCTAssertEqual(PrinterSetup.choice(in: small).paper, PrinterSetup.borderlessPostcard, "not remembered")
        XCTAssertTrue(PrinterSetup.select(paper: "89x119mm.Fullbleed", in: small))
        XCTAssertTrue(PrinterSetup.keepToItsPapers(small, withBorder: false))
        XCTAssertEqual(PrinterSetup.choice(in: small).paper, "89x119mm.Fullbleed")
        PrinterSetup.proposePostcard(in: small)
        XCTAssertEqual(PrinterSetup.choice(in: small).paper, PrinterSetup.borderlessPostcard)
        // A large paper remembered with the SELPHY by an earlier version is forgotten.
        let info = PrintService.defaultPrintInfo()
        PrinterSetup.apply(PrintChoice(printer: selphy, paper: "iso-a4"), to: info)
        XCTAssertEqual(PrinterSetup.choice(in: info).paper, PrinterSetup.borderlessPostcard)
    }

    /// Copies and black and white hold between the sheets of one print, not in the next.
    func testCopiesAndBlackAndWhiteAreForgottenByTheNextPrint() throws {
        let info = PrintService.defaultPrintInfo()
        if let name = NSPrinter.printerNames.first(where: PrinterSetup.isSELPHY) {
            PrinterSetup.apply(PrintChoice(printer: name, paper: ""), to: info)
        }
        let settings = OpaquePointer(info.pmPrintSettings())
        XCTAssertEqual(PMSetCopies(settings, 3, false), noErr)
        XCTAssertEqual(PMPrintSettingsSetValue(settings, "ColorModel" as CFString, "Gray" as CFString, false), noErr)
        info.updateFromPMPrintSettings()
        PrintService.removeMargins(info)
        XCTAssertEqual(PrintService.copies(in: info), 3)
        XCTAssertTrue(PrintService.isGrayscale(info))
        PrintService.forgetOptions(info)
        let next = try XCTUnwrap(info.copy() as? NSPrintInfo)
        XCTAssertEqual(PrintService.copies(in: next), 1)
        XCTAssertFalse(PrintService.isGrayscale(next))
    }

    /// A page range and several pages per sheet, left by the dialog or a preset, do not reach the sheet.
    func testASheetIsAlwaysOneWholePage() throws {
        let info = PrintService.defaultPrintInfo()
        let settings = OpaquePointer(info.pmPrintSettings())
        for key in PrintService.pageLayoutKeys {
            XCTAssertEqual(PMPrintSettingsSetValue(settings, key as CFString, 2 as CFNumber, false), noErr)
        }
        info.updateFromPMPrintSettings()
        let options = info.dictionary()
        options[NSPrintInfo.AttributeKey.allPages] = false
        options[NSPrintInfo.AttributeKey.firstPage] = 2
        options[NSPrintInfo.AttributeKey.lastPage] = 3
        PrintService.forgetOptions(info)
        let next = try XCTUnwrap(info.copy() as? NSPrintInfo)
        for key in PrintService.pageLayoutKeys {
            var value: Unmanaged<CFTypeRef>?
            let status = PMPrintSettingsGetValue(OpaquePointer(next.pmPrintSettings()), key as CFString, &value)
            XCTAssertTrue(status != noErr || value == nil, key)
        }
        XCTAssertEqual(next.dictionary()[NSPrintInfo.AttributeKey.allPages] as? Bool, true)
        XCTAssertEqual(next.dictionary()[NSPrintInfo.AttributeKey.firstPage] as? Int, 1)
        let operation = try PrintService.makeOperation(stored: PrintRaster.Bitmap(white: 20, 30), title: "a", printInfo: next, showsPanel: false)
        XCTAssertFalse(operation.printPanel.options.contains(.showsPageRange))
    }

    /// A raster made ahead is used only on the paper it was made for.
    func testARasterMadeAheadForAnotherPaperIsMadeAgain() throws {
        let info = PrintService.defaultPrintInfo()
        info.paperSize = CGSize(width: 283.46, height: 419.53)
        let sheet = PrintRaster.Bitmap(white: 1181, 1748)
        let plain = try PrintService.makeOperation(stored: sheet, title: "a", printInfo: info, showsPanel: false)
        let made = try XCTUnwrap((plain.view as? PrintImageView)?.raster)
        var marked = made.bitmap
        marked.pixels[0] = 7
        let image = try PrintRaster.image(from: marked)
        func raster(paper: CGSize) throws -> PrintRaster.Bitmap? {
            let ready = PrintImageView.ReadyRaster(bitmap: marked, image: image, area: made.area, paper: paper, borderless: made.borderless)
            let operation = try PrintService.makeOperation(stored: sheet, title: "a", printInfo: info, showsPanel: false, ready: ready)
            return (operation.view as? PrintImageView)?.raster?.bitmap
        }
        XCTAssertTrue(try raster(paper: made.paper) == marked, "taken as it is")
        XCTAssertTrue(try raster(paper: CGSize(width: 200, height: 300)) == made.bitmap, "made for the paper of the print")
    }

    /// The copies chosen in the dialog are checked against the ink and paper left.
    func testTheCopiesOfTheDialogAreCheckedAgainstTheSupplies() async {
        var supplies = Supplies()
        supplies.loadInk(prints: 36)
        supplies.loadPaper(sheets: 5)
        func problem(copies: Int) async -> String? {
            await PrintAlerts.problemsOfTheDialog(asked: "SELPHY", printer: "SELPHY", sheets: 2, copies: copies, supplies: supplies)
        }
        let one = await problem(copies: 1), two = await problem(copies: 2), three = await problem(copies: 3)
        XCTAssertNil(one)
        XCTAssertNil(two)
        XCTAssertEqual(three, supplies.shortage(for: 6))
        XCTAssertNotNil(three)
    }

    /// *Postcard (with border)* (2026-12-24): that paper is really selected on the SELPHY's
    /// queue, scaling stays off, a picture of the size of its printable area goes out dot for dot,
    /// also through the print job, and the borderless Postcard is proposed again afterwards. A sheet
    /// asked for with a border keeps to the part that comes out in the middle of the paper.
    func testThePostcardWithABorderIsSelectedWhenAskedForAndSentDotForDot() throws {
        guard let name = NSPrinter.printerNames.first(where: PrinterSetup.isSELPHY) else {
            if ProcessInfo.processInfo.environment["SELPHY_TEST_PRINT_QUEUE"] != nil {
                XCTFail("the CI should have set up a SELPHY print queue")
            }
            throw XCTSkip("no SELPHY print queue on this Mac")
        }
        let info = PrintService.defaultPrintInfo()
        PrinterSetup.apply(PrintChoice(printer: name, paper: "Postcard.Fullbleed"), withBorder: true, to: info)
        XCTAssertEqual(PrinterSetup.choice(in: info).paper, PrinterSetup.borderedPostcard)
        XCTAssertFalse(PrintService.scalesToPaper(info))
        let area = PrintRaster.PixelRect(x: 30, y: 44, width: 1121, height: 1660)
        XCTAssertEqual(PrintRaster.printableArea(paper: info.paperSize, imageable: info.imageablePageBounds), area)

        // Lines one dot wide, as on the measuring sheet: any resampling would show.
        var lines = PrintRaster.Bitmap(white: area.width, area.height)
        for y in 0..<area.height {
            for x in 0..<area.width where (y < area.height / 2 ? x : y) % 2 == 0 {
                for channel in 0..<3 { lines.pixels[(y * area.width + x) * 4 + channel] = 0 }
            }
        }
        let url = try writePNG(try PrintRaster.image(from: lines))
        let pdf = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-border-\(UUID().uuidString).pdf")
        defer {
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.removeItem(at: pdf)
        }
        let saving = try XCTUnwrap(info.copy() as? NSPrintInfo)
        saving.jobDisposition = .save
        saving.dictionary()[NSPrintInfo.AttributeKey.jobSavingURL] = pdf
        let operation = try PrintService.makeOperation(for: url, fit: .fit, printInfo: saving, showsPanel: false)
        operation.showsProgressPanel = false
        XCTAssertTrue(operation.run(), "printing to a PDF file")
        let raster = try XCTUnwrap((operation.view as? PrintImageView)?.raster)
        XCTAssertEqual(raster.area, area)
        XCTAssertNil(raster.borderless)
        XCTAssertEqual(raster.bitmap, lines, "dot for dot")

        // The page of the job, rendered at 300 dpi: the same dots, in their place.
        let page = try XCTUnwrap(CGPDFDocument(pdf as CFURL)?.page(at: 1))
        let paper = page.getBoxRect(.mediaBox).size, k = PrintRaster.pixelsPerPoint
        XCTAssertEqual(paper.width, info.paperSize.width, accuracy: 0.01)
        XCTAssertEqual(paper.height, info.paperSize.height, accuracy: 0.01)
        let width = Int((paper.width * k).rounded(.up)), height = Int((paper.height * k).rounded(.up))
        // The dots are kept here, not in the context's own memory, which goes with it after its last use.
        var dots = [UInt8](repeating: 255, count: width * height * 4)
        try dots.withUnsafeMutableBytes { raw in
            let context = try XCTUnwrap(CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: PrintRaster.outputSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue))
            context.setFillColor(CGColor(gray: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: width, height: height))
            context.interpolationQuality = .none
            context.translateBy(x: 0, y: CGFloat(height) - paper.height * k)
            context.scaleBy(x: k, y: k)
            context.drawPDFPage(page)
        }
        var differing = 0, largest = 0, columns = (Int.max, 0), rows = (Int.max, 0)
        for y in 1..<(area.height - 1) {
            for x in 1..<(area.width - 1) {
                let difference = abs(Int(dots[((area.y + y) * width + area.x + x) * 4]) - Int(lines.pixels[(y * area.width + x) * 4]))
                guard difference > 0 else { continue }
                differing += 1
                largest = max(largest, difference)
                columns = (min(columns.0, x), max(columns.1, x))
                rows = (min(rows.0, y), max(rows.1, y))
            }
        }
        XCTAssertEqual(differing, 0, "the job resamples or moves the sheet: by up to \(largest), columns \(columns), rows \(rows)")

        // Asked for by the option, the sheet is put in the middle of the paper; made again from the
        // queue it is the same, dot for dot.
        let centred = try PrintService.makeOperation(places: [url], layout: .one, fit: .fill, printInfo: info, showsPanel: false, withBorder: true)
        let made = try XCTUnwrap((centred.view as? PrintImageView)?.raster)
        XCTAssertEqual(made.area, SheetPaper.sentWithBorder)
        XCTAssertNil(made.borderless)
        let again = try PrintService.makeOperation(stored: made.bitmap, title: "a", printInfo: info, showsPanel: false, withBorder: true)
        XCTAssertEqual((again.view as? PrintImageView)?.raster?.area, SheetPaper.sentWithBorder)
        XCTAssertEqual((again.view as? PrintImageView)?.raster?.bitmap, made.bitmap)

        // The next print without the option is borderless again, and the other way round.
        PrinterSetup.proposePostcard(in: info)
        XCTAssertEqual(PrinterSetup.choice(in: info).paper, PrinterSetup.borderlessPostcard)
        PrinterSetup.proposePostcard(withBorder: true, in: info)
        XCTAssertEqual(PrinterSetup.choice(in: info).paper, PrinterSetup.borderedPostcard)

        // The queue makes its sheets for the paper asked for.
        let service = PrintService()
        let remembered = PrintChoice(printer: name, paper: "")
        XCTAssertEqual(service.sheetTarget(remembered: remembered, withBorder: true).area, SheetPaper.sentWithBorder)
        XCTAssertEqual(service.sheetTarget(remembered: remembered).paper, PrinterSetup.borderlessPostcard)
        XCTAssertFalse(service.sheetTarget(remembered: remembered).withBorder)
        XCTAssertTrue(service.sheetTarget(remembered: remembered, withBorder: true).withBorder)
        XCTAssertEqual(service.sheetTarget(remembered: remembered, withBorder: true).paper, PrinterSetup.borderedPostcard)
    }

    /// Where the sheet with a border lands on the paper, from the owner's print (moved by 34 and 51 dots,
    /// 29.5 and 43.7 of them by the print job, no longer): the same white on opposite sides, to 2 dots, and nothing past the paper.
    func testTheSheetWithABorderIsInTheMiddleOfThePaper() {
        let sent = SheetPaper.sentWithBorder, shown = SheetPaper.withBorder.area, printable = SheetPaper.printableWithBorder
        let left = sent.x + 4, top = sent.y + 7
        XCTAssertLessThanOrEqual(abs(left - (PrintRaster.postcardWidth - left - sent.width)), 2)
        XCTAssertLessThanOrEqual(abs(top - (PrintRaster.postcardHeight - top - sent.height)), 2)
        XCTAssertLessThanOrEqual(abs(left - shown.x), 1)
        XCTAssertLessThanOrEqual(abs(top - shown.y), 1)
        XCTAssertEqual([shown.width, shown.height], [sent.width, sent.height])
        XCTAssertGreaterThanOrEqual(sent.x, printable.x)
        XCTAssertGreaterThanOrEqual(sent.y, printable.y)
        XCTAssertEqual(SheetPaper.sentArea(printer: "Canon SELPHY CP1500", paper: "Postcard", printable: printable), sent)
        XCTAssertEqual(SheetPaper.sentArea(printer: "Another", paper: "Postcard", printable: printable), printable)
        let whole = SheetPaper.borderless.area
        XCTAssertEqual(SheetPaper.sentArea(printer: "Canon SELPHY CP1500", paper: "Postcard.Fullbleed", printable: whole), whole)
        // The resolution shown is the one of this paper: a photo of the sheet's own size is at 300.
        let photo = CGSize(width: shown.width, height: shown.height)
        XCTAssertEqual(PrintResolution.ppi(photo: photo, layout: .one, fit: .fit, style: .plain, spacing: .standard, area: shown), 300)
    }

    /// *Scale to fit paper size* (Paper Handling) makes macOS resample and move the sheet: it is
    /// turned off in every print info the app prepares, and it is seen when it is on.
    func testScaleToFitPaperSizeIsTurnedOff() throws {
        let info = PrintService.defaultPrintInfo()
        XCTAssertFalse(PrintService.scalesToPaper(info), "off in the print info the app proposes")
        let settings = OpaquePointer(info.pmPrintSettings())
        XCTAssertEqual(PMPrintSettingsSetValue(settings, PrintService.paperScalingKey, NSNumber(value: 2), false), noErr)
        info.updateFromPMPrintSettings()
        XCTAssertTrue(PrintService.scalesToPaper(info), "turned on, as in the print dialog")
        PrintService.removeMargins(info)
        XCTAssertFalse(PrintService.scalesToPaper(info), "turned off again before printing")
        let sheet = PrintService.SentSheet(file: URL(fileURLWithPath: "/tmp/a.jpg"), title: "a", printer: "SELPHY",
                                           paper: PrinterSetup.borderlessPostcard, sentAt: Date())
        XCTAssertNil(PrintService.Outcome.sent([sheet]).scalingWarning, "no warning when it stayed off")
        var scaled = sheet
        scaled.paperScalingWasOn = true
        XCTAssertNotNil(PrintService.Outcome.sent([sheet, scaled]).scalingWarning, "a warning when it was on")
    }

    // MARK: Drawing: the pixels reach the page untouched

    private func makeBandsImage(width: Int = 300, height: Int = 100) throws -> CGImage {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let bands: [[CGFloat]] = [[200, 40, 40], [40, 200, 40], [40, 40, 200]]
        for (index, band) in bands.enumerated() {
            let color = try XCTUnwrap(CGColor(colorSpace: sRGB, components: band.map { $0 / 255 } + [1]))
            context.setFillColor(color)
            context.fill(CGRect(x: index * width / 3, y: 0, width: width / 3, height: height))
        }
        return try XCTUnwrap(context.makeImage())
    }

    private func render(_ view: NSView, width: Int, height: Int) throws -> CGContext {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: sRGB, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        view.draw(view.bounds)
        NSGraphicsContext.restoreGraphicsState()
        return context
    }

    private func pixel(_ context: CGContext, x: Int, yFromTop y: Int) throws -> [Int] {
        let data = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        let offset = y * context.bytesPerRow + x * 4
        return (0..<4).map { Int(data[offset + $0]) }
    }

    private func assertPixel(_ actual: [Int], _ expected: [Int], tolerance: Int = 1, file: StaticString = #filePath, line: UInt = #line) {
        for channel in 0..<4 {
            XCTAssertLessThanOrEqual(abs(actual[channel] - expected[channel]), tolerance,
                                     "channel \(channel): \(actual) vs \(expected)", file: file, line: line)
        }
    }

    func testFitDrawsTheSourceColoursUnchangedAndLeavesTheRestBlank() throws {
        let view = PrintImageView(image: try makeBandsImage(), fit: .fit, size: CGSize(width: 300, height: 100))
        let context = try render(view, width: 300, height: 100)
        assertPixel(try pixel(context, x: 50, yFromTop: 50), [200, 40, 40, 255])
        assertPixel(try pixel(context, x: 150, yFromTop: 50), [40, 200, 40, 255])
        assertPixel(try pixel(context, x: 250, yFromTop: 50), [40, 40, 200, 255])
    }

    func testFitIntoASquareLeavesBlankMargins() throws {
        let view = PrintImageView(image: try makeBandsImage(), fit: .fit, size: CGSize(width: 100, height: 100))
        let context = try render(view, width: 100, height: 100)
        XCTAssertEqual(try pixel(context, x: 50, yFromTop: 5), [255, 255, 255, 255], "above the image: white, no ink")
        XCTAssertEqual(try pixel(context, x: 50, yFromTop: 95), [255, 255, 255, 255], "below the image: white, no ink")
        assertPixel(try pixel(context, x: 50, yFromTop: 50), [40, 200, 40, 255])
    }

    func testFillCropsToTheMiddleOfTheImage() throws {
        let view = PrintImageView(image: try makeBandsImage(), fit: .fill, size: CGSize(width: 100, height: 100))
        let context = try render(view, width: 100, height: 100)
        for x in [5, 50, 95] {
            assertPixel(try pixel(context, x: x, yFromTop: 50), [40, 200, 40, 255])
        }
        XCTAssertEqual(try pixel(context, x: 5, yFromTop: 5)[3], 255, "fill covers the corners")
    }

    // MARK: Operation

    private func writePNG(_ image: CGImage) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-print-\(UUID().uuidString).png")
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    func testOperationIsBuiltFromTheFile() throws {
        let url = try writePNG(try makeBandsImage())
        defer { try? FileManager.default.removeItem(at: url) }
        let operation = try PrintService.makeOperation(for: url, fit: .fit, printInfo: PrintService.defaultPrintInfo(), showsPanel: true)
        XCTAssertEqual(operation.jobTitle, url.deletingPathExtension().lastPathComponent)
        XCTAssertEqual(operation.printInfo.orientation, .portrait, "the sheet stays portrait: a wide picture is turned by the raster")
        XCTAssertTrue(operation.showsPrintPanel)
        XCTAssertTrue(operation.view is PrintImageView)
        let second = try PrintService.makeOperation(for: url, fit: .fill, printInfo: PrintService.defaultPrintInfo(), showsPanel: false)
        XCTAssertFalse(second.showsPrintPanel, "the panel is shown for the first sheet only")
    }

    func testUnreadableFilesFailWithAMessage() throws {
        let missing = FileManager.default.temporaryDirectory.appendingPathComponent("missing-\(UUID().uuidString).png")
        XCTAssertThrowsError(try PrintService.makeOperation(for: missing, fit: .fit, printInfo: PrintService.defaultPrintInfo(), showsPanel: false)) { error in
            XCTAssertTrue((error as? LocalizedError)?.errorDescription?.contains(missing.lastPathComponent) == true)
        }
        let notAnImage = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-print-\(UUID().uuidString).png")
        try Data("not an image".utf8).write(to: notAnImage)
        defer { try? FileManager.default.removeItem(at: notAnImage) }
        XCTAssertThrowsError(try PrintService.loadImage(from: notAnImage))
    }

    func testDefaultPrintInfoUsesTheWholePageAtFullScale() {
        let info = PrintService.defaultPrintInfo()
        XCTAssertEqual(info.topMargin, 0)
        XCTAssertEqual(info.leftMargin, 0)
        XCTAssertEqual(info.scalingFactor, 1)
        XCTAssertEqual(info.horizontalPagination, .clip, "the view covers the sheet exactly: never scaled")
        XCTAssertEqual(info.verticalPagination, .clip)
        XCTAssertEqual(info.orientation, .portrait)
    }

    // MARK: Queue and sheets

    func testThePrintersReasonsBecomeSentencesOnlyWhenTheyMatter() {
        XCTAssertEqual(PrintQueue.reasons("none"), [])
        XCTAssertEqual(PrintQueue.reasons("media-empty-error, paused"), ["media-empty-error", "paused"])
        XCTAssertNil(PrintQueue.explanation(of: []))
        XCTAssertNil(PrintQueue.explanation(of: ["cups-waiting-for-job-completed", "com.apple.print.recoverable-warning"]),
                     "what the user cannot act on is not reported")
        XCTAssertEqual(PrintQueue.explanation(of: ["media-empty-error"]), tr("No paper: put paper in the cassette."))
        XCTAssertEqual(PrintQueue.explanation(of: ["paused", "paused"]), PrintQueue.explanation(of: ["paused"]), "each sentence once")
        XCTAssertEqual(PrintQueue.explanation(of: ["offline-report"]), PrintQueue.explanation(of: ["connecting-to-device"]))
        XCTAssertNotNil(PrintQueue.explanation(of: ["marker-supply-empty-error"]))
        // An error not known here still stops the printer; the print system's own are no use to the user.
        XCTAssertEqual(PrintQueue.explanation(of: ["other-error"]), "The printer reports a problem: look at its screen.")
        XCTAssertEqual(PrintQueue.explanation(of: ["other-error", "media-empty-error"]), tr("No paper: put paper in the cassette."))
        XCTAssertNil(PrintQueue.explanation(of: ["other-report", "other-warning", "cups-missing-filter-error"]))
        XCTAssertEqual(PrintQueue.explanation(of: ["input-tray-missing"]), tr("The paper cassette is missing: put it back."))
    }

    func testTheAssistantGoesOnFromTheFirstSheetNotPrinted() throws {
        let suite = "selphy-printing-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        let model = ValidationModel(settings: AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite))), storeURL: nil)
        model.makePlan()
        let plan = model.data.plan
        XCTAssertEqual(model.nextSheetToPrint, plan.first)
        model.data.printed[plan[0].code] = PrintedSheet(date: Date(), printer: "Canon SELPHY CP1500", paper: PrinterSetup.borderlessPostcard)
        XCTAssertEqual(model.nextSheetToPrint, plan[1])
        XCTAssertEqual(model.unexpectedPapers, [])
        XCTAssertFalse(model.sessionHasBorder)
        model.markAllPrintedElsewhere()
        XCTAssertNil(model.nextSheetToPrint)
        XCTAssertEqual(model.unexpectedPapers, [ValidationModel.printedElsewhere], "sheets printed another way are pointed out")
        XCTAssertFalse(model.hasMixedPapers, "printed another way: the paper is not known, nothing mixed")
        // All on the Postcard with a border: allowed, and written in the report.
        for item in plan { model.data.printed[item.code] = PrintedSheet(date: Date(), printer: "Canon SELPHY CP1500", paper: "Postcard") }
        XCTAssertFalse(model.hasMixedPapers)
        XCTAssertTrue(model.isDone(.printing, profileChosen: true), "every sheet on the same paper")
        XCTAssertTrue(model.paperForReport?.hasPrefix("Postcard for every sheet") ?? false)
        XCTAssertEqual(model.sessionPaper, "Postcard", "a sheet printed again is proposed on the paper of the others")
        XCTAssertTrue(model.sessionHasBorder, "and that paper is asked for")
        model.data.printed[plan[0].code] = nil
        XCTAssertEqual(model.sessionPaper, "Postcard", "also with one sheet to print again")
        XCTAssertEqual(PrinterSetup.paperTitle("Postcard"), "Postcard (with border)")
        XCTAssertEqual(PrinterSetup.paperTitle(PrinterSetup.borderlessPostcard), "Postcard (borderless)")
        model.data.printed[plan[0].code] = PrintedSheet(date: Date(), printer: "Canon SELPHY CP1500", paper: "Postcard")
        // One sheet on the borderless Postcard among them: mixed, and that one is the odd one out.
        model.data.printed[plan[2].code] = PrintedSheet(date: Date(), printer: "Canon SELPHY CP1500", paper: PrinterSetup.borderlessPostcard)
        XCTAssertTrue(model.hasMixedPapers)
        XCTAssertFalse(model.isDone(.printing, profileChosen: true), "mixed papers: not done")
        XCTAssertEqual(model.sheetsOffTheMainPaper, [plan[2].code])
        XCTAssertEqual(model.sessionPaper, PrinterSetup.borderlessPostcard, "mixed: the borderless Postcard is proposed")
        XCTAssertTrue(model.paperForReport?.hasPrefix("mixed") ?? false)
        // As many on each paper: the borderless Postcard is the one kept.
        let two = Array(plan.prefix(2))
        model.data.printed = [two[0].code: PrintedSheet(date: Date(), printer: "", paper: "Postcard"),
                              two[1].code: PrintedSheet(date: Date(), printer: "", paper: PrinterSetup.borderlessPostcard)]
        XCTAssertEqual(model.sheetsOffTheMainPaper, [two[0].code])
        XCTAssertNil(model.restUntil, "not all printed: no rest time yet")
        model.data.printed = [:]
        model.markAllPrintedElsewhere()
        // A session saved before sheets were recorded reads back with none printed.
        let encoded = try JSONEncoder().encode(model.data)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        object.removeValue(forKey: "printed")
        let old = try JSONDecoder().decode(ValidationSessionData.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertEqual(old.printed, [:])
        XCTAssertEqual(old.plan, plan)
        // A new plan forgets what was printed.
        model.makePlan()
        XCTAssertEqual(model.data.printed, [:])
    }

    func testAnExportedSheetIsFoundByItsCode() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-sheets-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        for name in ["P01.png", "P010.png", "P02.txt", "print-order.csv"] {
            try Data().write(to: folder.appendingPathComponent(name))
        }
        XCTAssertEqual(ValidationModel.sheetFile(code: "P01", in: folder)?.lastPathComponent, "P01.png")
        XCTAssertNil(ValidationModel.sheetFile(code: "P02", in: folder), "only pictures")
        XCTAssertNil(ValidationModel.sheetFile(code: "P03", in: folder))
    }

    func testSeveralPhotosGoOnOneSheet() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-sheet-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let urls = try (0..<3).map { index -> URL in
            let url = folder.appendingPathComponent("photo\(index).png")
            let context = try XCTUnwrap(CGContext(data: nil, width: 60, height: 40, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                                  bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(CGColor(red: 0.2 * CGFloat(index), green: 0.5, blue: 0.5, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: 60, height: 40))
            let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            return url
        }
        let operation = try PrintService.makeOperation(for: Array(urls.prefix(2)), layout: .two, fit: .fill,
                                                       printInfo: PrintService.defaultPrintInfo(), showsPanel: false)
        XCTAssertEqual(operation.jobTitle, "photo0 +1")
        let view = try XCTUnwrap(operation.view as? PrintImageView)
        XCTAssertEqual(view.images.count, 2)
        XCTAssertEqual(view.layout, .two)
        XCTAssertNotNil(view.raster, "the sheet is prepared before printing")
        // Places chosen in the layout view: the first one left empty.
        let placed = try PrintService.makeOperation(places: [nil, urls[2], urls[0], nil], layout: .four, fit: .fit,
                                                    printInfo: PrintService.defaultPrintInfo(), showsPanel: false)
        XCTAssertEqual(placed.jobTitle, "photo2 +1")
        let placedView = try XCTUnwrap(placed.view as? PrintImageView)
        XCTAssertEqual(placedView.places.map { $0 == nil }, [true, false, false, true])
        XCTAssertEqual(placedView.images.count, 2)
        XCTAssertThrowsError(try PrintService.makeOperation(places: [nil, nil], layout: .two, fit: .fit,
                                                            printInfo: PrintService.defaultPrintInfo(), showsPanel: false))
    }
}
