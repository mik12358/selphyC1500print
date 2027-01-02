import AppKit
import ApplicationServices
import ImageIO

/// How the image is placed on the sheet.
enum PrintFit: String, CaseIterable, Identifiable, Sendable {
    case fit    // the whole image, possibly with white margins
    case fill   // covers the whole sheet, the overflow is cropped

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fit: tr("Fit the whole image")
        case .fill: tr("Fill the paper (crops the edges)")
        }
    }
}

/// With *Fill the paper*, which part of the photo stays on the sheet when its proportions differ
/// from the paper's (owner request, 1.1): for each of the photo's own axes, 0 keeps its left (top)
/// edge, 1 its right (bottom) edge, 0.5 the middle (the default). Only the crop moves: the photo
/// keeps its size and proportions, and the sheet is still filled. Ignored with *Fit*.
struct CropPosition: Equatable, Hashable, Sendable {
    var x: Double
    var y: Double

    static let centre = CropPosition(x: 0.5, y: 0.5)

    init(x: Double, y: Double) {
        self.x = min(1, max(0, x.isFinite ? x : 0.5))
        self.y = min(1, max(0, y.isFinite ? y : 0.5))
    }

    /// The same position on the photo turned a quarter turn counter-clockwise (PrintRaster.turned:
    /// its top goes to the left, its left to the bottom).
    var turned: CropPosition { CropPosition(x: y, y: 1 - x) }

    /// The offset of a picture of `placed` length in a place of `area` length (negative when it
    /// overflows); the middle is placed as before positions existed, to the dot.
    static func offset(area: Int, placed: Int, fraction: Double) -> Int {
        fraction == 0.5 ? (area - placed) / 2 : Int((Double(area - placed) * fraction).rounded())
    }
}

/// How many photos go on one sheet. Each photo keeps its proportions: it is scaled to fit its
/// part of the sheet (turned a quarter turn if it lies the other way), never cropped or
/// stretched; what is left of its part stays white.
enum SheetLayout: Int, CaseIterable, Identifiable, Sendable {
    case one = 1, two = 2, three = 3, four = 4

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .one: tr("1 photo per sheet")
        case .two: tr("2 photos per sheet")
        case .three: tr("3 photos per sheet")
        case .four: tr("4 photos per sheet")
        }
    }

    /// How the upright sheet can be divided: the usual way first, then those for panoramic photos, whose long places
    /// are taken when the photos come out larger there (`PrintRaster.cells(for:photos:width:height:decoration:)`, 2.4).
    var grids: [(rows: Int, columns: Int)] {
        switch self {
        case .one: [(1, 1)]
        case .two: [(2, 1), (1, 2)]
        case .three: [(3, 1), (1, 3)]
        case .four: [(2, 2), (4, 1), (1, 4)]
        }
    }
}

enum PrintLayout {
    /// The rectangle, inside `bounds`, the image is drawn into (it may overflow for `.fill`, by
    /// the crop `position`; with `.fit` it is always centred). Top-left origin, as on screen.
    static func imageRect(imageSize: CGSize, in bounds: CGRect, fit: PrintFit, position: CropPosition = .centre) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, bounds.width > 0, bounds.height > 0 else { return bounds }
        let scaleX = bounds.width / imageSize.width
        let scaleY = bounds.height / imageSize.height
        let scale = fit == .fit ? min(scaleX, scaleY) : max(scaleX, scaleY)
        let width = imageSize.width * scale
        let height = imageSize.height * scale
        let p = fit == .fill ? position : .centre
        return CGRect(x: bounds.minX + (bounds.width - width) * p.x, y: bounds.minY + (bounds.height - height) * p.y,
                      width: width, height: height)
    }
}

/// The printer and paper used for printing, remembered between launches.
struct PrintChoice: Equatable, Sendable {
    var printer: String
    var paper: String
}

/// Which printer and paper are proposed in the print dialog.
@MainActor
enum PrinterSetup {
    /// The SELPHY's borderless Postcard (100 x 148 mm), as its AirPrint description names it.
    nonisolated static let borderlessPostcard = "Postcard.Fullbleed"
    /// The same paper with a white border: about 95 x 140 mm printable.
    nonisolated static let borderedPostcard = "Postcard"

    /// A paper as the print dialog names it: the Postcard sizes in words, any other as macOS reports it.
    nonisolated static func paperTitle(_ paper: String) -> String {
        switch canonicalPaper(paper) {
        case borderlessPostcard: tr("Postcard (borderless)")
        case borderedPostcard: tr("Postcard (with border)")
        case "": tr("unknown paper")
        default: paper
        }
    }

    /// A paper by its PPD name. macOS names the papers of a printer by their PrintCore id, which
    /// writes a borderless paper "Postcard-fullbleed" where the PPD has "Postcard.Fullbleed": the
    /// app remembers and records the PPD name, as before.
    nonisolated static func canonicalPaper(_ paper: String) -> String {
        let suffix = "-fullbleed"
        guard paper.lowercased().hasSuffix(suffix), paper.count > suffix.count else { return paper }
        return String(paper.dropLast(suffix.count)) + ".Fullbleed"
    }

    /// Whether `paper` is the SELPHY's Postcard with a border (by its PPD name or PrintCore id).
    nonisolated static func isBorderedPostcard(_ paper: String) -> Bool { paper == borderedPostcard }

    /// Whether a sheet asked for with a border was really made for that paper: the print dialog may
    /// have been set to another one, and printing it again must then not propose the Postcard with a border.
    nonisolated static func keepsBorder(asked: Bool, paper: String) -> Bool { asked && isBorderedPostcard(canonicalPaper(paper)) }

    /// Selects `paper` (a PPD name such as "Postcard.Fullbleed", or a PrintCore id such as
    /// "Postcard-fullbleed") among the papers of the printer of `info`.
    ///
    /// `NSPrintInfo.paperName` cannot be used for this: given "Postcard.Fullbleed" it chose the
    /// Postcard *with* a border, and given the right id it kept the paper it had when that one has
    /// the same size, so the borderless Postcard was never selected and every sheet went out on the
    /// Postcard with a border, printed off-centre by the SELPHY (owner's prints, 2026-12-13 to
    /// 2026-12-20; seen on macOS 27 with the SELPHY's PPD). The page format is made from the paper
    /// itself instead. Returns whether the paper was found and selected.
    @discardableResult
    static func select(paper: String, in info: NSPrintInfo) -> Bool {
        let wanted = canonicalPaper(paper)
        let session = OpaquePointer(info.pmPrintSession())
        var printer: PMPrinter?
        var list: Unmanaged<CFArray>?
        guard PMSessionGetCurrentPrinter(session, &printer) == noErr, let printer,
              PMPrinterGetPaperList(printer, &list) == noErr,
              let papers = list?.takeUnretainedValue() else { return false }
        // Read as bare pointers, never as Swift objects: a PMPaper is an object only on some versions of macOS,
        // and on macOS 15 the app quit here at every print on a SELPHY (2.0.4 for macOS 14-26).
        for index in 0..<CFArrayGetCount(papers) {
            guard let paper = CFArrayGetValueAtIndex(papers, index) else { continue }
            let candidate = OpaquePointer(paper)
            var id: Unmanaged<CFString>?
            var ppd: Unmanaged<CFString>?
            PMPaperGetID(candidate, &id)
            PMPaperGetPPDPaperName(candidate, &ppd)
            let names = [id?.takeUnretainedValue() as String?, ppd?.takeUnretainedValue() as String?].compactMap { $0 }
            guard names.contains(where: { canonicalPaper($0) == wanted }) else { continue }
            var format: PMPageFormat?
            guard PMCreatePageFormatWithPMPaper(&format, candidate) == noErr, let format else { return false }
            defer { PMRelease(PMObject(format)) }
            guard PMCopyPageFormat(format, OpaquePointer(info.pmPageFormat())) == noErr else { return false }
            info.updateFromPMPageFormat()
            return info.paperName.map { canonicalPaper($0.rawValue) == wanted } ?? false
        }
        return false
    }

    /// Whether the printer is a SELPHY: by its name, or, when it was given another one in System
    /// Settings, by the model its queue reports.
    nonisolated static func isSELPHY(_ name: String) -> Bool {
        if namesSELPHY(name) { return true }
        guard !name.isEmpty else { return false }
        if let known = models.withLock({ $0[name] }) { return known }
        guard let status = PrintQueue.status(of: name) ?? nil else { return false }
        let answer = namesSELPHY(status.makeAndModel)
        models.withLock { $0[name] = answer }
        return answer
    }

    nonisolated static func namesSELPHY(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("selphy") || lower.contains("cp1500")
    }

    /// What was found of the printers whose name does not tell.
    nonisolated private static let models = Guarded<[String: Bool]>([:])

    /// The remembered printer if it is still set up, else the first SELPHY; nil leaves the system's choice.
    nonisolated static func printer(remembered: String, available: [String]) -> String? {
        if !remembered.isEmpty, available.contains(remembered) { return remembered }
        return available.first { isSELPHY($0) }
    }

    /// The paper to propose: on a SELPHY always the borderless Postcard, whatever was used last: the
    /// sheets are made for it, and the print dialog of macOS 27 does not show the paper chosen, so one
    /// remembered from an earlier print went unnoticed: a Postcard with a border (owner's report,
    /// 2026-12-13), the A4 of another printer (issue #3), the Card and L papers, which the app does not
    /// lay sheets out for yet. They can still be chosen in the dialog. Another printer keeps its own.
    /// `withBorder` (AppSettings.printsWithBorder): the Postcard with a border in place of the borderless one.
    nonisolated static func paper(for printer: String, remembered: PrintChoice, withBorder: Bool = false) -> String? {
        if isSELPHY(printer) { return withBorder ? borderedPostcard : borderlessPostcard }
        return printer == remembered.printer && !remembered.paper.isEmpty ? canonicalPaper(remembered.paper) : nil
    }

    /// Whether `paper` (a PPD name) is the Postcard, borderless or with a border.
    nonisolated static func isPostcard(_ paper: String) -> Bool { paper == borderlessPostcard || isBorderedPostcard(paper) }

    /// Whether a print is expected on the Postcard when `paper` was used last: always, but after a Card or L.
    nonisolated static func isForPostcard(_ paper: String) -> Bool {
        let paper = canonicalPaper(paper)
        return isPostcard(paper) || !isSELPHYPaper(paper)
    }

    /// Whether the SELPHY has `paper` (a PPD name): Postcard, Card and L, borderless or with a border.
    nonisolated static func isSELPHYPaper(_ paper: String) -> Bool {
        let suffix = ".Fullbleed"
        let size = paper.hasSuffix(suffix) ? String(paper.dropLast(suffix.count)) : paper
        return ["Postcard", "54x86mm", "89x119mm"].contains(size)
    }

    /// Whether a page of this size (in points) is one of the SELPHY's papers, to 2 points: Postcard, L, Card.
    /// Its AirPrint description takes any size up to 289 x 434 points, so also the 4 x 6 in and 10 x 15 cm
    /// papers of other printers: larger than the Postcard, they would be cut off or moved.
    nonisolated static func isSizeOfSELPHYPaper(_ size: CGSize) -> Bool {
        let short = min(size.width, size.height), long = max(size.width, size.height)
        let papers: [(CGFloat, CGFloat)] = [(283.46, 419.53), (252.28, 337.32), (153.07, 243.78)]
        return papers.contains { abs(short - $0.0) <= 2 && abs(long - $0.1) <= 2 }
    }

    /// Looks at the paper again just before a sheet is made, after the print dialog: a page that is not
    /// one of the SELPHY's papers (the A4 or the 4 x 6 in of a printer used before, the paper of a generic
    /// driver) would be printed at its own size: of an A4 only the bottom-left corner on the Postcard (issue #3). The
    /// Postcard set in the app takes its place. Returns false when the queue does not have it: the
    /// sheet must not be printed. `isSELPHY`: whether the printer of `info` is one (asked when nil).
    static func keepToItsPapers(_ info: NSPrintInfo, withBorder: Bool, isSELPHY known: Bool? = nil) -> Bool {
        guard known ?? isSELPHY(info.printer.name) else { return true }
        if isSELPHYPaper(choice(in: info).paper), isSizeOfSELPHYPaper(info.paperSize) { return true }
        // A queue may give the Postcard another name: then its size is enough.
        select(paper: withBorder ? borderedPostcard : borderlessPostcard, in: info)
        PrintService.removeMargins(info)
        return isSizeOfSELPHYPaper(info.paperSize)
    }

    /// Selects the printer and paper in `info`; what the system does not accept stays as it was.
    static func apply(_ choice: PrintChoice, withBorder: Bool = false, to info: NSPrintInfo) {
        guard let printerName = printer(remembered: choice.printer, available: NSPrinter.printerNames),
              let printer = NSPrinter(name: printerName) else { return }
        info.printer = printer
        if let paper = paper(for: printerName, remembered: choice, withBorder: withBorder), !select(paper: paper, in: info) {
            info.paperName = NSPrinter.PaperName(rawValue: paper)
        }
        PrintService.removeMargins(info)
    }

    /// On a SELPHY, the paper left from the previous print becomes the Postcard to propose: borderless,
    /// or with a border when that is asked for (see `paper(for:remembered:withBorder:)`); used at the
    /// start of each print, never between the sheets of one print made for the same paper.
    static func proposePostcard(withBorder: Bool = false, in info: NSPrintInfo) {
        let wanted = withBorder ? borderedPostcard : borderlessPostcard
        guard isSELPHY(info.printer.name), let paper = info.paperName.map({ canonicalPaper($0.rawValue) }),
              paper != wanted else { return }
        select(paper: wanted, in: info)
        PrintService.removeMargins(info)
    }

    /// What `info` now holds, to be remembered.
    static func choice(in info: NSPrintInfo) -> PrintChoice {
        PrintChoice(printer: info.printer.name, paper: canonicalPaper(info.paperName?.rawValue ?? ""))
    }
}

/// Draws one image on one page. The picture is first made into the printer's own raster
/// (PrintRaster): at 300 dpi, on whole printer dots from the top-left corner of the sheet, in the
/// sRGB profile macOS uses for the SELPHY. The print system then has nothing left to resample or
/// convert. No colour adjustment is made: a corrected copy holds the values the printer must get.
/// The borderless Postcard of the SELPHY is drawn here for the print dialog and for a PDF only: what
/// is printed is its raster, sent as it is (BorderlessJob).
final class PrintImageView: NSView {
    /// The photos of the sheet, place by place (one, or up to the layout's count; nil: an empty place).
    let places: [CGImage?]
    let layout: SheetLayout
    let fit: PrintFit
    /// Which part of a single photo stays on the sheet with `.fill`.
    let position: CropPosition
    /// The captions, dates and frame drawn around the photos (none by default).
    let decoration: SheetDecoration
    /// Whether the picture is a sheet already made (from the queue or the history), printed again.
    let isStoredSheet: Bool
    /// Whether the sheet was asked for on the Postcard with a border: put in the middle of it (SheetPaper).
    let withBorder: Bool
    /// The photos of the sheet, without the empty places.
    var images: [CGImage] { places.compactMap { $0 } }
    var image: CGImage { images[0] }
    /// The raster made for the current sheet, where it lies on the paper (a borderless one goes past
    /// it on every side), and the sheet it was made for.
    private(set) var raster: (bitmap: PrintRaster.Bitmap, image: CGImage, area: PrintRaster.PixelRect, paper: CGSize,
                              borderless: BorderlessRaster?)?
    /// The last error while making the raster (shown by the print service).
    private(set) var rasterError: Error?
    /// Whether *Scale to fit paper size* was on when printing began (turned off then: see
    /// `beginDocument`); the print service warns about it.
    private(set) var paperScalingWasOn = false

    convenience init(image: CGImage, fit: PrintFit, size: CGSize) {
        self.init(images: [image], layout: .one, fit: fit, size: size)
    }

    /// `fit` applies to a sheet of one photo; several photos are always fitted whole.
    convenience init(images: [CGImage], layout: SheetLayout, fit: PrintFit, size: CGSize) {
        self.init(places: images, layout: layout, fit: fit, size: size)
    }

    init(places: [CGImage?], layout: SheetLayout, fit: PrintFit, size: CGSize, position: CropPosition = .centre,
         decoration: SheetDecoration = SheetDecoration(), isStoredSheet: Bool = false, withBorder: Bool = false) {
        precondition(places.contains { $0 != nil })
        self.places = places
        self.layout = layout
        self.fit = fit
        self.position = position
        self.decoration = decoration
        self.isStoredSheet = isStoredSheet
        self.withBorder = withBorder
        super.init(frame: CGRect(origin: .zero, size: size))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not supported") }

    override var isFlipped: Bool { false }

    /// The sheet this view prints on: the paper and imageable area of the running operation, or
    /// the view's own bounds (whole sheet printable) outside one.
    private var sheet: (paper: CGSize, imageable: CGRect, choice: PrintChoice?) {
        if let info = NSPrintOperation.current?.printInfo, info.paperSize.width > 0, info.paperSize.height > 0 {
            return (info.paperSize, info.imageablePageBounds, PrinterSetup.choice(in: info))
        }
        return (bounds.size, bounds, nil)
    }

    /// Makes the raster for the sheet of `info`, for its printer and paper.
    @discardableResult
    func prepareRaster(for info: NSPrintInfo) -> Bool {
        prepareRaster(paper: info.paperSize, imageable: info.imageablePageBounds, choice: PrinterSetup.choice(in: info))
    }

    /// A raster made ahead, off the main thread, for the sheet the operation is expected to print on. Unchecked for the
    /// image alone, which never changes once made.
    struct ReadyRaster: @unchecked Sendable {
        let bitmap: PrintRaster.Bitmap
        let image: CGImage
        let area: PrintRaster.PixelRect
        let paper: CGSize
        let borderless: BorderlessRaster?
    }

    /// Takes a raster made ahead; `prepareRaster` makes another if the sheet turns out to be a different one.
    func adopt(_ ready: ReadyRaster) {
        raster = (ready.bitmap, ready.image, ready.area, ready.paper, ready.borderless)
    }

    /// The printable area the sheet is laid out on, and the printer's own raster if it has one.
    nonisolated static func target(paper: CGSize, imageable: CGRect, choice: PrintChoice?, withBorder: Bool)
        -> (area: PrintRaster.PixelRect, borderless: BorderlessRaster?) {
        var area = PrintRaster.printableArea(paper: paper, imageable: imageable)
        if withBorder, let choice { area = SheetPaper.sentArea(printer: choice.printer, paper: choice.paper, printable: area) }
        return (area, choice.flatMap { BorderlessRaster.on(printer: $0.printer, paper: $0.paper, area: area) })
    }

    /// Makes the raster for a sheet (again only if the sheet changed).
    @discardableResult
    func prepareRaster(paper: CGSize, imageable: CGRect, choice: PrintChoice? = nil) -> Bool {
        let (area, borderless) = Self.target(paper: paper, imageable: imageable, choice: choice, withBorder: withBorder)
        let place = borderless?.area ?? area
        if let raster, raster.area == place, raster.paper == paper, raster.borderless == borderless { return true }
        do {
            let bitmap = isStoredSheet
                ? try Self.makeRaster(stored: try PrintRaster.bitmap(from: image), area: area, borderless: borderless)
                : try Self.makeRaster(places: places, layout: layout, fit: fit, position: position, decoration: decoration,
                                      area: area, borderless: borderless)
            raster = (bitmap, try PrintRaster.image(from: bitmap), place, paper, borderless)
            rasterError = nil
            return true
        } catch {
            raster = nil
            rasterError = error
            return false
        }
    }

    /// The printer's raster of a sheet for the printable `area`: the one function that makes it,
    /// for printing and for the queue alike (callable off the main thread). Each photo is made into
    /// a bitmap only when its place is drawn, so that a sheet of several large photos holds one of
    /// them at full size at a time. `sizes`: those of the photos to print, when `places` are reduced copies of them, whose
    /// rounded proportions could divide the sheet in another way.
    nonisolated static func makeRaster(places: [CGImage?], layout: SheetLayout, fit: PrintFit, position: CropPosition,
                                       decoration: SheetDecoration, area: PrintRaster.PixelRect,
                                       borderless: BorderlessRaster? = nil, sizes: [CGSize?]? = nil) throws -> PrintRaster.Bitmap {
        let sizes = sizes ?? places.map { $0.map { CGSize(width: $0.width, height: $0.height) } }
        let lazy = places.map { place -> PrintRaster.PlaceSource? in place.map { image in { try PrintRaster.bitmap(from: image) } } }
        // One photo per sheet without a frame of its own prints as without frames (Fill and its
        // crop position apply), even when the other photos have one.
        let framed = layout == .one ? decoration.style(at: 0) != .plain : !decoration.isPlain
        if framed {
            // A frame keeps the whole photo, made smaller: no crop, so no crop position.
            return try PrintRaster.renderDecorated(lazy: lazy, sizes: sizes, layout: layout, area: area, fit: fit, decoration: decoration,
                                                   borderless: borderless)
        }
        if layout == .one {
            guard let image = places.compactMap({ $0 }).first else { throw PrintService.PrintError.noPhotos }
            return try PrintRaster.render(try PrintRaster.bitmap(from: image), area: area, fit: fit, position: position,
                                          margin: decoration.spacing.margin, borderless: borderless)
        }
        return try PrintRaster.renderSheet(lazy: lazy, sizes: sizes, layout: layout, area: area, spacing: decoration.spacing, borderless: borderless)
    }

    /// The raster of a sheet already made: the same dots again on the paper it was made for; made for
    /// another paper, the whole sheet fitted into this one.
    nonisolated static func makeRaster(stored sheet: PrintRaster.Bitmap, area: PrintRaster.PixelRect,
                                       borderless: BorderlessRaster?) throws -> PrintRaster.Bitmap {
        let postcard = BorderlessRaster.postcard
        if let borderless {
            if borderless.isRaster(sheet) { return sheet }
            if sheet.width == area.width, sheet.height == area.height { return try borderless.enlarged(sheet) }
        }
        return try PrintRaster.render(postcard.isRaster(sheet) ? postcard.onPaper(sheet) : sheet, area: area, fit: .fit, borderless: borderless)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        let sheet = self.sheet
        guard prepareRaster(paper: sheet.paper, imageable: sheet.imageable, choice: sheet.choice), let raster else { return }
        context.saveGState()
        // Dot for dot: no interpolation, the raster's pixels are the printer's dots.
        context.interpolationQuality = .none
        context.draw(raster.image, in: PrintRaster.pointRect(of: raster.area, paper: sheet.paper))
        context.restoreGState()
    }

    override func knowsPageRange(_ range: NSRangePointer) -> Bool {
        range.pointee = NSRange(location: 1, length: 1)
        return true
    }

    override func rectForPage(_ page: Int) -> NSRect { bounds }

    /// The view is the whole paper, so its corner goes on the paper's corner. By default AppKit puts
    /// it on the corner of the printable area, even with no margins: on a paper with a border the
    /// sheet, already drawn inside that area, was moved by the unprintable border a second time.
    override func locationOfPrintRect(_ rect: NSRect) -> NSPoint { .zero }

    /// The paper and orientation are chosen in the print panel: the view covers the whole sheet
    /// chosen there, so that its coordinates are the sheet's.
    override func beginDocument() {
        if let info = NSPrintOperation.current?.printInfo {
            // *Scale to fit paper size* turned on in the dialog would make macOS resample and move
            // the sheet: turned off again, and noted for a warning.
            if PrintService.scalesToPaper(info) {
                paperScalingWasOn = true
                PrintService.turnOffPaperScaling(info)
            }
            setFrameSize(info.paperSize)
            prepareRaster(for: info)
        }
        super.beginDocument()
    }
}

@MainActor
final class PrintService {
    enum PrintError: LocalizedError {
        case unreadable(URL)
        case raster(URL, Error)
        case noPhotos
        /// The print system did not take the borderless sheet.
        case notSent(String)
        /// The queue of the SELPHY (its name) does not have the Postcard.
        case noPostcard(String)
        /// The printer was removed in System Settings.
        case noQueue(String)

        var errorDescription: String? {
            switch self {
            case .noPhotos: return tr("The sheet has no photo.")
            case .noPostcard(let printer):
                return trf("“%@” is not set up with the SELPHY's papers: the sheet would come out enlarged and cut off, so it was not printed. In System Settings > Printers & Scanners remove the printer, then add it again choosing AirPrint under “Use”; then quit this app and open it again.", printer)
            case .noQueue(let printer): return trf("The printer “%@” is no longer in System Settings > Printers & Scanners.", printer)
            case .notSent(let reason): return trf("The print system did not take the sheet: %@", reason)
            case .unreadable(let url): return trf("Cannot open %@ for printing.", url.lastPathComponent)
            case .raster(let url, let error): return trf("Cannot prepare %@ for printing: %@", url.lastPathComponent, error.localizedDescription)
            }
        }
    }

    /// A sheet handed to the print system.
    struct SentSheet: Equatable, Sendable {
        /// The first photo of the sheet, and all of them.
        var file: URL
        var files: [URL] = []
        var title: String
        var printer: String
        var paper: String
        var sentAt: Date
        /// The raster sent, dot for dot, and its place on the sheet (kept in the history).
        var raster: PrintRaster.Bitmap? = nil
        var area: PrintRaster.PixelRect? = nil
        /// *Scale to fit paper size* was on in the print dialog (see `PrintImageView.paperScalingWasOn`).
        var paperScalingWasOn = false
        /// Asked for, and sent, on the Postcard with a border (AppSettings.printsWithBorder).
        var withBorder = false
        /// Asked for on the Postcard with a border (the paper chosen in the dialog may be another).
        var borderAsked = false
        /// The copies asked for in the print dialog: each takes its paper and ink.
        var copies = 1
        /// Black and white was chosen in the print dialog.
        var isGrayscale = false
        /// The id of its job, when it is known (BorderlessJob).
        var job: Int? = nil
        /// A PDF was chosen in the print dialog in place of the printer: no paper and no ink taken.
        var isPDF = false
    }

    /// What goes on one sheet: photos place by place (nil: an empty place), or a sheet already
    /// made (the printer's raster of a queued or printed sheet, sent as it is), read from its file
    /// only when its turn comes.
    enum SheetContent {
        case photos([URL?], SheetLayout, SheetDecoration)
        case stored(StoredSheet)
    }

    /// A sheet already made: its raster's file, and whether it was made for the Postcard with a border.
    struct StoredSheet: Sendable {
        var file: URL
        var title: String
        var withBorder = false
    }

    /// A sheet made for the queue: the raster for the printer and paper proposed now.
    struct PreparedSheet: Sendable {
        var raster: PrintRaster.Bitmap
        var area: PrintRaster.PixelRect
        var title: String
        var files: [URL]
        var printer: String
        var paper: String
    }

    enum Outcome {
        case sent([SentSheet])
        case cancelled(sent: [SentSheet])
        case failed(Error, sent: [SentSheet])

        var sent: [SentSheet] {
            switch self {
            case .sent(let sheets), .cancelled(let sheets), .failed(_, let sheets): sheets
            }
        }

        /// The sheets that went to the printer, not to a PDF.
        var printed: [SentSheet] { sent.filter { !$0.isPDF } }

        /// A warning to add to the result when *Scale to fit paper size* was on for a sheet sent.
        var scalingWarning: String? { printed.contains(where: \.paperScalingWasOn) ? PrintService.paperScalingWarning : nil }

        /// A warning when a sheet went out on another paper of the SELPHY than the one set in the app: the other Postcard, Card or L.
        var paperWarning: String? {
            printed.first { PrinterSetup.isSELPHY($0.printer) && PrinterSetup.isSELPHYPaper($0.paper)
                && $0.paper != ($0.borderAsked ? PrinterSetup.borderedPostcard : PrinterSetup.borderlessPostcard) }
                .map { PrintService.otherPaperWarning($0.paper) }
        }
    }

    /// A sheet that went out on the Postcard with a border without being asked for (owner's print,
    /// 2026-12-20), or on the borderless one when the border was asked for.
    nonisolated static func otherPaperWarning(_ paper: String) -> String {
        trf("The paper used is “%@”, not the one set in the app: borders and sizes are not those of the preview. Set the same paper in the inspector and in the print dialog.",
            PrinterSetup.paperTitle(paper))
    }

    /// The result when every sheet was saved as a PDF from the print dialog.
    nonisolated static var savedAsPDF: String { tr("Saved as PDF: nothing was sent to the printer.") }

    nonisolated static var paperScalingWarning: String {
        tr("“Scale to fit paper size” was on in the print dialog: the app turned it off. If the sheet still came out enlarged or moved, turn it off in the dialog and print again.")
    }

    /// Settings chosen in the panel are kept for the following sheets, and for the next print but for
    /// copies and black and white (`forgetOptions`).
    private var printInfo = PrintService.defaultPrintInfo()
    private var configured = false
    private var runDelegate: RunDelegate?

    /// macOS's *Scale to fit paper size* (Paper Handling in the print dialog), as the print system
    /// keeps it: 1 off, 2 on (PrintCore's kPMPageToPaperMappingTypeKey, kPMPageToPaperMappingNone
    /// and kPMPageToPaperMappingScaleToFit).
    nonisolated static var paperScalingKey: CFString { "com.apple.print.PageToPaperMappingType" as CFString }

    /// Whether macOS is asked to scale the page to another paper. When it is, the sheet is no longer
    /// printed as drawn: a page made for the Postcard with a border and scaled to the borderless
    /// Postcard came out enlarged by 5% and moved towards one corner (owner's print, 2026-12-13).
    static func scalesToPaper(_ info: NSPrintInfo) -> Bool {
        let settings = OpaquePointer(info.pmPrintSettings())
        var value: Unmanaged<CFTypeRef>?
        guard PMPrintSettingsGetValue(settings, paperScalingKey, &value) == noErr,
              let number = value?.takeUnretainedValue() as? NSNumber else { return false }
        return number.intValue == 2
    }

    /// Turns *Scale to fit paper size* off: the sheet is printed as drawn, dot for dot.
    static func turnOffPaperScaling(_ info: NSPrintInfo) {
        let settings = OpaquePointer(info.pmPrintSettings())
        guard PMPrintSettingsSetValue(settings, paperScalingKey, NSNumber(value: 1), false) == noErr else { return }
        info.updateFromPMPrintSettings()
    }

    /// No margins and no scaling: the view covers the sheet exactly.
    static func removeMargins(_ info: NSPrintInfo) {
        info.topMargin = 0
        info.bottomMargin = 0
        info.leftMargin = 0
        info.rightMargin = 0
        info.isHorizontallyCentered = false
        info.isVerticallyCentered = false
        info.horizontalPagination = .clip
        info.verticalPagination = .clip
        info.scalingFactor = 1
        info.orientation = .portrait
        turnOffPaperScaling(info)
    }

    static func defaultPrintInfo() -> NSPrintInfo {
        let info = (NSPrintInfo.shared.copy() as? NSPrintInfo) ?? NSPrintInfo()
        removeMargins(info)
        return info
    }

    /// The photo, decoded each time it is drawn rather than kept decoded (the raster is made once
    /// per sheet: the decoded photos are not held for the whole print operation).
    nonisolated static func loadImage(from url: URL) throws -> CGImage {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateImageAtIndex(source, PhotoFiles.primaryIndex(source), options) else {
            throw PrintError.unreadable(url)
        }
        return image
    }

    /// The sheet is always portrait: a landscape picture is turned by the raster, not by the
    /// print system (PrintRaster).
    static func makeOperation(for url: URL, fit: PrintFit, printInfo: NSPrintInfo, showsPanel: Bool) throws -> NSPrintOperation {
        try makeOperation(places: [url], layout: .one, fit: fit, printInfo: printInfo, showsPanel: showsPanel)
    }

    /// One sheet: one photo, or up to `layout`'s count of photos side by side.
    static func makeOperation(for urls: [URL], layout: SheetLayout, fit: PrintFit, printInfo: NSPrintInfo,
                              showsPanel: Bool) throws -> NSPrintOperation {
        try makeOperation(places: urls.map { Optional($0) }, layout: layout, fit: fit, printInfo: printInfo, showsPanel: showsPanel)
    }

    /// One sheet with the photo of each place given (nil: the place stays white).
    /// `withBorder`: see PrintImageView.
    static func makeOperation(places: [URL?], layout: SheetLayout, fit: PrintFit, printInfo: NSPrintInfo,
                              showsPanel: Bool, position: CropPosition = .centre,
                              decoration: SheetDecoration = SheetDecoration(), withBorder: Bool = false,
                              ready: PrintImageView.ReadyRaster? = nil) throws -> NSPrintOperation {
        let images = try places.map { try $0.map(loadImage(from:)) }
        let urls = places.compactMap { $0 }
        guard let url = urls.first else { throw PrintError.noPhotos }
        let info = (printInfo.copy() as? NSPrintInfo) ?? NSPrintInfo()
        removeMargins(info)
        let view = PrintImageView(places: images, layout: layout, fit: fit, size: info.paperSize, position: position,
                                  decoration: decoration, withBorder: withBorder)
        if let ready { view.adopt(ready) }
        // Made now for the proposed sheet, so that a picture that cannot be prepared stops here
        // and not on a blank sheet; made again if another paper is chosen in the panel.
        guard view.prepareRaster(for: info) else {
            throw PrintError.raster(url, view.rasterError ?? PrintError.unreadable(url))
        }
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = jobTitle(for: urls)
        // A sheet is one page: a range left in the dialog would only print nothing.
        operation.printPanel.options.remove(.showsPageRange)
        operation.showsPrintPanel = showsPanel
        operation.showsProgressPanel = true
        return operation
    }

    /// One sheet already made (a stored raster): on the paper it was made for it goes out dot for
    /// dot; on another one it is fitted whole (PrintImageView.makeRaster(stored:)).
    static func makeOperation(stored bitmap: PrintRaster.Bitmap, title: String, printInfo: NSPrintInfo,
                              showsPanel: Bool, withBorder: Bool = false,
                              ready: PrintImageView.ReadyRaster? = nil) throws -> NSPrintOperation {
        let image = try PrintRaster.image(from: bitmap)
        let info = (printInfo.copy() as? NSPrintInfo) ?? NSPrintInfo()
        removeMargins(info)
        let view = PrintImageView(places: [image], layout: .one, fit: .fit, size: info.paperSize,
                                  isStoredSheet: true, withBorder: withBorder)
        if let ready { view.adopt(ready) }
        guard view.prepareRaster(for: info) else {
            throw PrintError.raster(URL(fileURLWithPath: title), view.rasterError ?? PrintError.noPhotos)
        }
        let operation = NSPrintOperation(view: view, printInfo: info)
        operation.jobTitle = acceptedTitle(title)
        operation.printPanel.options.remove(.showsPageRange)
        operation.showsPrintPanel = showsPanel
        operation.showsProgressPanel = true
        return operation
    }

    /// What can be made of a sheet before its operation, off the main thread.
    private struct Ahead: Sendable {
        /// The stored sheet, read from its file (nil also when it cannot be read).
        var stored: PrintRaster.Bitmap?
        var raster: PrintImageView.ReadyRaster?
    }

    /// Makes the raster of a sheet for the paper of `printInfo`, so that the windows stay responsive between the sheets
    /// of a print. Nothing depends on it: where it fails, or the dialog changes the paper, the view makes its own, the same way.
    private func makeAhead(_ content: SheetContent, fit: PrintFit, position: CropPosition, withBorder: Bool) async -> Ahead {
        let info = (printInfo.copy() as? NSPrintInfo) ?? NSPrintInfo()
        Self.removeMargins(info)
        let paper = info.paperSize, imageable = info.imageablePageBounds, choice = PrinterSetup.choice(in: info)
        return await Task.detached(priority: .userInitiated) {
            var ahead = Ahead()
            let (area, borderless) = PrintImageView.target(paper: paper, imageable: imageable, choice: choice, withBorder: withBorder)
            let bitmap: PrintRaster.Bitmap?
            switch content {
            case .photos(let places, let layout, let decoration):
                bitmap = try? PrintImageView.makeRaster(places: places.map { try $0.map(PrintService.loadImage(from:)) }, layout: layout, fit: fit,
                                                        position: position, decoration: decoration, area: area, borderless: borderless)
            case .stored(let sheet):
                ahead.stored = PrintRecordStore.read(sheet.file)
                bitmap = ahead.stored.flatMap { try? PrintImageView.makeRaster(stored: $0, area: area, borderless: borderless) }
            }
            if let bitmap, let image = try? PrintRaster.image(from: bitmap) {
                ahead.raster = .init(bitmap: bitmap, image: image, area: borderless?.area ?? area, paper: paper, borderless: borderless)
            }
            return ahead
        }.value
    }

    /// The printable area and the printer and paper the next print would propose, for the queue.
    struct SheetTarget: Sendable {
        /// The part of the paper the sheet is laid out on.
        var printable: PrintRaster.PixelRect
        var printer: String
        var paper: String
        /// Made for the Postcard with a border.
        var withBorder = false
        /// The printer's own raster, on the borderless Postcard of the SELPHY.
        var borderless: BorderlessRaster? { .on(printer: printer, paper: paper, area: printable) }
        /// Where the raster lies on the paper.
        var area: PrintRaster.PixelRect { borderless?.area ?? printable }
    }

    func sheetTarget(remembered: PrintChoice, withBorder: Bool = false) -> SheetTarget {
        configure(remembered, withBorder: withBorder)
        let info = (printInfo.copy() as? NSPrintInfo) ?? NSPrintInfo()
        Self.removeMargins(info)
        let choice = PrinterSetup.choice(in: info)
        if PrinterSetup.isSELPHY(choice.printer), !PrinterSetup.isSizeOfSELPHYPaper(info.paperSize) {
            // The queue does not have the Postcard: the sheet is made for it all the same, and is
            // right once the printer is (printing it now is refused, see PrinterSetup.keepToItsPapers).
            return SheetTarget(printable: withBorder ? SheetPaper.sentWithBorder : SheetPaper.borderless.area, printer: choice.printer,
                               paper: withBorder ? PrinterSetup.borderedPostcard : PrinterSetup.borderlessPostcard, withBorder: withBorder)
        }
        let area = PrintRaster.printableArea(paper: info.paperSize, imageable: info.imageablePageBounds)
        return SheetTarget(printable: withBorder ? SheetPaper.sentArea(printer: choice.printer, paper: choice.paper, printable: area) : area,
                           printer: choice.printer, paper: choice.paper,
                           withBorder: PrinterSetup.keepsBorder(asked: withBorder, paper: choice.paper))
    }

    /// One sheet made for the queue, exactly as printing it on `target` would make it, off the
    /// main thread (the window stays responsive); nil for a sheet with no photo.
    nonisolated static func prepareSheet(_ places: [URL?], fit: PrintFit, layout: SheetLayout, position: CropPosition,
                                         decoration: SheetDecoration, target: SheetTarget) async throws -> PreparedSheet? {
        let urls = places.compactMap { $0 }
        guard let first = urls.first else { return nil }
        return try await Task.detached(priority: .userInitiated) {
            let raster: PrintRaster.Bitmap
            do {
                let images = try places.map { try $0.map(PrintService.loadImage(from:)) }
                raster = try PrintImageView.makeRaster(places: images, layout: layout, fit: fit, position: position,
                                                       decoration: decoration, area: target.printable, borderless: target.borderless)
            } catch let error as PrintService.PrintError {
                throw error
            } catch {
                throw PrintService.PrintError.raster(first, error)
            }
            return PrintService.PreparedSheet(raster: raster, area: target.area, title: PrintService.jobTitle(for: urls), files: urls,
                                 printer: target.printer, paper: target.paper)
        }.value
    }

    /// The sheets made now for the printer and paper the next print would propose, without
    /// printing them (the print queue keeps them). Each sheet is made exactly as printing would.
    func prepareSheets(_ sheets: [[URL?]], fit: PrintFit, layout: SheetLayout, remembered: PrintChoice,
                       positions: [URL: CropPosition] = [:], decorations: [SheetDecoration] = []) async throws -> [PreparedSheet] {
        let target = sheetTarget(remembered: remembered)
        var prepared: [PreparedSheet] = []
        for (index, places) in sheets.enumerated() {
            let decoration = index < decorations.count ? decorations[index] : SheetDecoration()
            let position = places.compactMap { $0 }.first.flatMap { positions[$0] } ?? .centre
            if let sheet = try await Self.prepareSheet(places, fit: fit, layout: layout, position: position,
                                                       decoration: decoration, target: target) {
                prepared.append(sheet)
            }
        }
        return prepared
    }

    /// The job title of a sheet: the first photo's name, "+n" for the others.
    nonisolated static func jobTitle(for urls: [URL]) -> String {
        guard let url = urls.first else { return "" }
        return acceptedTitle(url.deletingPathExtension().lastPathComponent, suffix: urls.count > 1 ? " +\(urls.count - 1)" : "")
    }

    /// A title as the print system and the printer take it: at most 255 bytes, on one line. Any other is replaced
    /// ("Untitled"), and the sheet's job could then not be found again to say how it ended.
    nonisolated static func acceptedTitle(_ title: String, suffix: String = "") -> String {
        let line = String(String.UnicodeScalarView(title.unicodeScalars.map { $0.properties.generalCategory == .control ? " " : $0 }))
        var room = 255 - suffix.utf8.count
        return line.prefix { character in
            room -= character.utf8.count
            return room >= 0
        } + suffix
    }

    /// The printer the next print goes to unless changed in the panel (for the checks before printing).
    func proposedPrinter(remembered: PrintChoice) -> String {
        if !configured { configure(remembered) }
        return printInfo.printer.name
    }

    /// Copies and black and white are choices for one print: left in place they came back, unseen, in the next.
    static func forgetOptions(_ info: NSPrintInfo) {
        let settings = OpaquePointer(info.pmPrintSettings())
        PMSetCopies(settings, 1, false)
        // Without a value the printer's own choice holds, colour; the names of the others change with the printer.
        if isGrayscale(info) { PMPrintSettingsSetValue(settings, "ColorModel" as CFString, nil, false) }
        info.updateFromPMPrintSettings()
        keepToOneWholePage(info)
    }

    /// A sheet is one whole page. A page range or several pages per sheet, set in the dialog or in a preset, would print
    /// nothing or a small sheet in a corner, for this print and those after it.
    static func keepToOneWholePage(_ info: NSPrintInfo) {
        let settings = OpaquePointer(info.pmPrintSettings())
        var changed = false
        for key in pageLayoutKeys {
            var value: Unmanaged<CFTypeRef>?
            guard PMPrintSettingsGetValue(settings, key as CFString, &value) == noErr, value != nil else { continue }
            PMPrintSettingsSetValue(settings, key as CFString, nil, false)
            changed = true
        }
        if changed { info.updateFromPMPrintSettings() }
        let options = info.dictionary()
        options[NSPrintInfo.AttributeKey.allPages] = true
        options[NSPrintInfo.AttributeKey.firstPage] = 1
        options[NSPrintInfo.AttributeKey.lastPage] = 1
    }

    /// Several pages per sheet (Layout in the dialog), as the print system keeps it (kPMLayoutNUpKey, kPMLayoutRowsKey, kPMLayoutColumnsKey).
    nonisolated static var pageLayoutKeys: [String] {
        ["PMLayoutNUp", "PMLayoutRows", "PMLayoutColumns"].map { "com.apple.print.PrintSettings." + $0 }
    }

    /// The printer and paper to propose: the remembered ones the first time, then those of the
    /// previous print; on a SELPHY the borderless Postcard in both cases, or the one with a border
    /// when asked for. `keeping`: another paper of the SELPHY to go on with (the validation assistant's).
    private func configure(_ remembered: PrintChoice, withBorder: Bool = false, keeping paper: String? = nil) {
        defer {
            if let paper, PrinterSetup.isSELPHY(printInfo.printer.name), PrinterSetup.select(paper: paper, in: printInfo) {
                Self.removeMargins(printInfo)
            }
        }
        if configured {
            PrinterSetup.proposePostcard(withBorder: withBorder, in: printInfo)
            return
        }
        PrinterSetup.apply(remembered, withBorder: withBorder, to: printInfo)
        configured = true
    }

    /// Prints the files one after the other. The panel is shown for the first sheet only (when
    /// `showsPanel`), and again after a sheet saved as a PDF, for the file of the next one; the
    /// printer, paper and options chosen there are reused for the others. `withBorder` proposes the Postcard with a border,
    /// `keeping` another paper of the SELPHY in place of the Postcard.
    func print(files: [URL], fit: PrintFit, layout: SheetLayout = .one, remembered: PrintChoice, showsPanel: Bool = true,
               positions: [URL: CropPosition] = [:], withBorder: Bool = false, keeping paper: String? = nil,
               in window: NSWindow?) async -> Outcome {
        let sheets = stride(from: 0, to: files.count, by: layout.rawValue).map {
            files[$0..<min($0 + layout.rawValue, files.count)].map { Optional($0) }
        }
        return await print(contents: sheets.map { SheetContent.photos($0, layout, SheetDecoration()) }, fit: fit, remembered: remembered,
                           withBorder: withBorder, keeping: paper, showsPanel: showsPanel, positions: positions, in: window)
    }

    /// Prints the sheets given place by place (nil: an empty place), all of `layout`; see below.
    func print(sheets: [[URL?]], fit: PrintFit, layout: SheetLayout, remembered: PrintChoice, withBorder: Bool = false, showsPanel: Bool = true,
               positions: [URL: CropPosition] = [:], decorations: [SheetDecoration] = [],
               recheck: Recheck? = nil, onSent: OnSent? = nil, in window: NSWindow?) async -> Outcome {
        await print(sheets: sheets, layouts: sheets.map { _ in layout }, fit: fit, remembered: remembered, withBorder: withBorder, showsPanel: showsPanel,
                    positions: positions, decorations: decorations, recheck: recheck, onSent: onSent, in: window)
    }

    /// Prints the sheets given place by place (nil: an empty place), each made for its number of photos (`layouts`, one for
    /// each sheet); sheets with no photo are skipped.
    /// `positions`: where the crop of a photo printed alone with `.fill` lies (by file; centred
    /// when absent). `withBorder`: on the Postcard with a border (AppSettings.printsWithBorder). `onSent`: as for stored sheets,
    /// `sheets` without those that have no photo.
    func print(sheets: [[URL?]], layouts: [SheetLayout], fit: PrintFit, remembered: PrintChoice, withBorder: Bool = false, showsPanel: Bool = true,
               positions: [URL: CropPosition] = [:], decorations: [SheetDecoration] = [],
               recheck: Recheck? = nil, onSent: OnSent? = nil, in window: NSWindow?) async -> Outcome {
        precondition(layouts.count == sheets.count)
        let contents = sheets.indices.filter { sheets[$0].contains { $0 != nil } }.map {
            SheetContent.photos(sheets[$0], layouts[$0], $0 < decorations.count ? decorations[$0] : SheetDecoration())
        }
        return await print(contents: contents, fit: fit, remembered: remembered, withBorder: withBorder, showsPanel: showsPanel, positions: positions,
                    recheck: recheck, onSent: onSent, in: window)
    }

    /// Prints sheets already made (rasters stored by PrintRecordStore), one after the other; each
    /// is read only when its turn comes, so that a long queue is never all in memory. Those made for
    /// the Postcard with a border are printed on it, the others as the dialog proposes. `onSent` is told
    /// of each sheet (by its place in `sheets`) as soon as it is handed over, also when a later one fails.
    func print(stored sheets: [StoredSheet], remembered: PrintChoice, showsPanel: Bool = true,
               recheck: Recheck? = nil, onSent: OnSent? = nil,
               in window: NSWindow?) async -> Outcome {
        await print(contents: sheets.map { SheetContent.stored($0) },
                    fit: .fit, remembered: remembered, withBorder: false, showsPanel: showsPanel, positions: [:],
                    recheck: recheck, onSent: onSent, in: window)
    }

    private func print(contents: [SheetContent], fit: PrintFit, remembered: PrintChoice, withBorder: Bool,
                       keeping paper: String? = nil, showsPanel: Bool, positions: [URL: CropPosition], recheck: Recheck? = nil,
                       onSent: OnSent? = nil, in window: NSWindow?) async -> Outcome {
        Self.forgetOptions(printInfo)
        var sent: [SentSheet] = []
        var bordered: Bool?
        var asks = showsPanel
        for (index, content) in contents.enumerated() {
            // The paper is proposed at the start, and again only where the queue goes on with sheets
            // made for the other Postcard: a paper chosen in the dialog holds for the sheets after it.
            var contentHasBorder = withBorder
            if case .stored(let sheet) = content { contentHasBorder = sheet.withBorder }
            if contentHasBorder != bordered {
                configure(remembered, withBorder: contentHasBorder, keeping: paper)
                bordered = contentHasBorder
            }
            var position = CropPosition.centre
            if case .photos(let places, _, _) = content, let first = places.compactMap({ $0 }).first { position = positions[first] ?? .centre }
            let ahead = await makeAhead(content, fit: fit, position: position, withBorder: contentHasBorder)
            let operation: NSPrintOperation
            let group: [URL]
            let fallbackTitle: String
            do {
                switch content {
                case .photos(let places, let layout, let decoration):
                    group = places.compactMap { $0 }
                    fallbackTitle = Self.jobTitle(for: group)
                    operation = try Self.makeOperation(places: places, layout: layout, fit: fit, printInfo: printInfo,
                                                       showsPanel: asks, position: position,
                                                       decoration: decoration, withBorder: contentHasBorder, ready: ahead.raster)
                case .stored(let sheet):
                    group = []
                    fallbackTitle = sheet.title
                    guard let bitmap = ahead.stored else { throw PrintRecordStore.StoreError.missingSheet(sheet.title) }
                    operation = try Self.makeOperation(stored: bitmap, title: sheet.title, printInfo: printInfo,
                                                       showsPanel: asks, withBorder: contentHasBorder, ready: ahead.raster)
                }
            } catch {
                return .failed(error, sent: sent)
            }
            let start = Date()
            let result: RunResult
            do {
                result = try await run(operation, recheck: recheck, in: window)
            } catch {
                return .failed(error, sent: sent)
            }
            let view = operation.view as? PrintImageView
            if let error = view?.rasterError {
                return .failed(PrintError.raster(group.first ?? URL(fileURLWithPath: fallbackTitle), error), sent: sent)
            }
            guard result != .cancelled else { return .cancelled(sent: sent) }
            printInfo = operation.printInfo
            Self.removeMargins(printInfo)
            let isPDF = printInfo.jobDisposition != .spool
            Self.sendToPrinter(printInfo)
            asks = showsPanel && isPDF
            let choice = PrinterSetup.choice(in: operation.printInfo)
            var sheet = SentSheet(file: group.first ?? URL(fileURLWithPath: fallbackTitle), files: group,
                                  title: operation.jobTitle ?? fallbackTitle,
                                  printer: choice.printer, paper: choice.paper, sentAt: start,
                                  raster: view?.raster?.bitmap, area: view?.raster?.area,
                                  paperScalingWasOn: view?.paperScalingWasOn ?? false,
                                  withBorder: PrinterSetup.keepsBorder(asked: contentHasBorder, paper: choice.paper), borderAsked: contentHasBorder,
                                  copies: Self.copies(in: operation.printInfo), isGrayscale: Self.isGrayscale(operation.printInfo), job: result.job, isPDF: isPDF)
            if let onSent {
                await onSent(index, sheet)
                // Whoever was told has what it needs of it: a long print does not keep every raster (9 MB each) to its end.
                sheet.raster = nil
            }
            sent.append(sheet)
        }
        return .sent(sent)
    }

    /// The next sheet goes to the printer, also after one saved as a PDF: it would silently take the place
    /// of that file.
    static func sendToPrinter(_ info: NSPrintInfo) {
        info.jobDisposition = .spool
        info.dictionary().removeObject(forKey: NSPrintInfo.AttributeKey.jobSavingURL)
    }

    /// Whether black and white was chosen in the print dialog (Color Mode, by its PPD name).
    static func isGrayscale(_ info: NSPrintInfo) -> Bool {
        var value: Unmanaged<CFTypeRef>?
        guard PMPrintSettingsGetValue(OpaquePointer(info.pmPrintSettings()), "ColorModel" as CFString, &value) == noErr else { return false }
        return (value?.takeUnretainedValue() as? String)?.lowercased() == "gray"
    }

    /// The copies of each sheet chosen in the print dialog.
    static func copies(in info: NSPrintInfo) -> Int {
        var copies: UInt32 = 1
        guard PMGetCopies(OpaquePointer(info.pmPrintSettings()), &copies) == noErr else { return 1 }
        return max(1, Int(copies))
    }

    /// Shows the print dialog when the operation asks for it, then sends the sheet: the borderless
    /// Postcard of the SELPHY as its own raster (BorderlessJob), which a page of the print system cannot
    /// carry; anything else (another paper or printer, a PDF) through the operation.
    /// `recheck` sees what the dialog left before anything is sent.
    private func run(_ operation: NSPrintOperation, recheck: Recheck?, in window: NSWindow?) async throws -> RunResult {
        if operation.showsPrintPanel {
            guard await confirmSettings(of: operation, in: window) else { return .cancelled }
            operation.showsPrintPanel = false
            if let recheck, operation.printInfo.jobDisposition == .spool,
               await !recheck(operation.printInfo.printer.name, Self.copies(in: operation.printInfo)) { return .cancelled }
        }
        let info = operation.printInfo
        Self.keepToOneWholePage(info)
        if info.jobDisposition == .spool, let view = operation.view as? PrintImageView {
            guard PrinterSetup.keepToItsPapers(info, withBorder: view.withBorder) else {
                throw PrintError.noPostcard(info.printer.name)
            }
            let choice = PrinterSetup.choice(in: info)
            if PrinterSetup.isSELPHY(choice.printer), PrinterSetup.isPostcard(choice.paper) {
                // Orientation and scaling chosen in the dialog would only move or resample the sheet.
                Self.removeMargins(info)
            }
            view.setFrameSize(info.paperSize)
            guard view.prepareRaster(for: info) else { return .cancelled }
            if let raster = view.raster, raster.borderless != nil {
                return .sent(job: try await BorderlessJob.send(raster.bitmap, title: operation.jobTitle ?? "", info: info))
            }
        }
        return await runOperation(operation, in: window) ? .sent(job: nil) : .cancelled
    }

    /// Looks at the printer and the copies chosen in the dialog; false: do not print.
    typealias Recheck = @MainActor (_ printer: String, _ copies: Int) async -> Bool

    /// Told of each sheet handed over, before the next one is made.
    typealias OnSent = @MainActor (Int, SentSheet) async -> Void

    private enum RunResult: Equatable {
        case cancelled
        /// Handed to the print system; the id of the job when it is known.
        case sent(job: Int?)

        var job: Int? { if case .sent(let job) = self { job } else { nil } }
    }

    /// The print dialog alone: what is chosen in it goes in the operation's print info. The operation
    /// is the current one meanwhile, for the dialog's preview.
    private func confirmSettings(of operation: NSPrintOperation, in window: NSWindow?) async -> Bool {
        let info = operation.printInfo
        NSPrintOperation.current = operation
        defer { NSPrintOperation.current = nil }
        guard let window else { return operation.printPanel.runModal(with: info) == NSApplication.ModalResponse.OK.rawValue }
        return await operation.printPanel.beginSheet(using: info, on: window) == .printed
    }

    private func runOperation(_ operation: NSPrintOperation, in window: NSWindow?) async -> Bool {
        guard let window else { return operation.run() }
        return await withCheckedContinuation { continuation in
            let delegate = RunDelegate { success in continuation.resume(returning: success) }
            runDelegate = delegate
            operation.runModal(
                for: window, delegate: delegate,
                didRun: #selector(RunDelegate.printOperationDidRun(_:success:contextInfo:)),
                contextInfo: nil)
        }
    }

    @MainActor
    final class RunDelegate: NSObject {
        private let completion: (Bool) -> Void

        init(completion: @escaping (Bool) -> Void) {
            self.completion = completion
        }

        @objc func printOperationDidRun(_ operation: NSPrintOperation, success: Bool, contextInfo: UnsafeMutableRawPointer?) {
            completion(success)
        }
    }
}
