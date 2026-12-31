import Foundation
import Observation
import AppKit
import PhotoServerClient

enum RenderingIntent: String, CaseIterable, Identifiable, Sendable, Hashable {
    case perceptual
    case relativeColorimetric
    case saturation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .perceptual: tr("Perceptual")
        case .relativeColorimetric: tr("Relative colorimetric")
        case .saturation: tr("Saturation")
        }
    }

    var explanation: String {
        switch self {
        case .perceptual: tr("Uses the profile's perceptual mapping.")
        case .relativeColorimetric: tr("Keeps in-gamut colours and adapts the media white.")
        case .saturation: tr("Favours vividness; mostly useful for graphics.")
        }
    }
}

enum OutputFormat: String, CaseIterable, Identifiable, Sendable, Hashable {
    case png
    case jpeg

    var id: String { rawValue }

    var title: String {
        switch self {
        case .png: tr("PNG (lossless)")
        case .jpeg: tr("JPEG (lossy)")
        }
    }

    var fileExtension: String {
        switch self {
        case .png: "png"
        case .jpeg: "jpg"
        }
    }

    var explanation: String {
        switch self {
        case .png: tr("Recommended: no loss after colour correction. Larger files.")
        case .jpeg: tr("For the copies you save: smaller files, with a slight loss. Prints always use the lossless copies.")
        }
    }
}

@MainActor
@Observable
final class AppSettings {
    /// The printer and paper last used in the print dialog (proposed again next time).
    var selectedPrinterName: String {
        didSet { defaults.set(selectedPrinterName, forKey: Keys.printerName) }
    }

    var selectedPaperName: String {
        didSet { defaults.set(selectedPaperName, forKey: Keys.paperName) }
    }

    var printChoice: PrintChoice {
        get { PrintChoice(printer: selectedPrinterName, paper: selectedPaperName) }
        set {
            if selectedPrinterName != newValue.printer { selectedPrinterName = newValue.printer }
            if selectedPaperName != newValue.paper { selectedPaperName = newValue.paper }
        }
    }

    var renderingIntent: RenderingIntent {
        didSet { defaults.set(renderingIntent.rawValue, forKey: Keys.renderingIntent) }
    }

    var blackPointCompensation: Bool {
        didSet { defaults.set(blackPointCompensation, forKey: Keys.blackPointCompensation) }
    }

    /// How the image is placed on the sheet when printing.
    var printFit: PrintFit {
        didSet { defaults.set(printFit.rawValue, forKey: Keys.printFit) }
    }

    /// One photo per sheet with a white margin around it (PhotoMargin); the photo is then always whole.
    private(set) var hasPhotoMargin: Bool {
        didSet { defaults.set(hasPhotoMargin, forKey: Keys.hasPhotoMargin) }
    }

    /// The margin around the photo and what is added below it, in millimetres.
    var photoMargin: Double {
        didSet { defaults.set(photoMargin, forKey: Keys.photoMargin) }
    }

    var photoMarginBelow: Double {
        didSet { defaults.set(photoMarginBelow, forKey: Keys.photoMarginBelow) }
    }

    /// The choice of *Image placement*, of which the margin is one.
    var photoPlacement: PhotoPlacement {
        get { hasPhotoMargin ? .margin : printFit == .fill ? .fill : .fit }
        set {
            if hasPhotoMargin != (newValue == .margin) { hasPhotoMargin = newValue == .margin }
            let fit: PrintFit = newValue == .fill ? .fill : .fit
            if printFit != fit { printFit = fit }
        }
    }

    /// The next sheets printed or queued get areas to measure with the scanner (ScanCheck). Asked for each
    /// time: not remembered.
    var checksWithScanner = false

    /// The notice shown before printing (Image Optimize...) can be silenced by the user.
    var hidePrintNotice: Bool {
        didSet { defaults.set(hidePrintNotice, forKey: Keys.hidePrintNotice) }
    }

    /// When the paper cassette is put back, ask how many sheets are in it (PaperReload).
    var asksSheetsLoaded: Bool {
        didSet { defaults.set(asksSheetsLoaded, forKey: Keys.asksSheetsLoaded) }
    }

    var outputFormat: OutputFormat {
        didSet { defaults.set(outputFormat.rawValue, forKey: Keys.outputFormat) }
    }

    /// Preview option: simulate the paper tint and brightness (shared by the preview and the
    /// full-screen view).
    var simulatePaperWhite: Bool {
        didSet { defaults.set(simulatePaperWhite, forKey: Keys.simulatePaperWhite) }
    }

    /// Preview option: stretch the printed black to the monitor's black.
    var previewMonitorBlack: Bool {
        didSet { defaults.set(previewMonitorBlack, forKey: Keys.previewMonitorBlack) }
    }

    /// The neutral middle grey (L* 50) around the photo in the preview, whatever the theme.
    var previewNeutralSurround: Bool {
        didSet { defaults.set(previewNeutralSurround, forKey: Keys.previewNeutralSurround) }
    }

    /// Photos per sheet when printing the corrected copies: 1, 2 or 4, on the sheets without a number of their own.
    var photosPerSheet: SheetLayout {
        didSet { defaults.set(photosPerSheet.rawValue, forKey: Keys.photosPerSheet) }
    }

    /// On the SELPHY, photos go on the Postcard with a border instead of the borderless one (the
    /// owner's choice 2026-12-24: the printer then prints dot for dot, see SheetPaper). Off by default.
    var printsWithBorder: Bool {
        didSet { defaults.set(printsWithBorder, forKey: Keys.printsWithBorder) }
    }

    /// The paper the sheets are made for and shown on.
    var sheetPaper: SheetPaper { printsWithBorder ? .withBorder : .borderless }

    /// With 2 or 4 photos per sheet, each sheet filled with copies of one photo (1.3): one sheet
    /// per photo. Off by default.
    var repeatEachPhoto: Bool {
        didSet { defaults.set(repeatEachPhoto, forKey: Keys.repeatEachPhoto) }
    }

    /// Whether each photo is repeated now: with 1 photo per sheet there is nothing to repeat, and no switch for it.
    var repeatsPhotos: Bool { repeatEachPhoto && photosPerSheet != .one }

    /// Whether the PhotoPrism library is offered at all (1.4): off by default. While off, the app
    /// makes no request to a server and never reads its app password. The address and the
    /// password are kept for when it is turned on again.
    var usePhotoPrism: Bool {
        didSet { defaults.set(usePhotoPrism, forKey: Keys.usePhotoPrism) }
    }

    /// Whether the photos of the last session are in the list again when the app opens (1.4, see
    /// `WorkInProgress`): on by default.
    var reopenWork: Bool {
        didSet { defaults.set(reopenWork, forKey: Keys.reopenWork) }
    }

    /// The PhotoPrism server on the local network (1.3), as typed; empty: none. Its app password
    /// is kept in the Keychain (PhotoServerSecrets), never here.
    var photoPrismAddress: String {
        didSet { defaults.set(photoPrismAddress, forKey: Keys.photoPrismAddress) }
    }

    /// How the PhotoPrism albums are listed: by the date of their newest photo (default) or by name.
    var photoPrismAlbumOrder: PhotoServerAlbumOrder {
        didSet { defaults.set(photoPrismAlbumOrder.rawValue, forKey: Keys.photoPrismAlbumOrder) }
    }

    /// The order of the PhotoPrism photos: newest first (default, as PhotoPrism shows them) or oldest first.
    var photoPrismNewestFirst: Bool {
        didSet { defaults.set(photoPrismNewestFirst, forKey: Keys.photoPrismNewestFirst) }
    }

    /// The Immich library, with the same rules as PhotoPrism's: off by default, nothing asked to
    /// the server or the Keychain while it is off, address and API key kept.
    var useImmich: Bool {
        didSet { defaults.set(useImmich, forKey: Keys.useImmich) }
    }

    /// The Immich server on the local network, as typed; empty: none. Its API key is in the Keychain.
    var immichAddress: String {
        didSet { defaults.set(immichAddress, forKey: Keys.immichAddress) }
    }

    var immichAlbumOrder: PhotoServerAlbumOrder {
        didSet { defaults.set(immichAlbumOrder.rawValue, forKey: Keys.immichAlbumOrder) }
    }

    var immichNewestFirst: Bool {
        didSet { defaults.set(immichNewestFirst, forKey: Keys.immichNewestFirst) }
    }

    /// The captions, dates or frame drawn around the photos when printing (1.2); none by default.
    var sheetStyle: SheetStyle {
        didSet { defaults.set(sheetStyle.rawValue, forKey: Keys.sheetStyle) }
    }

    /// How the frames are shown in the frame strip (1.2): the selected photo in each frame, or a
    /// drawing of each frame.
    var frameThumbnails: FrameThumbnailStyle {
        didSet { defaults.set(frameThumbnails.rawValue, forKey: Keys.frameThumbnails) }
    }

    /// The month of the calendar frame (1 to 12) and its year.
    var calendarMonth: Int {
        didSet { defaults.set(calendarMonth, forKey: Keys.calendarMonth) }
    }

    /// The white border of a sheet of several photos, in millimetres: between the photos and at
    /// the edge of the sheet (2 mm each by default).
    var sheetGapBetween: Double {
        didSet { defaults.set(sheetGapBetween, forKey: Keys.sheetGapBetween) }
    }

    var sheetGapEdge: Double {
        didSet { defaults.set(sheetGapEdge, forKey: Keys.sheetGapEdge) }
    }

    /// The same in printer dots, kept within their ranges, with the margin of one photo per sheet.
    var sheetSpacing: PrintRaster.Spacing {
        var spacing = PrintRaster.Spacing(betweenMillimetres: sheetGapBetween, edgeMillimetres: sheetGapEdge)
        if hasPhotoMargin { spacing.margin = PhotoMargin(millimetres: photoMargin, extraBelow: photoMarginBelow) }
        return spacing
    }

    var calendarYear: Int {
        didSet { defaults.set(calendarYear, forKey: Keys.calendarYear) }
    }

    /// The scanner profile of the print validation, remembered between sessions.
    private(set) var scannerProfileBookmark: Data? {
        didSet { defaults.set(scannerProfileBookmark, forKey: Keys.scannerProfileBookmark) }
    }

    private(set) var scannerProfileName: String {
        didSet { defaults.set(scannerProfileName, forKey: Keys.scannerProfileName) }
    }

    /// What the user noted of the scanner's settings, for each scanner profile (by file name; "" for the
    /// scans read with the profile embedded in them).
    private var notesByScannerProfile: [String: String] {
        didSet { defaults.set(notesByScannerProfile, forKey: Keys.scannerNotes) }
    }

    /// The edition of the ColorChecker printed last from the check with the scanner.
    var checkerEdition: String {
        didSet { defaults.set(checkerEdition, forKey: Keys.checkerEdition) }
    }

    /// Whether the app looks for a newer release on GitHub by itself, at most once a day (on by
    /// default; "Check now" works either way).
    var checkForUpdates: Bool {
        didSet { defaults.set(checkForUpdates, forKey: Keys.checkForUpdates) }
    }

    /// When the app last asked GitHub for the releases (nil = never).
    var lastUpdateCheck: Date? {
        didSet { defaults.set(lastUpdateCheck, forKey: Keys.lastUpdateCheck) }
    }

    /// The release the user chose to skip ("" = none): not offered again by the automatic check.
    var skippedUpdateVersion: String {
        didSet { defaults.set(skippedUpdateVersion, forKey: Keys.skippedUpdateVersion) }
    }

    /// Interface theme: neutral grey by default (for judging colours); light or dark on request.
    var theme: AppTheme {
        didSet { defaults.set(theme.rawValue, forKey: Keys.theme) }
    }

    /// Interface language: English by default (see `AppLanguage` for the others).
    var language: AppLanguage {
        didSet {
            Localizer.shared.language = language
            defaults.set(language.rawValue, forKey: Keys.language)
        }
    }

    private(set) var profileBookmark: Data? {
        didSet { defaults.set(profileBookmark, forKey: Keys.profileBookmark) }
    }

    private(set) var profileDisplayName: String {
        didSet { defaults.set(profileDisplayName, forKey: Keys.profileDisplayName) }
    }

    /// Folder the corrected copies are saved to, remembered as a security-scoped bookmark.
    private(set) var saveFolderBookmark: Data? {
        didSet { defaults.set(saveFolderBookmark, forKey: Keys.saveFolderBookmark) }
    }

    private(set) var saveFolderDisplayName: String {
        didSet { defaults.set(saveFolderDisplayName, forKey: Keys.saveFolderDisplayName) }
    }

    /// Folder for the temporary corrected copies (nil = the system temporary folder).
    private(set) var temporaryFolderBookmark: Data? {
        didSet { defaults.set(temporaryFolderBookmark, forKey: Keys.temporaryFolderBookmark) }
    }

    private(set) var temporaryFolderDisplayName: String {
        didSet { defaults.set(temporaryFolderDisplayName, forKey: Keys.temporaryFolderDisplayName) }
    }

    /// Folder for the print queue and history (nil = the app's own folder in Application Support).
    private(set) var printRecordsFolderBookmark: Data? {
        didSet { defaults.set(printRecordsFolderBookmark, forKey: Keys.printRecordsFolderBookmark) }
    }

    private(set) var printRecordsFolderDisplayName: String {
        didSet { defaults.set(printRecordsFolderDisplayName, forKey: Keys.printRecordsFolderDisplayName) }
    }

    /// How many printed sheets are kept for printing again (the oldest are let go first); within
    /// `keptSheetsRange` (the Settings stepper keeps it there, the store clamps it too).
    var keptSheetsForReprint: Int {
        didSet { defaults.set(keptSheetsForReprint, forKey: Keys.keptSheetsForReprint) }
    }

    static let defaultKeptSheets = 15
    static let keptSheetsRange = 1...200

    @ObservationIgnored private var openPrintRecordsFolder: URL?
    /// The folder watched for photos received with AirDrop (Downloads), nil = not watched (1.1).
    private(set) var airDropFolderBookmark: Data? {
        didSet { defaults.set(airDropFolderBookmark, forKey: Keys.airDropFolderBookmark) }
    }

    private(set) var airDropFolderDisplayName: String {
        didSet { defaults.set(airDropFolderDisplayName, forKey: Keys.airDropFolderDisplayName) }
    }

    @ObservationIgnored private var openAirDropFolder: URL?

    /// Grows when the AirDrop folder is chosen or the option is turned off: the watch restarts on
    /// it. Not on the bookmark itself, which `airDropFolder()` renews when it is stale (a watch
    /// keyed on it restarted for ever, forgetting what it had seen).
    private(set) var airDropFolderChanges = 0

    /// The chosen temporary folder with its security-scoped access kept open for the whole run:
    /// the copies written there must stay readable for printing, saving and the Finder.
    @ObservationIgnored private var openTemporaryFolder: URL?

    private let defaults: UserDefaults

    private enum Keys {
        static let language = "language"
        static let theme = "interfaceTheme"
        static let simulatePaperWhite = "previewSimulatePaperWhite"
        static let previewMonitorBlack = "previewMonitorBlack"
        static let printerName = "selectedPrinterName"
        static let paperName = "selectedPaperName"
        static let renderingIntent = "renderingIntent"
        static let blackPointCompensation = "blackPointCompensation"
        static let outputFormat = "outputFormat"
        static let printFit = "printFit"
        static let hasPhotoMargin = "hasPhotoMargin"
        static let photoMargin = "photoMargin"
        static let photoMarginBelow = "photoMarginBelow"
        static let hidePrintNotice = "hidePrintNotice"
        static let asksSheetsLoaded = "asksSheetsLoaded"
        static let previewNeutralSurround = "previewNeutralSurround"
        static let photosPerSheet = "photosPerSheet"
        static let repeatEachPhoto = "repeatEachPhoto"
        static let printsWithBorder = "printsWithBorder"
        static let usePhotoPrism = "usePhotoPrism"
        static let reopenWork = "reopenWork"
        static let photoPrismAddress = "photoPrismAddress"
        static let photoPrismAlbumOrder = "photoPrismAlbumOrder"
        static let photoPrismNewestFirst = "photoPrismNewestFirst"
        static let useImmich = "useImmich"
        static let immichAddress = "immichAddress"
        static let immichAlbumOrder = "immichAlbumOrder"
        static let immichNewestFirst = "immichNewestFirst"
        static let sheetStyle = "sheetStyle"
        static let frameThumbnails = "frameThumbnails"
        static let calendarMonth = "calendarMonth"
        static let calendarYear = "calendarYear"
        static let sheetGapBetween = "sheetGapBetween"
        static let sheetGapEdge = "sheetGapEdge"
        static let scannerProfileBookmark = "scannerProfileBookmark"
        static let scannerProfileName = "scannerProfileName"
        static let scannerNotes = "scannerNotes"
        static let checkerEdition = "checkerEdition"
        static let checkForUpdates = "checkForUpdates"
        static let lastUpdateCheck = "lastUpdateCheck"
        static let skippedUpdateVersion = "skippedUpdateVersion"
        static let profileBookmark = "profileBookmark"
        static let profileDisplayName = "profileDisplayName"
        static let saveFolderBookmark = "saveFolderBookmark"
        static let saveFolderDisplayName = "saveFolderDisplayName"
        static let temporaryFolderBookmark = "temporaryFolderBookmark"
        static let printRecordsFolderBookmark = "printRecordsFolderBookmark"
        static let printRecordsFolderDisplayName = "printRecordsFolderDisplayName"
        static let keptSheetsForReprint = "keptSheetsForReprint"
        static let temporaryFolderDisplayName = "temporaryFolderDisplayName"
        static let airDropFolderBookmark = "airDropFolderBookmark"
        static let airDropFolderDisplayName = "airDropFolderDisplayName"
    }

    /// The Farbenwerk profile shipped inside the app (nil when running outside the app bundle, as in
    /// the tests): used whenever the user has not chosen another profile.
    let builtInProfileURL: URL?

    init(defaults: UserDefaults = .standard, builtInProfile: URL? = BuiltInProfile.url) {
        self.builtInProfileURL = builtInProfile
        self.defaults = defaults
        let language = AppLanguage(rawValue: defaults.string(forKey: Keys.language) ?? "") ?? .english
        self.language = language
        Localizer.shared.language = language
        self.selectedPrinterName = defaults.string(forKey: Keys.printerName) ?? ""
        self.selectedPaperName = defaults.string(forKey: Keys.paperName) ?? ""
        self.renderingIntent = RenderingIntent(rawValue: defaults.string(forKey: Keys.renderingIntent) ?? "") ?? .perceptual
        self.blackPointCompensation = defaults.object(forKey: Keys.blackPointCompensation) as? Bool ?? false
        self.outputFormat = OutputFormat(rawValue: defaults.string(forKey: Keys.outputFormat) ?? "") ?? .png
        self.printFit = PrintFit(rawValue: defaults.string(forKey: Keys.printFit) ?? "") ?? .fit
        self.hidePrintNotice = defaults.bool(forKey: Keys.hidePrintNotice)
        self.asksSheetsLoaded = defaults.object(forKey: Keys.asksSheetsLoaded) as? Bool ?? true
        self.theme = AppTheme(stored: defaults.string(forKey: Keys.theme))
        self.simulatePaperWhite = defaults.bool(forKey: Keys.simulatePaperWhite)
        self.previewMonitorBlack = defaults.bool(forKey: Keys.previewMonitorBlack)
        self.previewNeutralSurround = defaults.object(forKey: Keys.previewNeutralSurround) as? Bool ?? true
        self.photosPerSheet = SheetLayout(rawValue: defaults.integer(forKey: Keys.photosPerSheet)) ?? .one
        self.repeatEachPhoto = defaults.bool(forKey: Keys.repeatEachPhoto)
        self.printsWithBorder = defaults.bool(forKey: Keys.printsWithBorder)
        let photoPrismAddress = defaults.string(forKey: Keys.photoPrismAddress) ?? ""
        self.photoPrismAddress = photoPrismAddress
        if let chosen = defaults.object(forKey: Keys.usePhotoPrism) as? Bool {
            self.usePhotoPrism = chosen
        } else {
            // From a version without the switch: on for those who had connected a server (the
            // address and the app password are always saved together), written down so that
            // forgetting the server later does not turn it off.
            self.usePhotoPrism = !photoPrismAddress.isEmpty
            if !photoPrismAddress.isEmpty { defaults.set(true, forKey: Keys.usePhotoPrism) }
        }
        self.reopenWork = defaults.object(forKey: Keys.reopenWork) as? Bool ?? true
        self.photoPrismAlbumOrder = defaults.string(forKey: Keys.photoPrismAlbumOrder).flatMap(PhotoServerAlbumOrder.init(rawValue:)) ?? .date
        self.photoPrismNewestFirst = defaults.object(forKey: Keys.photoPrismNewestFirst) as? Bool ?? true
        self.useImmich = defaults.bool(forKey: Keys.useImmich)
        self.immichAddress = defaults.string(forKey: Keys.immichAddress) ?? ""
        self.immichAlbumOrder = defaults.string(forKey: Keys.immichAlbumOrder).flatMap(PhotoServerAlbumOrder.init(rawValue:)) ?? .date
        self.immichNewestFirst = defaults.object(forKey: Keys.immichNewestFirst) as? Bool ?? true
        self.sheetStyle = defaults.string(forKey: Keys.sheetStyle).flatMap(SheetStyle.init(rawValue:)) ?? .plain
        self.frameThumbnails = defaults.string(forKey: Keys.frameThumbnails).flatMap(FrameThumbnailStyle.init(rawValue:)) ?? .photo
        let today = Calendar(identifier: .gregorian).dateComponents([.year, .month], from: Date())
        let month = defaults.integer(forKey: Keys.calendarMonth)
        self.calendarMonth = (1...12).contains(month) ? month : (today.month ?? 1)
        let year = defaults.integer(forKey: Keys.calendarYear)
        self.calendarYear = year > 1900 ? year : (today.year ?? 2027)
        func millimetres(_ key: String, _ range: ClosedRange<Double>, standard: Double = 2) -> Double {
            guard let value = defaults.object(forKey: key) as? Double else { return standard }
            return min(max(value, range.lowerBound), range.upperBound)
        }
        self.sheetGapBetween = millimetres(Keys.sheetGapBetween, PrintRaster.Spacing.betweenRange)
        self.sheetGapEdge = millimetres(Keys.sheetGapEdge, PrintRaster.Spacing.edgeRange)
        self.hasPhotoMargin = defaults.bool(forKey: Keys.hasPhotoMargin)
        self.photoMargin = millimetres(Keys.photoMargin, PhotoMargin.widthRange, standard: PhotoMargin.standardWidth)
        self.photoMarginBelow = millimetres(Keys.photoMarginBelow, PhotoMargin.extraRange, standard: 0)
        self.scannerProfileBookmark = defaults.data(forKey: Keys.scannerProfileBookmark)
        self.scannerProfileName = defaults.string(forKey: Keys.scannerProfileName) ?? ""
        self.notesByScannerProfile = defaults.dictionary(forKey: Keys.scannerNotes) as? [String: String] ?? [:]
        self.checkerEdition = defaults.string(forKey: Keys.checkerEdition) ?? ReferenceSet.defaultID
        self.checkForUpdates = defaults.object(forKey: Keys.checkForUpdates) as? Bool ?? true
        self.lastUpdateCheck = defaults.object(forKey: Keys.lastUpdateCheck) as? Date
        self.skippedUpdateVersion = defaults.string(forKey: Keys.skippedUpdateVersion) ?? ""
        self.profileBookmark = defaults.data(forKey: Keys.profileBookmark)
        self.profileDisplayName = defaults.string(forKey: Keys.profileDisplayName) ?? ""
        self.saveFolderBookmark = defaults.data(forKey: Keys.saveFolderBookmark)
        self.saveFolderDisplayName = defaults.string(forKey: Keys.saveFolderDisplayName) ?? ""
        self.temporaryFolderBookmark = defaults.data(forKey: Keys.temporaryFolderBookmark)
        self.temporaryFolderDisplayName = defaults.string(forKey: Keys.temporaryFolderDisplayName) ?? ""
        self.printRecordsFolderBookmark = defaults.data(forKey: Keys.printRecordsFolderBookmark)
        self.printRecordsFolderDisplayName = defaults.string(forKey: Keys.printRecordsFolderDisplayName) ?? ""
        let kept = defaults.object(forKey: Keys.keptSheetsForReprint) as? Int ?? Self.defaultKeptSheets
        self.keptSheetsForReprint = min(max(kept, Self.keptSheetsRange.lowerBound), Self.keptSheetsRange.upperBound)
        self.airDropFolderBookmark = defaults.data(forKey: Keys.airDropFolderBookmark)
        self.airDropFolderDisplayName = defaults.string(forKey: Keys.airDropFolderDisplayName) ?? ""
    }

    /// Whether a printer profile is available: the one the user chose, or the built-in one.
    var hasProfile: Bool { profileBookmark != nil || builtInProfileURL != nil }

    /// Whether the built-in Farbenwerk profile is the one in use.
    var usesBuiltInProfile: Bool { profileBookmark == nil && builtInProfileURL != nil }

    /// The file name of the profile in use ("" when there is none).
    var activeProfileName: String {
        if profileBookmark != nil { return profileDisplayName }
        return builtInProfileURL == nil ? "" : BuiltInProfile.fileName
    }

    func chooseProfile(at url: URL) throws {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        profileBookmark = bookmark
        profileDisplayName = url.lastPathComponent
    }

    /// The bytes of the printer profile in use (chosen or built in), read with its sandbox access;
    /// nil when there is none.
    func readProfile() throws -> Data? {
        guard let url = try resolveProfileURL() else { return nil }
        return try url.withSecurityScope { try Data(contentsOf: $0) }
    }

    /// The profile the user chose, or else the built-in one; nil when there is neither.
    func resolveProfileURL() throws -> URL? {
        guard let profileBookmark else { return builtInProfileURL }
        var isStale = false
        let url = try URL(
            resolvingBookmarkData: profileBookmark,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        // The file was found: a bookmark that cannot be renewed now is no reason not to use it.
        if isStale { try? chooseProfile(at: url) }
        return url
    }

    func chooseSaveFolder(at url: URL) throws {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try url.bookmarkData(
            options: [.withSecurityScope],
            includingResourceValuesForKeys: nil,
            relativeTo: nil
        )
        saveFolderBookmark = bookmark
        saveFolderDisplayName = url.lastPathComponent
    }

    /// The remembered save folder, or nil if none is set. A stale bookmark is renewed.
    func resolveSaveFolderURL() throws -> URL? {
        guard let saveFolderBookmark else { return nil }
        var isStale = false
        let url = try URL(
            resolvingBookmarkData: saveFolderBookmark,
            options: [.withSecurityScope],
            relativeTo: nil,
            bookmarkDataIsStale: &isStale
        )
        if isStale { try? chooseSaveFolder(at: url) }
        return url
    }

    func clearSaveFolder() {
        saveFolderBookmark = nil
        saveFolderDisplayName = ""
    }

    func chooseTemporaryFolder(at url: URL) throws {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
        closeTemporaryFolder()
        temporaryFolderBookmark = bookmark
        temporaryFolderDisplayName = url.path
    }

    /// Back to the system temporary folder.
    func clearTemporaryFolder() {
        closeTemporaryFolder()
        temporaryFolderBookmark = nil
        temporaryFolderDisplayName = ""
    }

    /// The chosen temporary folder, opened for access, or nil when none is chosen. Throws when a
    /// folder is chosen but cannot be reached (deleted, disconnected drive).
    func temporaryFolder() throws -> URL? {
        guard let temporaryFolderBookmark else { return nil }
        if let openTemporaryFolder {
            // Deleted, or its disk disconnected, while the app is open: looked for again below.
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: openTemporaryFolder.path, isDirectory: &isDirectory), isDirectory.boolValue {
                return openTemporaryFolder
            }
            closeTemporaryFolder()
        }
        var isStale = false
        let url = try URL(resolvingBookmarkData: temporaryFolderBookmark, options: [.withSecurityScope],
                          relativeTo: nil, bookmarkDataIsStale: &isStale)
        var isDirectory: ObjCBool = false
        let opened = url.startAccessingSecurityScopedResource()
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            if opened { url.stopAccessingSecurityScopedResource() }
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        if isStale, let renewed = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            self.temporaryFolderBookmark = renewed
        }
        if opened { openTemporaryFolder = url }
        return url
    }

    /// Remembers the folder chosen for the print queue and history.
    func choosePrintRecordsFolder(at url: URL) throws {
        rememberPrintRecordsFolder(url, bookmark: try Self.folderBookmark(of: url))
    }

    /// What finds a chosen folder again at the next launch, for reading and writing.
    static func folderBookmark(of url: URL) throws -> Data {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
        return try url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil)
    }

    /// The same with its bookmark already made: this cannot fail once the sheets have been moved there.
    func rememberPrintRecordsFolder(_ url: URL, bookmark: Data) {
        closePrintRecordsFolder()
        printRecordsFolderBookmark = bookmark
        printRecordsFolderDisplayName = url.path
    }

    /// Back to the app's own folder.
    func clearPrintRecordsFolder() {
        closePrintRecordsFolder()
        printRecordsFolderBookmark = nil
        printRecordsFolderDisplayName = ""
    }

    /// The chosen folder for the print queue and history, opened for access (kept open for the
    /// whole run), or nil when none is chosen. Throws when it cannot be reached.
    func printRecordsFolder() throws -> URL? {
        guard let printRecordsFolderBookmark else { return nil }
        if let openPrintRecordsFolder { return openPrintRecordsFolder }
        var isStale = false
        let url = try URL(resolvingBookmarkData: printRecordsFolderBookmark, options: Bookmarks.launchResolution,
                          relativeTo: nil, bookmarkDataIsStale: &isStale)
        var isDirectory: ObjCBool = false
        let opened = url.startAccessingSecurityScopedResource()
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            if opened { url.stopAccessingSecurityScopedResource() }
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        if isStale, let renewed = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
            self.printRecordsFolderBookmark = renewed
        }
        if opened { openPrintRecordsFolder = url }
        return url
    }

    private func closePrintRecordsFolder() {
        openPrintRecordsFolder?.stopAccessingSecurityScopedResource()
        openPrintRecordsFolder = nil
    }

    /// Starts watching `url` (the folder AirDrop saves to) for received photos.
    func chooseAirDropFolder(at url: URL) throws {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
        let bookmark = try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                            includingResourceValuesForKeys: nil, relativeTo: nil)
        closeAirDropFolder()
        airDropFolderBookmark = bookmark
        airDropFolderDisplayName = url.path
        airDropFolderChanges += 1
    }

    /// Stops watching for photos received with AirDrop.
    func clearAirDropFolder() {
        closeAirDropFolder()
        airDropFolderBookmark = nil
        airDropFolderDisplayName = ""
        airDropFolderChanges += 1
    }

    /// The watched AirDrop folder, opened for (read) access for the whole run, or nil when none
    /// is chosen. Throws when it cannot be reached.
    func airDropFolder() throws -> URL? {
        guard let airDropFolderBookmark else { return nil }
        if let openAirDropFolder { return openAirDropFolder }
        var isStale = false
        let url = try URL(resolvingBookmarkData: airDropFolderBookmark, options: Bookmarks.launchResolution,
                          relativeTo: nil, bookmarkDataIsStale: &isStale)
        let opened = url.startAccessingSecurityScopedResource()
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            if opened { url.stopAccessingSecurityScopedResource() }
            throw CocoaError(.fileNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
        }
        if isStale, let renewed = try? url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                                                        includingResourceValuesForKeys: nil, relativeTo: nil) {
            self.airDropFolderBookmark = renewed
        }
        if opened { openAirDropFolder = url }
        return url
    }

    private func closeAirDropFolder() {
        openAirDropFolder?.stopAccessingSecurityScopedResource()
        openAirDropFolder = nil
    }

    private func closeTemporaryFolder() {
        openTemporaryFolder?.stopAccessingSecurityScopedResource()
        openTemporaryFolder = nil
    }

    /// Forgets the chosen profile: the built-in one, when present, is used again.
    func clearProfile() {
        profileBookmark = nil
        profileDisplayName = ""
    }

    // MARK: Scanner profile (print validation)

    /// Remembers a scanner profile: proposed in every new validation session.
    func rememberScannerProfile(bookmark: Data?, name: String?) {
        scannerProfileBookmark = bookmark
        scannerProfileName = bookmark == nil ? "" : (name ?? "")
    }

    func chooseScannerProfile(at url: URL) throws {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        rememberScannerProfile(bookmark: try Bookmarks.make(url), name: url.lastPathComponent)
    }

    func clearScannerProfile() {
        rememberScannerProfile(bookmark: nil, name: nil)
    }

    /// The settings noted for a scanner profile, to be repeated for every scan read with it.
    func scannerNotes(for profile: String) -> String {
        notesByScannerProfile[profile] ?? (profile.lowercased() == Self.ownersScannerProfile ? Self.ownersScannerNotes : "")
    }

    func setScannerNotes(_ text: String, for profile: String) { notesByScannerProfile[profile] = text }

    /// The owner's own profile starts with the settings it was made with (Documentation/PHYSICAL_VALIDATION.md,
    /// 2026-11-28), in the words of VueScan; any other starts empty.
    static let ownersScannerProfile = "cc.icc"
    static let ownersScannerNotes = """
        Canon CanoScan 8800F, VueScan 9.8
        Input: Media Color, 48 bit, 300 dpi, Auto skew off, Rotation None
        Filter: all off (Infrared clean, Restore colors, Restore fading, Grain reduction, Sharpen)
        Color: Color balance None, Curve low 0.25, Curve high 0.75, Brightness 1 (red, green and blue 1), \
        Scanner color space Built-in, Output color space ProPhoto RGB
        Output: TIFF 48 bit RGB, TIFF profile on, compression Off or Standard
        Profile: ArgyllCMS from a scan of the ColorChecker with these settings (scanin -v -dipn, colprof -v -qm -as)
        """

    /// The remembered scanner profile's file, or nil.
    func resolveScannerProfileURL() -> URL? {
        Bookmarks.resolve(scannerProfileBookmark)
    }
}
