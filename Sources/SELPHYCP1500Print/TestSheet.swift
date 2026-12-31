import AppKit
import CoreGraphics
import CoreText
import Foundation

/// Four versions of a photo on one Postcard (2.3), to choose its adjustments on paper rather than on the display.
/// What is kept are the whole adjustments of each version: choosing one gives the photo back exactly that.
struct TestSheet: Codable, Equatable, Sendable {
    enum Kind: String, Codable, CaseIterable, Identifiable, Sendable {
        case light, temperature, both

        var id: String { rawValue }
        var controls: [PhotoAdjustments.Control] {
            switch self {
            case .light: [.exposure]
            case .temperature: [.temperature]
            case .both: [.exposure, .temperature]
            }
        }
    }

    /// Between two versions, in the units of each control: smaller steps would be lost among the differences from one
    /// corner of a sheet to the other.
    static let exposureStep = 4, temperatureStep = 50

    var kind: Kind
    var versions: [PhotoAdjustments]
    var made: Date
    /// How the versions were converted: with other settings the photo prints with other colours.
    var intent: String
    var profile: String
    /// As it was set (nil: a sheet made before this was kept).
    var blackPointCompensation: Bool? = nil

    /// Whether a photo printed with these settings comes out as on the sheet.
    func isMade(intent: RenderingIntent, blackPointCompensation: Bool, profile: String) -> Bool {
        guard self.intent == intent.rawValue, self.profile == profile else { return false }
        // The built-in profile (ICC v4) always has it but with Relative colorimetric, whatever is set.
        if profile == BuiltInProfile.fileName, intent != .relativeColorimetric { return true }
        return (self.blackPointCompensation ?? blackPointCompensation) == blackPointCompensation
    }

    /// The four versions around the adjustments a photo has now, which are always one of them. Near the end of a
    /// control the steps go the other way.
    static func versions(_ kind: Kind, around now: PhotoAdjustments) -> [PhotoAdjustments] {
        func changed(_ control: PhotoAdjustments.Control, by offset: Int, in version: PhotoAdjustments? = nil) -> PhotoAdjustments {
            var version = version ?? now
            version[control] = now[control] + offset
            return version
        }
        func four(_ control: PhotoAdjustments.Control, step: Int) -> [PhotoAdjustments] {
            // One step less than now, now, and two more; moved until all of them fit.
            var first = -1
            while now[control] + (first + 3) * step > control.limit { first -= 1 }
            while now[control] + first * step < -control.limit { first += 1 }
            return (first..<first + 4).map { changed(control, by: $0 * step) }
        }
        switch kind {
        case .light: return four(.exposure, step: exposureStep)
        case .temperature: return four(.temperature, step: temperatureStep)
        case .both:
            let light = now[.exposure] + exposureStep > PhotoAdjustments.Control.exposure.limit ? -exposureStep : exposureStep
            let warmth = now[.temperature] + temperatureStep > PhotoAdjustments.Control.temperature.limit ? -temperatureStep : temperatureStep
            let lighter = changed(.exposure, by: light)
            return [now, lighter, changed(.temperature, by: warmth), changed(.temperature, by: warmth, in: lighter)]
        }
    }

    /// The values a version differs by, as written under it.
    func label(_ index: Int) -> String { Self.label(versions[index], kind) }

    static func label(_ version: PhotoAdjustments, _ kind: Kind) -> String {
        let separator = Localizer.shared.language.locale.decimalSeparator ?? "."
        return kind.controls.map { control in
            let value = control.text(version[control], decimalSeparator: separator)
            return control == .exposure ? value + " EV" : "\(control.title) \(value)"
        }.joined(separator: " · ")
    }

    // MARK: The sheet

    /// Where each version goes on the Postcard as the photo is looked at, and the line of text under it, in dots. All of
    /// it at least 5 mm from the edge of the paper: clear of what a borderless print loses, and of the white border.
    static func places(photoWidth: Int, photoHeight: Int) -> (width: Int, height: Int, photos: [PrintRaster.PixelRect], labels: [PrintRaster.PixelRect]) {
        let across = photoWidth > photoHeight
        let width = across ? PrintRaster.postcardHeight : PrintRaster.postcardWidth
        let height = across ? PrintRaster.postcardWidth : PrintRaster.postcardHeight
        let edge = 60, gap = 30, text = 46, space = 8
        let cellWidth = (width - 2 * edge - gap) / 2, cellHeight = (height - 2 * edge - gap) / 2
        let box = PrintRaster.PixelRect(x: 0, y: 0, width: cellWidth, height: cellHeight - text - space)
        let size = PrintRaster.placedSize(width: photoWidth, height: photoHeight, area: box, fit: .fit)
        var photos: [PrintRaster.PixelRect] = [], labels: [PrintRaster.PixelRect] = []
        for index in 0..<4 {
            let x = edge + (index % 2) * (cellWidth + gap), y = edge + (index / 2) * (cellHeight + gap)
            let top = y + (box.height - size.height) / 2
            photos.append(.init(x: x + (cellWidth - size.width) / 2, y: top, width: size.width, height: size.height))
            labels.append(.init(x: x, y: top + size.height + space, width: cellWidth, height: text))
        }
        return (width, height, photos, labels)
    }

    /// The whole Postcard, upright, in the values sent to the printer, and whether the photo lies across it. One version at a time is worked out, from a
    /// reduced photo still larger than its place.
    static func make(photo url: URL, versions: [PhotoAdjustments], labels: [String], printerICC: Data, intent: RenderingIntent,
                     blackPointCompensation: Bool, stop: StopFlag? = nil) throws -> (sheet: PrintRaster.Bitmap, isAcross: Bool) {
        let original = try url.withSecurityScope { try ColorCorrectionService.loadSource(from: $0, maxDimension: 1700) }
        let (photoWidth, photoHeight) = ColorCorrectionService.orientedSize(width: original.width, height: original.height, orientation: original.orientation)
        let places = places(photoWidth: photoWidth, photoHeight: photoHeight)
        var sheet = try written(labels, in: places.labels, width: places.width, height: places.height)
        for (version, place) in zip(versions, places.photos) {
            if stop?.isRaised == true { throw CancellationError() }
            // As the copies are made: without adjustments, straight from the photo's own profile.
            var photo = original
            try ColorCorrectionService.adjust(&photo, by: version)
            let transform = try ColorCorrectionService.ColorTransform(sourceICC: photo.embeddedICC, printerICC: printerICC, intent: intent,
                                                                      blackPointCompensation: blackPointCompensation)
            let dots = try ColorCorrectionService.convertRGBX16Pixels(photo.pixels, width: photo.width, height: photo.height,
                                                                      transform: transform, orientation: photo.orientation)
            let picture = PrintRaster.Bitmap(width: photoWidth, height: photoHeight, pixels: [UInt8](dots))
            sheet.paste(try PrintRaster.resampled(picture, width: place.width, height: place.height), x: place.x, y: place.y)
        }
        let isAcross = places.width > places.height
        return (isAcross ? PrintRaster.turned(sheet) : sheet, isAcross)
    }

    /// A white sheet with the number and the values of each version, in black, as large as they fit.
    private static func written(_ labels: [String], in boxes: [PrintRaster.PixelRect], width: Int, height: Int) throws -> PrintRaster.Bitmap {
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: PrintRaster.outputSpace,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else {
            throw ColorCorrectionService.CorrectionError.bitmapContext
        }
        context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setAllowsFontSmoothing(false)
        context.setShouldSmoothFonts(false)
        func line(_ text: String, _ size: CGFloat) -> CTLine {
            let attributes: [NSAttributedString.Key: Any] = [
                .init(kCTFontAttributeName as String): CTFontCreateWithName("Helvetica-Bold" as CFString, size, nil),
                .init(kCTForegroundColorAttributeName as String): CGColor(srgbRed: 0.15, green: 0.15, blue: 0.15, alpha: 1)]
            return CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        }
        for (index, (label, box)) in zip(labels, boxes).enumerated() {
            let text = "\(index + 1)   \(label)"
            var size: CGFloat = 38
            while size > 12, CTLineGetTypographicBounds(line(text, size), nil, nil, nil) > Double(box.width) { size -= 1 }
            let made = line(text, size)
            let length = CTLineGetTypographicBounds(made, nil, nil, nil)
            context.textPosition = CGPoint(x: Double(box.x) + (Double(box.width) - length) / 2, y: Double(height - box.y - box.height) + 12)
            CTLineDraw(made, context)
        }
        guard let image = context.makeImage() else { throw ColorCorrectionService.CorrectionError.bitmapContext }
        return try PrintRaster.bitmap(from: image)
    }

    /// The sheet as it will look on paper, the way the photo is looked at.
    static func preview(_ sheet: PrintRaster.Bitmap, across: Bool, printerICC: Data, display: PreviewService.Display?) throws -> CGImage {
        let upright = across ? PrintRaster.turnedClockwise(sheet) : sheet
        let transform = try PreviewService.PreviewTransform(printerICC: printerICC, displayICC: display?.iccData, simulatePaperWhite: false,
                                                            blackPointCompensation: false)
        let shown = transform.render(rgbx: Data(upright.pixels), width: upright.width, height: upright.height, countOutOfGamut: false).pixels
        return try ColorCorrectionService.makeImage(rgbx: shown, width: upright.width, height: upright.height,
                                                    colorSpace: display?.colorSpace ?? PrintRaster.outputSpace)
    }
}

extension TestSheet.Kind {
    var title: String {
        switch self {
        case .light: tr("Exposure")
        case .temperature: tr("Temperature")
        case .both: tr("Both")
        }
    }
}

extension PrintQueueModel {
    /// Puts the test sheet of a photo in the queue, or prints it at once, and remembers its versions for the photo.
    /// Returns what to say of it where it was asked for (nil: nothing, it is on its way): the print itself speaks in the window of the queue.
    func addTestSheet(of photo: URL, _ test: TestSheet, sheet: PrintRaster.Bitmap, blackPointCompensation: Bool, printing: Bool,
                      settings: AppSettings, in window: NSWindow?) async -> PrintReport.Message? {
        let withBorder = settings.printsWithBorder
        // The same way to the paper as the ColorChecker. Neither the photo's place in PhotoPrism or Immich nor the check
        // with the scanner goes with it: this is not a print of the photo.
        let (raster, area) = CheckerSheet.raster(sheet, withBorder: withBorder)
        var record = PrintRecord(title: trf("Test sheet: %@", photo.lastPathComponent), photos: [photo.lastPathComponent], intent: test.intent,
                                 blackPointCompensation: blackPointCompensation, profile: test.profile, layout: SheetLayout.one.rawValue,
                                 fit: PrintFit.fit.rawValue, printer: printService.proposedPrinter(remembered: settings.printChoice),
                                 paper: withBorder ? PrinterSetup.borderedPostcard : PrinterSetup.borderlessPostcard, area: area,
                                 created: test.made, state: .queued)
        if withBorder { record.withBorder = true }
        let id: PrintRecord.ID
        do {
            id = try await store.add(record, writing: raster).id
        } catch {
            return .init(text: error.localizedDescription, kind: .error)
        }
        guard printing else {
            PhotoEdits.shared.setTestSheet(test, for: photo)
            return .init(text: tr("The test sheet is in the print queue (Window > Print Queue and History)."), kind: .success)
        }
        await printQueue([id], settings: settings, in: window)
        // (Still at work: with another print, which has the status line.)
        let said = statusKind == .progress ? nil : status.map { PrintReport.Message(text: $0, kind: statusKind) }
        guard store.record(id)?.state == .queued else {
            PhotoEdits.shared.setTestSheet(test, for: photo)
            return statusKind == .warning || statusKind == .error ? said : nil
        }
        // Not printed, or saved as a PDF: nothing is left waiting that the user did not queue.
        store.remove([id])
        return said
    }
}
