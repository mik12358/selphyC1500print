import Accelerate
import CoreGraphics
import Foundation

/// The picture as the printer receives it: one 8-bit sRGB pixel per printer dot.
///
/// The SELPHY CP1500 reports (AirPrint, IPP printer attributes) a single resolution, 300 dpi, and
/// takes 8-bit sRGB raster only. macOS turns the print job into that raster; if the picture's
/// pixels do not fall on the printer's dots, the system resamples it with its own filter. So the
/// app hands over a picture already at the printer's resolution, placed on whole dots from the
/// top-left corner of the sheet: the system then copies it dot for dot.
/// - A picture that already has the size of the printable area (the corrected copies of the
///   chart and the validation sheets, 1181 x 1748 for the borderless Postcard) is sent unchanged.
/// - Any other size is resampled here, once, with Lanczos in linear light.
/// - The borderless Postcard of the SELPHY is printed past the paper: the sheet, laid out on the paper,
///   is made at the size of the printer's own raster, its edges continued (BorderlessRaster).
/// - A landscape picture on a portrait sheet is turned a quarter turn (losslessly) instead of
///   asking the print system to rotate the page.
enum PrintRaster {
    static let dpi: CGFloat = 300
    static let pixelsPerPoint: CGFloat = dpi / 72

    /// The borderless Postcard (100 x 148 mm) in printer dots, portrait.
    static let postcardWidth = 1181, postcardHeight = 1748

    /// 8-bit RGBX pixels (the fourth byte is unused, always 255), rows from the top.
    struct Bitmap: Equatable, Sendable {
        var width: Int
        var height: Int
        var pixels: [UInt8]

        init(width: Int, height: Int, pixels: [UInt8]) {
            precondition(pixels.count == width * height * 4)
            self.width = width
            self.height = height
            self.pixels = pixels
        }

        /// A white bitmap (white is no ink on the SELPHY).
        init(white width: Int, _ height: Int) {
            self.init(width: width, height: height, pixels: [UInt8](repeating: 255, count: width * height * 4))
        }

        var isLandscape: Bool { width > height }

        /// Copies `picture` with its top-left corner at (x, y); what falls outside is cut off.
        mutating func paste(_ picture: Bitmap, x offsetX: Int, y offsetY: Int) {
            let firstX = max(0, offsetX), lastX = min(width, offsetX + picture.width)
            let firstY = max(0, offsetY), lastY = min(height, offsetY + picture.height)
            guard firstX < lastX, firstY < lastY else { return }
            let rowBytes = (lastX - firstX) * 4
            let sheetWidth = self.width
            picture.pixels.withUnsafeBufferPointer { src in
                pixels.withUnsafeMutableBufferPointer { dst in
                    for y in firstY..<lastY {
                        let s = ((y - offsetY) * picture.width + (firstX - offsetX)) * 4
                        let d = (y * sheetWidth + firstX) * 4
                        UnsafeMutableRawPointer(dst.baseAddress! + d).copyMemory(from: src.baseAddress! + s, byteCount: rowBytes)
                    }
                }
            }
        }

        /// Puts back what was under `rect` (`paper`, a picture of the same size) outside its rounded corners, in part for the dots on
        /// the curve: white on a print, the colour of the paper in a preview that simulates it.
        mutating func roundCorners(of rect: PixelRect, radius: CGFloat, paper: Bitmap) {
            let r = Double(radius), reach = Int(r.rounded(.up))
            guard reach > 0, reach * 2 <= min(rect.width, rect.height), rect.x >= 0, rect.y >= 0,
                  rect.x + rect.width <= width, rect.y + rect.height <= height, paper.width == width, paper.height == height else { return }
            for j in 0..<reach {
                for i in 0..<reach {
                    // From the centre of the corner's circle to the middle of the dot.
                    let dx = r - Double(i) - 0.5, dy = r - Double(j) - 0.5
                    guard dx > 0, dy > 0 else { continue }
                    let outside = min(1, max(0, (dx * dx + dy * dy).squareRoot() - r + 0.5))
                    guard outside > 0 else { continue }
                    for (x, y) in [(rect.x + i, rect.y + j), (rect.x + rect.width - 1 - i, rect.y + j),
                                   (rect.x + i, rect.y + rect.height - 1 - j), (rect.x + rect.width - 1 - i, rect.y + rect.height - 1 - j)] {
                        let at = (y * width + x) * 4
                        for channel in at..<(at + 3) {
                            pixels[channel] = UInt8((Double(pixels[channel]) * (1 - outside) + Double(paper.pixels[channel]) * outside).rounded())
                        }
                    }
                }
            }
        }
    }

    /// A rectangle of whole printer dots, from the top-left corner of the sheet.
    struct PixelRect: Equatable, Sendable, Codable {
        var x: Int, y: Int, width: Int, height: Int
    }

    /// The colour space the print raster is tagged with: the profile macOS itself uses for an
    /// AirPrint colour printer (the queue's PPD names "/System/Library/ColorSync/Profiles/sRGB
    /// Profile.icc"), so that no conversion happens on the way; the system sRGB if it cannot be read.
    static let outputSpace: CGColorSpace = {
        let url = URL(fileURLWithPath: "/System/Library/ColorSync/Profiles/sRGB Profile.icc")
        if let data = try? Data(contentsOf: url), let space = CGColorSpace(iccData: data as CFData) { return space }
        return CGColorSpace(name: CGColorSpace.sRGB)!
    }()

    /// Whether `space` holds sRGB values (by name, or the same ICC data as one of the sRGB profiles).
    static func isSRGB(_ space: CGColorSpace?) -> Bool {
        guard let space else { return false }
        if space.name == CGColorSpace.sRGB { return true }
        guard let data = space.copyICCData() as Data? else { return false }
        return data == (outputSpace.copyICCData() as Data?)
            || data == (CGColorSpace(name: CGColorSpace.sRGB)?.copyICCData() as Data?)
    }

    // MARK: Geometry

    /// The printable area of the sheet in whole dots: the imageable area (points, origin at the
    /// bottom-left, as NSPrintInfo gives it) shrunk to the dots it fully covers.
    static func printableArea(paper: CGSize, imageable: CGRect) -> PixelRect {
        let tolerance: CGFloat = 0.01
        let left = Int((imageable.minX * pixelsPerPoint - tolerance).rounded(.up))
        let right = Int((imageable.maxX * pixelsPerPoint + tolerance).rounded(.down))
        let top = Int(((paper.height - imageable.maxY) * pixelsPerPoint - tolerance).rounded(.up))
        let bottom = Int(((paper.height - imageable.minY) * pixelsPerPoint + tolerance).rounded(.down))
        return PixelRect(x: max(0, left), y: max(0, top), width: max(1, right - max(0, left)), height: max(1, bottom - max(0, top)))
    }

    /// Where `area` lies on a sheet of `paper` points, in points with the origin at the bottom-left.
    static func pointRect(of area: PixelRect, paper: CGSize) -> CGRect {
        let k = 1 / pixelsPerPoint
        return CGRect(x: CGFloat(area.x) * k, y: paper.height - CGFloat(area.y + area.height) * k,
                      width: CGFloat(area.width) * k, height: CGFloat(area.height) * k)
    }

    /// The size of the picture once placed in an area (after the quarter turn, if any).
    static func placedSize(width: Int, height: Int, area: PixelRect, fit: PrintFit) -> (width: Int, height: Int) {
        let scaleX = Double(area.width) / Double(width)
        let scaleY = Double(area.height) / Double(height)
        let scale = fit == .fit ? min(scaleX, scaleY) : max(scaleX, scaleY)
        var w = max(1, Int((Double(width) * scale).rounded()))
        var h = max(1, Int((Double(height) * scale).rounded()))
        if fit == .fit { w = min(w, area.width); h = min(h, area.height) } else { w = max(w, area.width); h = max(h, area.height) }
        return (w, h)
    }

    /// Whether the picture is turned a quarter turn to lie like the area.
    static func needsTurn(width: Int, height: Int, area: PixelRect) -> Bool {
        width != height && area.width != area.height && (width > height) != (area.width > area.height)
    }

    /// Where one photo goes in the printable area, and whether it is turned to lie like it: centred, or
    /// with `.fill` where `position` (on the photo's own axes) puts the crop; with a margin, whole and
    /// centred in what the margin leaves.
    static func placement(width: Int, height: Int, area: PixelRect, fit: PrintFit, position: CropPosition = .centre,
                          margin: PhotoMargin? = nil) -> (turned: Bool, rect: PixelRect) {
        let turn = needsTurn(width: width, height: height, area: area)
        let window = margin?.window(in: area, turned: turn) ?? PixelRect(x: 0, y: 0, width: area.width, height: area.height)
        let size = placedSize(width: turn ? height : width, height: turn ? width : height, area: window, fit: margin == nil ? fit : .fit)
        let p = fit == .fill && margin == nil ? (turn ? position.turned : position) : .centre
        // A negative offset (fill) crops the overflow.
        return (turn, PixelRect(x: window.x + CropPosition.offset(area: window.width, placed: size.width, fraction: p.x),
                                y: window.y + CropPosition.offset(area: window.height, placed: size.height, fraction: p.y),
                                width: size.width, height: size.height))
    }

    // MARK: Pixels

    /// The picture as 8-bit sRGB values. A picture already holding sRGB values is read without any
    /// colour conversion; any other is converted to sRGB by ColorSync.
    static func bitmap(from image: CGImage) throws -> Bitmap {
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 255, count: width * height * 4)
        let drawn: Bool = pixels.withUnsafeMutableBytes { raw in
            guard let context = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                space: outputSpace, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return false }
            context.interpolationQuality = .none
            context.setBlendMode(.copy)
            let source = isSRGB(image.colorSpace) ? (image.copy(colorSpace: outputSpace) ?? image) : image
            context.draw(source, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        guard drawn else { throw ColorCorrectionService.CorrectionError.bitmapContext }
        for index in stride(from: 3, to: pixels.count, by: 4) { pixels[index] = 255 }
        return Bitmap(width: width, height: height, pixels: pixels)
    }

    static func image(from bitmap: Bitmap, space: CGColorSpace = outputSpace) throws -> CGImage {
        guard let provider = CGDataProvider(data: Data(bitmap.pixels) as CFData),
              let image = CGImage(
                width: bitmap.width, height: bitmap.height, bitsPerComponent: 8, bitsPerPixel: 32,
                bytesPerRow: bitmap.width * 4, space: space,
                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
        else { throw ColorCorrectionService.CorrectionError.bitmapContext }
        return image
    }

    /// A quarter turn counter-clockwise: the top of the picture goes to the left edge.
    static func turned(_ bitmap: Bitmap) -> Bitmap {
        let w = bitmap.width, h = bitmap.height
        var out = [UInt8](repeating: 255, count: w * h * 4)
        bitmap.pixels.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                for y in 0..<h {
                    for x in 0..<w {
                        // (x, y) goes to (y, w - 1 - x) on the turned picture, which is h wide.
                        let s = (y * w + x) * 4, d = ((w - 1 - x) * h + y) * 4
                        dst[d] = src[s]; dst[d + 1] = src[s + 1]; dst[d + 2] = src[s + 2]
                    }
                }
            }
        }
        return Bitmap(width: h, height: w, pixels: out)
    }

    /// A quarter turn clockwise, in one pass: what three `turned` give, without the two copies
    /// between them (a whole sheet is 8 MB).
    static func turnedClockwise(_ bitmap: Bitmap) -> Bitmap {
        let w = bitmap.width, h = bitmap.height
        var out = [UInt8](repeating: 255, count: w * h * 4)
        bitmap.pixels.withUnsafeBufferPointer { src in
            out.withUnsafeMutableBufferPointer { dst in
                for y in 0..<h {
                    for x in 0..<w {
                        // (x, y) goes to (h - 1 - y, x) on the turned picture, which is h wide.
                        let s = (y * w + x) * 4, d = (x * h + (h - 1 - y)) * 4
                        dst[d] = src[s]; dst[d + 1] = src[s + 1]; dst[d + 2] = src[s + 2]
                    }
                }
            }
        }
        return Bitmap(width: h, height: w, pixels: out)
    }

    static let toLinear: [Float] = (0..<256).map { value in
        let c = Float(value) / 255
        return c <= 0.04045 ? c / 12.92 : powf((c + 0.055) / 1.055, 2.4)
    }

    static func toSRGB8(_ linear: Float) -> UInt8 {
        let c = min(max(linear, 0), 1)
        let encoded = c <= 0.0031308 ? c * 12.92 : 1.055 * powf(c, 1 / 2.4) - 0.055
        return UInt8((encoded * 255).rounded())
    }

    /// Runs `work` on parts of `0..<count` at the same time, one per processor. For loops whose steps do not depend on each
    /// other: the result is the same, to the bit, however the count is divided.
    static func inParallel(_ count: Int, parts requested: Int? = nil, _ work: @Sendable (Range<Int>) -> Void) {
        let parts = max(1, min(requested ?? ProcessInfo.processInfo.activeProcessorCount, count))
        guard parts > 1 else { return work(0..<count) }
        DispatchQueue.concurrentPerform(iterations: parts) { part in work(count * part / parts..<count * (part + 1) / parts) }
    }

    /// Resamples to `width` x `height` with Lanczos (vImage high-quality resampling) in linear
    /// light, one channel at a time to keep the memory of a large photo low.
    static func resampled(_ bitmap: Bitmap, width: Int, height: Int) throws -> Bitmap {
        try resampled(bitmap, turningFirst: false, width: width, height: height)
    }

    /// The same as `resampled(turned(bitmap), width:height:)`, dot for dot, without making the
    /// turned picture at full size first: the quarter turn is applied while each channel is read.
    static func resampled(_ bitmap: Bitmap, turningFirst turn: Bool, width: Int, height: Int) throws -> Bitmap {
        let sourceWidth = turn ? bitmap.height : bitmap.width
        let sourceHeight = turn ? bitmap.width : bitmap.height
        if sourceWidth == width && sourceHeight == height { return turn ? turned(bitmap) : bitmap }
        let sourceCount = sourceWidth * sourceHeight
        let targetCount = width * height
        var out = [UInt8](repeating: 255, count: targetCount * 4)
        var plane = [Float](repeating: 0, count: sourceCount)
        var scaled = [Float](repeating: 0, count: targetCount)
        let table = Self.toLinear
        for channel in 0..<3 {
            bitmap.pixels.withUnsafeBufferPointer { src in
                table.withUnsafeBufferPointer { lut in
                    plane.withUnsafeMutableBufferPointer { target in
                        // Each part writes only its own values, and the buffers outlive the parts.
                        nonisolated(unsafe) let src = src, lut = lut, dst = target
                        if turn {
                            // As `turned`: (x, y) goes to (y, w - 1 - x) on the turned picture, h wide; a row of it is a column here.
                            let w = bitmap.width, h = bitmap.height
                            inParallel(w) { columns in
                                for y in 0..<h {
                                    for x in columns { dst[(w - 1 - x) * h + y] = lut[Int(src[(y * w + x) * 4 + channel])] }
                                }
                            }
                        } else {
                            inParallel(sourceCount) { for index in $0 { dst[index] = lut[Int(src[index * 4 + channel])] } }
                        }
                    }
                }
            }
            let status: vImage_Error = plane.withUnsafeMutableBytes { planeBytes in
                scaled.withUnsafeMutableBytes { scaledBytes in
                    var source = vImage_Buffer(data: planeBytes.baseAddress, height: vImagePixelCount(sourceHeight),
                                               width: vImagePixelCount(sourceWidth), rowBytes: sourceWidth * 4)
                    var target = vImage_Buffer(data: scaledBytes.baseAddress, height: vImagePixelCount(height),
                                               width: vImagePixelCount(width), rowBytes: width * 4)
                    return vImageScale_PlanarF(&source, &target, nil, vImage_Flags(kvImageHighQualityResampling))
                }
            }
            guard status == kvImageNoError else { throw ColorCorrectionService.CorrectionError.bitmapContext }
            scaled.withUnsafeBufferPointer { src in
                out.withUnsafeMutableBufferPointer { target in
                    nonisolated(unsafe) let src = src, dst = target
                    inParallel(targetCount) { for index in $0 { dst[index * 4 + channel] = toSRGB8(src[index]) } }
                }
            }
        }
        return Bitmap(width: width, height: height, pixels: out)
    }

    /// The printable area filled with the picture: turned if it lies the other way, resampled to
    /// the placed size only if that differs from its own, on whole dots; white elsewhere.
    ///
    /// With `borderless`, the printer's own raster of a borderless sheet: the same on the paper, its
    /// edges continued past it (BorderlessRaster).
    static func render(_ source: Bitmap, area: PixelRect, fit: PrintFit, position: CropPosition = .centre,
                       margin: PhotoMargin? = nil, borderless: BorderlessRaster? = nil) throws -> Bitmap {
        let (turn, onPaper) = placement(width: source.width, height: source.height, area: area, fit: fit, position: position, margin: margin)
        let rect = borderless?.placed(onPaper) ?? onPaper
        // Turned while it is resampled: no full-size turned copy of a large photo.
        let placed = try resampled(source, turningFirst: turn, width: rect.width, height: rect.height)
        var sheet = Bitmap(white: borderless?.width ?? area.width, borderless?.height ?? area.height)
        sheet.paste(placed, x: rect.x, y: rect.y)
        if borderless != nil {
            // Where the photo reaches the edge of the paper, it goes on past it.
            sheet.continueEdges(of: rect, left: onPaper.x <= 0, right: onPaper.x + onPaper.width >= area.width,
                                top: onPaper.y <= 0, bottom: onPaper.y + onPaper.height >= area.height)
        }
        return sheet
    }

    // MARK: Several photos per sheet

    /// The white border between the photos of a sheet and around them: 2 mm (24 dots). Around
    /// them too, because a borderless print loses a little of each edge.
    static let sheetGap = 24

    /// The white border of a sheet of several photos, in dots: between the photos and at the
    /// edge of the sheet (owner's choice, 2026-12-09: two values; 2 mm each by default). With one
    /// photo per sheet and no frame, the margin around it, if one was chosen.
    struct Spacing: Equatable, Sendable {
        var between: Int = sheetGap
        var edge: Int = sheetGap
        var margin: PhotoMargin? = nil

        static let standard = Spacing()
        /// Between the photos: 0 to 10 mm; at the edge: 2 to 10 mm (a borderless print loses a
        /// little of each edge). Steps of half a millimetre.
        static let betweenRange: ClosedRange<Double> = 0...10
        static let edgeRange: ClosedRange<Double> = 2...10

        init(between: Int = sheetGap, edge: Int = sheetGap) {
            self.between = between
            self.edge = edge
        }

        /// From millimetres, kept within the ranges, on whole dots.
        init(betweenMillimetres: Double, edgeMillimetres: Double) {
            func dots(_ mm: Double, _ range: ClosedRange<Double>) -> Int {
                Int((min(max(mm, range.lowerBound), range.upperBound) * Double(PrintRaster.dpi) / 25.4).rounded())
            }
            self.init(between: dots(betweenMillimetres, Self.betweenRange), edge: dots(edgeMillimetres, Self.edgeRange))
        }
    }

    /// The parts of the printable area (relative to its top-left corner) the photos go into, divided in the usual way:
    /// the whole area for one photo; for two and three, the area split across its long side; for four, two
    /// by two. The parts are equal and centred; what does not divide evenly stays white.
    static func cells(for layout: SheetLayout, width: Int, height: Int, spacing: Spacing = .standard) -> [PixelRect] {
        cells(grid: layout.grids[0], width: width, height: height, spacing: spacing)
    }

    /// `grid`: the rows and columns of an upright sheet; on a lying one they change places.
    private static func cells(grid: (rows: Int, columns: Int), width: Int, height: Int, spacing: Spacing) -> [PixelRect] {
        let isUpright = height >= width, rows = isUpright ? grid.rows : grid.columns, columns = isUpright ? grid.columns : grid.rows
        if rows * columns == 1 { return [PixelRect(x: 0, y: 0, width: width, height: height)] }
        let gap = spacing.between, edge = spacing.edge
        let cellWidth = (width - 2 * edge - (columns - 1) * gap) / columns, cellHeight = (height - 2 * edge - (rows - 1) * gap) / rows
        let x = (width - (columns * cellWidth + (columns - 1) * gap)) / 2, y = (height - (rows * cellHeight + (rows - 1) * gap)) / 2
        return (0..<rows).flatMap { row in
            (0..<columns).map { column in
                PixelRect(x: x + column * (cellWidth + gap), y: y + row * (cellHeight + gap), width: cellWidth, height: cellHeight)
            }
        }
    }

    /// The same for the photos of one sheet (`photos`: their sizes, nil for an empty place): panoramic photos get long places
    /// (two columns, four strips...) when that makes them larger (2.4, the owner's request). What counts is the total area
    /// of the photos as printed, in their frames, and another division is taken only for a tenth more of it. Sheets of 4:3, 3:2
    /// and 16:9 photos stay as they always were. Everything that places photos asks here, with the sizes of the files.
    static func cells(for layout: SheetLayout, photos: [CGSize?], width: Int, height: Int, decoration: SheetDecoration) -> [PixelRect] {
        let usual = cells(for: layout, width: width, height: height, spacing: decoration.spacing)
        guard layout != .one, photos.contains(where: { $0.map(isPanoramic) ?? false }),
              // A design made for the shape of its place: the month under the photo.
              !usual.indices.contains(where: { decoration.style(at: $0).design.keepsPlaceOrientation }),
              let usualArea = photoArea(photos, in: usual, layout: layout, decoration: decoration) else { return usual }
        var best = usual, bestArea = usualArea
        for grid in layout.grids.dropFirst() {
            let places = cells(grid: grid, width: width, height: height, spacing: decoration.spacing)
            guard let area = photoArea(photos, in: places, layout: layout, decoration: decoration),
                  area * 10 >= usualArea * 11, area > bestArea else { continue }
            best = places
            bestArea = area
        }
        return best
    }

    /// Twice as long as it is wide, or more.
    private static func isPanoramic(_ photo: CGSize) -> Bool { max(photo.width, photo.height) >= 2 * min(photo.width, photo.height) }

    /// The dots the photos cover in these places; nil when a place is too small for its frame.
    private static func photoArea(_ photos: [CGSize?], in places: [PixelRect], layout: SheetLayout, decoration: SheetDecoration) -> Int? {
        var total = 0
        for (index, (photo, cell)) in zip(photos, places).enumerated() {
            guard let photo else { continue }
            guard cell.width > 0, cell.height > 0 else { return nil }
            let width = max(1, Int(photo.width.rounded())), height = max(1, Int(photo.height.rounded()))
            if decoration.style(at: index) == .plain {
                let rect = placement(width: width, height: height, area: cell, fit: .fit).rect
                total += rect.width * rect.height
            } else {
                let painter = SheetPainter(decoration: decoration.forPlace(index), layout: layout), size = CGSize(width: width, height: height)
                let window = painter.photoWindow(in: painter.upright(cell: cell, photoLandscape: width > height).bounds, photo: size).rect
                // (`window.width` would hide a negative one.)
                guard window.size.width >= 1, window.size.height >= 1 else { return nil }
                let rect = painter.fitRect(photo: size, in: window)
                total += rect.width * rect.height
            }
        }
        return total
    }

    /// The part of the sheet that belongs to each place: the place, the half of the white border
    /// towards its neighbours and the whole border towards the edges. The parts tile the sheet.
    static func regions(of places: [PixelRect], width: Int, height: Int) -> [PixelRect] {
        guard let first = places.first else { return [] }
        let minX = places.map(\.x).min() ?? first.x, minY = places.map(\.y).min() ?? first.y
        let maxX = places.map { $0.x + $0.width }.max() ?? width, maxY = places.map { $0.y + $0.height }.max() ?? height
        return places.map { place in
            // Towards a neighbour the border is split where the neighbour's half starts.
            func lower(_ start: Int, _ edge: Int, _ neighbourEnds: [Int]) -> Int {
                guard start != edge, let end = neighbourEnds.filter({ $0 <= start }).max() else { return 0 }
                return end + (start - end) / 2
            }
            func upper(_ end: Int, _ edge: Int, _ total: Int, _ neighbourStarts: [Int]) -> Int {
                guard end != edge, let start = neighbourStarts.filter({ $0 >= end }).min() else { return total }
                return end + (start - end) / 2
            }
            let x0 = lower(place.x, minX, places.map { $0.x + $0.width })
            let y0 = lower(place.y, minY, places.map { $0.y + $0.height })
            let x1 = upper(place.x + place.width, maxX, width, places.map(\.x))
            let y1 = upper(place.y + place.height, maxY, height, places.map(\.y))
            return PixelRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
        }
    }

    /// A sheet of several photos, in list order: each turned to lie like its part if needed, scaled
    /// whole into it (never cropped, never stretched: one side fills the part, the other keeps the
    /// photo's proportions), centred; white everywhere else. A sheet with fewer photos than parts
    /// leaves the remaining parts white.
    static func renderSheet(_ sources: [Bitmap], layout: SheetLayout, area: PixelRect) throws -> Bitmap {
        try renderSheet(places: sources.map { Optional($0) }, layout: layout, area: area)
    }

    /// The same with the photo of each place given (nil: the place stays white).
    static func renderSheet(places sources: [Bitmap?], layout: SheetLayout, area: PixelRect, spacing: Spacing = .standard) throws -> Bitmap {
        try renderSheet(lazy: sources.map { source -> PlaceSource? in source.map { bitmap in { bitmap } } }, sizes: sizes(of: sources), layout: layout, area: area,
                        spacing: spacing)
    }

    /// A photo made only when its place is drawn, and let go once it is placed: a sheet of four
    /// large photos never holds more than one of them at full size.
    typealias PlaceSource = () throws -> Bitmap

    static func sizes(of sources: [Bitmap?]) -> [CGSize?] { sources.map { $0.map { CGSize(width: $0.width, height: $0.height) } } }

    /// The same with each photo made when its place is drawn; `sizes`: those of the photos, which decide the places.
    static func renderSheet(lazy sources: [PlaceSource?], sizes: [CGSize?], layout: SheetLayout, area: PixelRect, spacing: Spacing = .standard,
                            borderless: BorderlessRaster? = nil) throws -> Bitmap {
        var sheet = Bitmap(white: borderless?.width ?? area.width, borderless?.height ?? area.height)
        let places = cells(for: layout, photos: sizes, width: area.width, height: area.height, decoration: SheetDecoration(spacing: spacing))
        for (place, cell) in zip(sources, places) {
            guard let make = place else { continue }
            let source = try make()
            let turn = needsTurn(width: source.width, height: source.height, area: cell)
            let size = placedSize(width: turn ? source.height : source.width, height: turn ? source.width : source.height, area: cell, fit: .fit)
            let onPaper = PixelRect(x: cell.x + (cell.width - size.width) / 2, y: cell.y + (cell.height - size.height) / 2,
                                    width: size.width, height: size.height)
            let rect = borderless?.placed(onPaper) ?? onPaper
            sheet.paste(try resampled(source, turningFirst: turn, width: rect.width, height: rect.height), x: rect.x, y: rect.y)
        }
        return sheet
    }
}
