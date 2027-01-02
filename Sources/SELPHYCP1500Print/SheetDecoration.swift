import CoreGraphics
import CoreText
import Foundation

/// Captions, dates and frames drawn around the photos of a sheet (release 1.2).
///
/// The designs were chosen by the owner from sheets rendered at the printer's raster (2026-12-07
/// and 2026-12-08); every decoration is drawn here with paths and text, no third-party artwork.
/// The rules: a frame only scales the photo down to make room (whole photo, never cropped, never
/// stretched); nothing is drawn on the photo, whose pixels are pasted last, exactly as without a
/// frame (only *Rounded corners* leaves out the tips of its corners); essentials stay at least 3 mm from the edges that a borderless print trims.
enum SheetStyle: String, CaseIterable, Identifiable, Sendable {
    case plain
    // Captions and dates (D1, D3, D4, D6)
    case polaroid, classic, typewriter, dateOnly
    // Stamps (F1, F2, F3; F5 and F6 are the same frames on a portrait photo and on several photos)
    case stamp, stampValue, stampPostmark
    // Classic frames (G1 to G5, and rounded corners)
    case mat, film, deckle, album, washi, rounded
    // Calendar (T2)
    case calendar
    // Christmas (N1, N2, N4, N9; N6 is holly with two photos) and other occasions (S1, S2)
    case holly, snowflakes, candyCane, greenGold, birthday, valentine

    var id: String { rawValue }

    enum Group: CaseIterable, Sendable {
        case noFrame, captions, stamps, classic, calendar, christmas, occasions

        var title: String {
            switch self {
            case .noFrame: tr("No frame")
            case .captions: tr("Captions and dates")
            case .stamps: tr("Postage stamp")
            case .classic: tr("Classic frames")
            case .calendar: tr("Calendar")
            case .christmas: tr("Christmas")
            case .occasions: tr("Occasions")
            }
        }

        var styles: [SheetStyle] { SheetStyle.allCases.filter { $0.group == self } }
    }

    /// The facts of each style live in its design (`FrameCatalogue.swift`).
    var group: Group { design.group }
    var title: String { design.title }

    /// Whether the style writes the photo's caption, its date, or the place of the postmark.
    var usesCaption: Bool { design.texts.contains(.caption) }
    var usesDate: Bool { design.texts.contains(.date) }
    var usesPlace: Bool { design.texts.contains(.place) }
}

/// The texts of one photo on its sheet.
struct SheetTexts: Equatable, Sendable {
    var caption: String = ""
    /// The date the photo was taken (from its metadata) or a chosen one; nil: no date.
    var date: Date?
    /// The place written in the postmark.
    var place: String = ""
}

/// Everything that decorates a sheet, beyond the photos.
struct SheetDecoration: Equatable, Sendable {
    /// The same sheet with other texts only (a caption or a place being typed): the views wait
    /// for a pause in typing before drawing it, and draw any other change at once.
    func differsOnlyInTexts(from other: SheetDecoration) -> Bool {
        var same = other
        same.texts = texts
        return same == self && other.texts != texts
    }

    /// The frame of every photo of the sheet, unless `styles` gives a photo its own.
    var style: SheetStyle = .plain
    /// A frame of its own for some places, in the order of the places (nil or missing: `style`).
    var styles: [SheetStyle?] = []
    /// The texts of each place, in the order of the places (missing: no text).
    var texts: [SheetTexts] = []
    /// The month of the calendar.
    var calendarYear: Int = Calendar(identifier: .gregorian).component(.year, from: Date())
    var calendarMonth: Int = Calendar(identifier: .gregorian).component(.month, from: Date())
    /// The year written in the seasonal greetings.
    var greetingYear: Int = Calendar(identifier: .gregorian).component(.year, from: Date())
    /// The language of the dates, month names and greetings printed.
    var language: AppLanguage = .english
    /// The white border of a sheet of several photos (not part of the frame: plain sheets use it too).
    var spacing: PrintRaster.Spacing = .standard
    /// The conversion of the frame's colours for the printer, or for its preview (never applied to
    /// the photos, already corrected); nil: the colours of the design, plain sRGB.
    var colours: FrameColours?

    var isPlain: Bool { style == .plain && styles.allSatisfy { ($0 ?? .plain) == .plain } }

    /// The frame of the photo in place `index`.
    func style(at index: Int) -> SheetStyle {
        index < styles.count ? styles[index] ?? style : style
    }

    /// The decoration as one place sees it: its own frame for the whole sheet.
    func forPlace(_ index: Int) -> SheetDecoration {
        var place = self
        place.style = style(at: index)
        place.styles = []
        return place
    }

    /// Whether every place has the same frame.
    func isUniform(places: Int) -> Bool {
        (0..<places).allSatisfy { style(at: $0) == style(at: 0) }
    }
}

extension PrintRaster {
    /// A sheet with its decoration: every photo whole in the window its frame leaves, the frame
    /// and texts around it. With no decoration, the same sheet as `renderSheet` / `render`.
    static func renderDecorated(places sources: [Bitmap?], layout: SheetLayout, area: PixelRect, fit: PrintFit,
                                decoration: SheetDecoration) throws -> Bitmap {
        try renderDecorated(lazy: sources.map { source -> PlaceSource? in source.map { bitmap in { bitmap } } }, sizes: sizes(of: sources), layout: layout,
                            area: area, fit: fit, decoration: decoration)
    }

    /// The same with each photo made only when its place is drawn (see `PlaceSource`); `sizes`: those of the photos.
    /// With `borderless`, the printer's own raster of a borderless sheet (BorderlessRaster): the same
    /// sheet, dot for dot, with its edges continued past the paper.
    static func renderDecorated(lazy sources: [PlaceSource?], sizes: [CGSize?], layout: SheetLayout, area: PixelRect, fit: PrintFit,
                                decoration: SheetDecoration, borderless: BorderlessRaster? = nil) throws -> Bitmap {
        if decoration.isPlain {
            if layout == .one, let first = sources.first, let make = first {
                return try render(make(), area: area, fit: fit, margin: decoration.spacing.margin, borderless: borderless)
            }
            return try renderSheet(lazy: sources, sizes: sizes, layout: layout, area: area, spacing: decoration.spacing, borderless: borderless)
        }
        let places = cells(for: layout, photos: sizes, width: area.width, height: area.height, decoration: decoration)
        var sheet = Bitmap(white: area.width, area.height)
        if decoration.isUniform(places: places.count) {
            SheetPainter(decoration: decoration.forPlace(0), layout: layout).paintSheetBackground(&sheet)
        } else {
            // Frames of their own: each part of the sheet takes the colour behind its own frame.
            let parts = regions(of: places, width: area.width, height: area.height)
            for index in places.indices {
                SheetPainter(decoration: decoration.forPlace(index), layout: layout).paintBackground(&sheet, in: parts[index])
            }
        }
        // The colour behind the frames; each frame converts its own drawing (`framedCell`).
        decoration.colours?.convert(&sheet)
        for (index, cell) in places.enumerated() {
            guard index < sources.count else { break }
            let painter = SheetPainter(decoration: decoration.forPlace(index), layout: layout)
            let texts = index < decoration.texts.count ? decoration.texts[index] : SheetTexts()
            let source = try sources[index]?()
            let framed = try painter.framedCell(photo: source, cell: cell, texts: texts, index: index)
            sheet.paste(framed, x: cell.x, y: cell.y)
        }
        return borderless?.withBleed(sheet) ?? sheet
    }
}

// MARK: - Painting

/// A small deterministic random generator, so that the preview and the print scatter the same
/// confetti, snowflakes and hearts.
struct SeededRandom {
    private var state: UInt64

    init(_ seed: UInt64) { state = seed &+ 0x9E37_79B9_7F4A_7C15 }

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }

    mutating func uniform(_ a: CGFloat, _ b: CGFloat) -> CGFloat {
        a + (b - a) * CGFloat(Double(next() >> 11) / Double(1 << 53))
    }

    mutating func int(_ n: Int) -> Int { Int(next() % UInt64(max(1, n))) }
}

/// Draws the frames. Lengths are in millimetres on the sheet (`mm` turns them into dots) and are
/// scaled down for several photos per sheet.
struct SheetPainter {
    let decoration: SheetDecoration
    let layout: SheetLayout

    var style: SheetStyle { decoration.style }

    /// Printer dots per millimetre, times the scale of the layout.
    var mm: CGFloat {
        let dots = PrintRaster.dpi / 25.4
        switch layout {
        case .one: return dots
        case .two: return dots * 0.72
        // The strips are as much lower than the places of two.
        case .three: return dots * 0.47
        case .four: return dots * 0.55
        }
    }

    /// The colour around the cells of a sheet of several photos (and behind each frame).
    var backdrop: CGColor? { style.design.backdrop.map { color($0) } }

    /// The colour behind this frame over one part of a sheet of several photos (frames of their own).
    func paintBackground(_ sheet: inout PrintRaster.Bitmap, in part: PrintRaster.PixelRect) {
        guard layout != .one, let backdrop else { return }
        let rect = CGRect(x: part.x, y: part.y, width: part.width, height: part.height)
        SheetCanvas.draw(on: &sheet) { ctx in
            ctx.setFillColor(backdrop)
            ctx.fill(rect)
        }
    }

    func paintSheetBackground(_ sheet: inout PrintRaster.Bitmap) {
        guard layout != .one, let backdrop else { return }
        let whole = CGRect(x: 0, y: 0, width: sheet.width, height: sheet.height)
        SheetCanvas.draw(on: &sheet) { ctx in
            ctx.setFillColor(backdrop)
            ctx.fill(whole)
        }
    }

    /// One place of the sheet, framed: drawn upright for the photo (a landscape photo on a
    /// portrait place is drawn landscape and turned, like the photo alone), frame first, photo last.
    func framedCell(photo source: PrintRaster.Bitmap?, cell: PrintRaster.PixelRect, texts: SheetTexts, index: Int) throws -> PrintRaster.Bitmap {
        let cellLandscape = cell.width > cell.height
        let (bounds, turn) = upright(cell: cell, photoLandscape: source.map { $0.width > $0.height } ?? cellLandscape)
        var canvas = PrintRaster.Bitmap(white: Int(bounds.width), Int(bounds.height))
        var photoRect: PrintRaster.PixelRect?
        var placed: PrintRaster.Bitmap?
        if let source {
            let window = photoWindow(in: bounds, photo: CGSize(width: source.width, height: source.height))
            let fitted = fitRect(photo: CGSize(width: source.width, height: source.height), in: window.rect)
            photoRect = fitted
            placed = try PrintRaster.resampled(source, width: fitted.width, height: fitted.height)
            let photo = CGRect(x: fitted.x, y: fitted.y, width: fitted.width, height: fitted.height)
            SheetCanvas.draw(on: &canvas) { ctx in
                paint(ctx, bounds: bounds, photo: photo, window: window, texts: texts, index: index)
            }
        } else if let backdrop {
            SheetCanvas.draw(on: &canvas) { ctx in
                ctx.setFillColor(backdrop)
                ctx.fill(bounds)
            }
        }
        // The frame's colours for the printer, once, before the photo (already corrected) goes in.
        decoration.colours?.convert(&canvas)
        if let placed, let photoRect {
            let radius = style.design.cornerRadius * CGFloat(min(photoRect.width, photoRect.height))
            let paper = radius > 0 ? canvas : nil
            canvas.paste(placed, x: photoRect.x, y: photoRect.y)
            if let paper { canvas.roundCorners(of: photoRect, radius: radius, paper: paper) }
        }
        return turn ? PrintRaster.turned(canvas) : canvas
    }

    /// The place drawn upright for the photo: its bounds, and whether it is turned to lie like the
    /// photo (a design may keep the place's own orientation: the calendar, the photo above the month).
    func upright(cell: PrintRaster.PixelRect, photoLandscape: Bool) -> (bounds: CGRect, turn: Bool) {
        let cellLandscape = cell.width > cell.height
        let upright = style.design.keepsPlaceOrientation ? cellLandscape : photoLandscape
        let turn = upright != cellLandscape
        let w = turn ? cell.height : cell.width, h = turn ? cell.width : cell.height
        return (CGRect(x: 0, y: 0, width: w, height: h), turn)
    }

    /// The photo's rectangle in a framed place, on whole dots, as `framedCell` places it.
    func framedPhotoRect(photo: CGSize, cell: PrintRaster.PixelRect) -> PrintRaster.PixelRect {
        let bounds = upright(cell: cell, photoLandscape: photo.width > photo.height).bounds
        return fitRect(photo: photo, in: photoWindow(in: bounds, photo: photo).rect)
    }

    /// The photo scaled whole into `rect`, centred on whole dots.
    func fitRect(photo: CGSize, in rect: CGRect) -> PrintRaster.PixelRect {
        let s = min(rect.width / photo.width, rect.height / photo.height)
        let w = max(1, Int((photo.width * s).rounded(.down))), h = max(1, Int((photo.height * s).rounded(.down)))
        return PrintRaster.PixelRect(x: Int((rect.midX - CGFloat(w) / 2).rounded()), y: Int((rect.midY - CGFloat(h) / 2).rounded()),
                                     width: w, height: h)
    }

    typealias Window = FrameWindow

    /// Where the photo goes in a place, as its design says.
    func photoWindow(in b: CGRect, photo: CGSize) -> Window {
        style.design.window(FramePlace(painter: self, bounds: b, photo: photo))
    }

    // MARK: Styles

    func paint(_ ctx: CGContext, bounds b: CGRect, photo p: CGRect, window w: Window, texts: SheetTexts, index: Int) {
        if let backdrop {
            ctx.setFillColor(backdrop)
            ctx.fill(b)
        }
        style.design.paint(FramePainting(painter: self, ctx: ctx, bounds: b, photo: p, window: w, texts: texts, index: index))
    }

    // MARK: Stamps (F1, F2, F3)

    func paintStamp(_ ctx: CGContext, bounds b: CGRect, photo p: CGRect, window w: Window, texts: SheetTexts, value: Bool, withPostmark: Bool) {
        let m = mm
        let backdrop = color(0xE7E2D6)
        let s = w.paper
        softShadow(ctx, s, offset: 0.9 * m, alpha: 0.16)
        // Paper bitten by round perforation holes.
        ctx.setFillColor(color(0xFFFFFF))
        ctx.fill(s)
        ctx.setFillColor(backdrop)
        let hole = 1.0 * m, pitch = 3.2 * m
        let nx = max(2, Int((s.width / pitch).rounded())), ny = max(2, Int((s.height / pitch).rounded()))
        for i in 0...nx {
            for y in [s.minY, s.maxY] { ctx.fillEllipse(in: circle(CGPoint(x: s.minX + CGFloat(i) * s.width / CGFloat(nx), y: y), hole)) }
        }
        for j in 0...ny {
            for x in [s.minX, s.maxX] { ctx.fillEllipse(in: circle(CGPoint(x: x, y: s.minY + CGFloat(j) * s.height / CGFloat(ny)), hole)) }
        }
        let year = texts.date.map { String(Calendar(identifier: .gregorian).component(.year, from: $0)) } ?? ""
        if value {
            ctx.setStrokeColor(color(0x8A2B2B))
            ctx.setLineWidth(0.35 * m)
            ctx.stroke(p.insetBy(dx: -1.0 * m, dy: -1.0 * m))
            let yearWidth = text(ctx, year, at: CGPoint(x: p.maxX, y: p.maxY + w.band * 0.82), size: 4.4 * m, font: .serifBold, color: 0x8A2B2B,
                                 align: .right)
            text(ctx, texts.caption, at: CGPoint(x: p.minX, y: p.maxY + w.band * 0.80), size: 3.6 * m, font: .serif, color: 0x5B2222,
                 maxWidth: p.width - (year.isEmpty ? 0 : yearWidth + 2 * m))
        }
        if withPostmark {
            // As designed on a whole sheet; smaller in the places of a sheet of several photos,
            // and under the stamp in a place taller than wide (owner's choice, 2026-12-13).
            let k = postmarkScale(b)
            let below = postmarkBelow(b)
            let centre = below ? CGPoint(x: s.minX + 17 * k * m, y: s.maxY + 8.5 * k * m)
                               : CGPoint(x: s.maxX + 8.5 * k * m, y: s.minY + 17 * k * m)
            postmark(ctx, centre: centre, radius: 10.5 * k * m, top: texts.place.uppercased(with: decoration.language.locale),
                     middle: postmarkDate(texts.date), bottom: year.isEmpty ? "★" : "★ \(year) ★")
            ctx.saveGState()
            clipOutside(ctx, b, p.insetBy(dx: -1.5 * m, dy: -1.5 * m))
            ctx.setStrokeColor(color(0x2A2A33, alpha: 0.65))
            ctx.setLineWidth(0.5 * k * m)
            for line in 0..<5 {
                let across = (below ? s.minX : s.minY) + 34 * k * m + CGFloat(line) * 3.4 * k * m
                let start = (below ? s.maxY : s.maxX) - 1.5 * m, end = (below ? b.maxY : b.maxX) - 3 * m
                func point(_ t: CGFloat) -> CGPoint {
                    let along = start + (end - start) * t, wave = across + sin(t * 4 * .pi) * 0.9 * k * m
                    return below ? CGPoint(x: wave, y: along) : CGPoint(x: along, y: wave)
                }
                ctx.move(to: point(0))
                for i in 1...40 { ctx.addLine(to: point(CGFloat(i) / 40)) }
                ctx.strokePath()
            }
            ctx.restoreGState()
        }
    }

    /// The size of the postmark beside a stamp: as designed on a whole sheet (1); in the place of
    /// a sheet of several photos, by its short side against the sheet's (never larger).
    func postmarkScale(_ place: CGRect) -> CGFloat {
        layout == .one ? 1 : min(1, min(place.width, place.height) / (100 * mm))
    }

    /// With several photos per sheet, a place taller than wide has the postmark under the
    /// stamp, so that the photo is not made too narrow; elsewhere it is on the right.
    func postmarkBelow(_ place: CGRect) -> Bool {
        layout != .one && place.height > place.width
    }

    func postmark(_ ctx: CGContext, centre c: CGPoint, radius r: CGFloat, top: String, middle: String, bottom: String) {
        let ink = color(0x2A2A33, alpha: 0.72)
        ctx.saveGState()
        ctx.setStrokeColor(ink)
        ctx.setLineWidth(r * 0.045)
        ctx.strokeEllipse(in: circle(c, r))
        ctx.setLineWidth(r * 0.03)
        ctx.strokeEllipse(in: circle(c, r * 0.62))
        // The place leaves the year its part of the circle.
        arcText(ctx, top, centre: c, radius: r * 0.70, angle: -.pi / 2, outward: true, size: r * 0.21, color: ink, maxAngle: 3.8)
        arcText(ctx, bottom, centre: c, radius: r * 0.70 + r * 0.21 * 0.78, angle: .pi / 2, outward: false, size: r * 0.21, color: ink)
        text(ctx, middle, at: CGPoint(x: c.x, y: c.y + r * 0.09), size: r * 0.25, font: .sansBold, colorRef: ink, align: .center)
        ctx.restoreGState()
    }

    // MARK: Classic frames (G1 to G5)

    func paintMat(_ ctx: CGContext, bounds b: CGRect, photo p: CGRect, texts: SheetTexts) {
        let m = mm, bev = 1.6 * m
        let (x0, y0, x1, y1) = (p.minX, p.minY, p.maxX, p.maxY)
        let faces: [([CGPoint], Int)] = [
            ([CGPoint(x: x0 - bev, y: y0 - bev), CGPoint(x: x1 + bev, y: y0 - bev), CGPoint(x: x1, y: y0), CGPoint(x: x0, y: y0)], 0xFBF9F4),
            ([CGPoint(x: x0 - bev, y: y0 - bev), CGPoint(x: x0, y: y0), CGPoint(x: x0, y: y1), CGPoint(x: x0 - bev, y: y1 + bev)], 0xF8F5EE),
            ([CGPoint(x: x0 - bev, y: y1 + bev), CGPoint(x: x0, y: y1), CGPoint(x: x1, y: y1), CGPoint(x: x1 + bev, y: y1 + bev)], 0xDCD5C8),
            ([CGPoint(x: x1 + bev, y: y0 - bev), CGPoint(x: x1 + bev, y: y1 + bev), CGPoint(x: x1, y: y1), CGPoint(x: x1, y: y0)], 0xE4DDD1),
        ]
        for (points, hex) in faces {
            ctx.addLines(between: points)
            ctx.closePath()
            ctx.setFillColor(color(hex))
            ctx.fillPath()
        }
        let year = texts.date.map { String(Calendar(identifier: .gregorian).component(.year, from: $0)) }
        let title = [texts.caption, year ?? ""].filter { !$0.isEmpty }.joined(separator: ", ")
        text(ctx, title, at: CGPoint(x: x1, y: y1 + bev + 7.5 * m), size: 3.6 * m, font: .hand, color: 0x8A8580, align: .right,
             maxWidth: x1 - b.minX - 3 * m)
    }

    func paintFilm(_ ctx: CGContext, bounds b: CGRect, photo p: CGRect, index: Int) {
        let m = mm
        ctx.setFillColor(color(0x1E1D1B))
        ctx.fill(p.insetBy(dx: -1.2 * m, dy: -1.2 * m))
        let hw = 3.0 * m, hh = 4.2 * m, pitch = 7.4 * m
        let n = Int(b.width / pitch) + 1
        let off = b.minX + (b.width - CGFloat(n - 1) * pitch) / 2
        ctx.setFillColor(color(0xFFFFFF))
        for yc in [b.minY + 5.8 * m, b.maxY - 5.8 * m] {
            for i in 0..<n {
                let r = CGRect(x: off + CGFloat(i) * pitch - hw / 2, y: yc - hh / 2, width: hw, height: hh)
                ctx.addPath(CGPath(roundedRect: r, cornerWidth: 0.7 * m, cornerHeight: 0.7 * m, transform: nil))
            }
        }
        ctx.fillPath()
        let amber = 0xE8A43A
        let number = index + 1
        for (k, x) in [p.minX + 6 * m, p.minX + p.width * 0.55].enumerated() {
            let label = k == 0 ? "\(number)" : "\(number)A"
            let width = text(ctx, label, at: CGPoint(x: x, y: b.maxY - 14 * m + 4.4 * m), size: 2.6 * m, font: .sansBold, color: amber)
            let y = b.maxY - 14 * m + 3.4 * m, tx = x + width + 1.2 * m
            ctx.addLines(between: [CGPoint(x: tx, y: y - 1.1 * m), CGPoint(x: tx + 1.8 * m, y: y), CGPoint(x: tx, y: y + 1.1 * m)])
            ctx.closePath()
            ctx.setFillColor(color(amber))
            ctx.fillPath()
        }
        for x in [p.minX + p.width * 0.25, p.minX + p.width * 0.80] {
            text(ctx, "COLOR  400", at: CGPoint(x: x, y: b.minY + 14 * m - 2.2 * m), size: 2.5 * m, font: .sansBold, color: amber, tracking: 0.4 * m)
        }
    }

    func paintDeckle(_ ctx: CGContext, photo p: CGRect, window w: Window, texts: SheetTexts) {
        let m = mm
        let paper = w.paper
        for i in stride(from: 6, to: 0, by: -1) {
            ctx.addPath(decklePath(paper.offsetBy(dx: 0.5 * m + CGFloat(i) * 0.25, dy: 0.8 * m + CGFloat(i) * 0.25), seed: 4))
            ctx.setFillColor(color(0x000000, alpha: 0.035))
            ctx.fillPath()
        }
        ctx.addPath(decklePath(paper, seed: 4))
        ctx.setFillColor(color(0xFBFAF6))
        ctx.fillPath()
        let stamp = shortMonthYear(texts.date).uppercased(with: decoration.language.locale)
        text(ctx, stamp, at: CGPoint(x: p.maxX, y: p.maxY + w.band * 0.78), size: 2.6 * m, font: .sans, color: 0x8B8B85, align: .right, tracking: 0.35 * m)
    }

    /// A rectangle whose edge is a fine irregular scallop, like old deckle-edged prints.
    func decklePath(_ r: CGRect, seed: UInt64) -> CGPath {
        let m = mm, depth = 1.0 * m, pitch = 2.6 * m
        var random = SeededRandom(seed)
        let perimeter = 2 * (r.width + r.height)
        let jitter = (0..<(Int(perimeter / pitch) + 2)).map { _ in random.uniform(0.75, 1.15) }
        let n = Int(perimeter / (pitch / 8))
        let path = CGMutablePath()
        for i in 0..<n {
            let d = perimeter * CGFloat(i) / CGFloat(n)
            var point: CGPoint, normal: CGVector
            if d < r.width {
                point = CGPoint(x: r.minX + d, y: r.minY); normal = CGVector(dx: 0, dy: -1)
            } else if d < r.width + r.height {
                point = CGPoint(x: r.maxX, y: r.minY + d - r.width); normal = CGVector(dx: 1, dy: 0)
            } else if d < 2 * r.width + r.height {
                point = CGPoint(x: r.maxX - (d - r.width - r.height), y: r.maxY); normal = CGVector(dx: 0, dy: 1)
            } else {
                point = CGPoint(x: r.minX, y: r.maxY - (d - 2 * r.width - r.height)); normal = CGVector(dx: -1, dy: 0)
            }
            let k = Int(d / pitch), phase = d.truncatingRemainder(dividingBy: pitch) / pitch
            let o = depth * jitter[min(k, jitter.count - 1)] * pow(sin(.pi * phase), 0.6)
            let q = CGPoint(x: point.x + normal.dx * o, y: point.y + normal.dy * o)
            if i == 0 { path.move(to: q) } else { path.addLine(to: q) }
        }
        path.closeSubpath()
        return path
    }

    func paintAlbum(_ ctx: CGContext, bounds b: CGRect, photo p: CGRect, window w: Window, texts: SheetTexts) {
        let m = mm
        var random = SeededRandom(2)
        for _ in 0..<Int(2500 * b.width * b.height / (1748 * 1181)) {  // paper fibre
            ctx.setFillColor(color(0xFFFFFF, alpha: random.uniform(0.01, 0.04)))
            ctx.fillEllipse(in: circle(CGPoint(x: random.uniform(b.minX, b.maxX), y: random.uniform(b.minY, b.maxY)), random.uniform(0.1, 0.4) * m))
        }
        let card = w.paper
        softShadow(ctx, card, offset: 1.0 * m, alpha: 0.5)
        ctx.setFillColor(color(0xF7F5EF))
        ctx.fill(card)
        let border = p.minX - card.minX
        let leg = 2 * border - 0.4 * m, extra = 2.6 * m
        for (corner, sx, sy) in [(CGPoint(x: card.minX, y: card.minY), 1.0, 1.0), (CGPoint(x: card.maxX, y: card.minY), -1.0, 1.0),
                                 (CGPoint(x: card.minX, y: card.maxY), 1.0, -1.0), (CGPoint(x: card.maxX, y: card.maxY), -1.0, -1.0)] {
            let a = CGPoint(x: corner.x - sx * extra, y: corner.y - sy * extra)
            let bb = CGPoint(x: corner.x + sx * leg, y: corner.y - sy * extra)
            let c = CGPoint(x: corner.x - sx * extra, y: corner.y + sy * leg)
            ctx.saveGState()
            ctx.addLines(between: [a, bb, c])
            ctx.closePath()
            ctx.clip()
            let gradient = CGGradient(colorsSpace: PrintRaster.outputSpace, colors: [color(0x3A3A38), color(0x121211)] as CFArray, locations: [0, 1])!
            ctx.drawLinearGradient(gradient, start: a, end: CGPoint(x: corner.x + sx * leg / 2, y: corner.y + sy * leg / 2), options: [])
            ctx.restoreGState()
            ctx.setStrokeColor(color(0xFFFFFF, alpha: 0.28))
            ctx.setLineWidth(0.25 * m)
            ctx.strokeLineSegments(between: [bb, c])
        }
        let date = monthYear(texts.date)
        let line = [texts.caption, date].filter { !$0.isEmpty }.joined(separator: " · ")
        text(ctx, line, at: CGPoint(x: card.minX, y: card.maxY + 11 * m * 0.72), size: 4.6 * m, font: .hand, color: 0xE9E6DC,
             maxWidth: b.maxX - 3 * m - card.minX)
    }

    func paintWashi(_ ctx: CGContext, bounds b: CGRect, photo p: CGRect, window w: Window) {
        let m = mm
        let card = w.paper
        softShadow(ctx, card, offset: 0.9 * m, alpha: 0.18)
        ctx.setFillColor(color(0xFFFFFF))
        ctx.fill(card)
        ctx.saveGState()
        clipOutside(ctx, b, p.insetBy(dx: -0.6 * m, dy: -0.6 * m))
        tape(ctx, centre: CGPoint(x: card.minX + card.width * 0.22, y: card.minY - 0.6 * m), length: 30 * m, width: 9 * m, angle: -0.05,
             base: 0xF2C6C2)
        tape(ctx, centre: CGPoint(x: card.minX + card.width * 0.78, y: card.minY - 0.6 * m), length: 30 * m, width: 9 * m, angle: 0.04,
             base: 0xBCD6C4)
        ctx.restoreGState()
    }

    func tape(_ ctx: CGContext, centre c: CGPoint, length: CGFloat, width: CGFloat, angle: CGFloat, base: Int) {
        let m = mm
        ctx.saveGState()
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: angle)
        let path = CGMutablePath()
        path.move(to: CGPoint(x: -length / 2, y: -width / 2))
        path.addLine(to: CGPoint(x: length / 2, y: -width / 2))
        for i in 0...10 {  // torn ends
            path.addLine(to: CGPoint(x: length / 2 + (i % 2 == 1 ? 0.6 : -0.3) * m, y: -width / 2 + width * CGFloat(i) / 10))
        }
        path.addLine(to: CGPoint(x: -length / 2, y: width / 2))
        for i in stride(from: 10, through: 0, by: -1) {
            path.addLine(to: CGPoint(x: -length / 2 + (i % 2 == 1 ? 0.6 : -0.3) * m, y: -width / 2 + width * CGFloat(i) / 10))
        }
        path.closeSubpath()
        ctx.addPath(path)
        ctx.clip()
        ctx.setFillColor(color(base, alpha: 0.82))
        ctx.fill(path.boundingBox)
        ctx.setFillColor(color(0xFFFFFF, alpha: 0.85))
        for k in -20..<20 {
            let x = CGFloat(k) * 2.4 * m
            ctx.addLines(between: [CGPoint(x: x, y: -width), CGPoint(x: x + 1.0 * m, y: -width),
                                   CGPoint(x: x + 1.0 * m - width * 1.2, y: width), CGPoint(x: x - width * 1.2, y: width)])
            ctx.closePath()
        }
        ctx.fillPath()
        ctx.restoreGState()
    }

    // MARK: Calendar (T2)

    /// In the low strips of three photos per sheet the month goes to the right of the photo: under it there is no room for six weeks.
    static func monthIsBeside(_ place: CGRect) -> Bool { place.width > 1.7 * place.height }

    func paintCalendar(_ ctx: CGContext, bounds b: CGRect, photo p: CGRect) {
        let m = mm
        let year = decoration.calendarYear, month = decoration.calendarMonth
        var calendar = Calendar(identifier: .gregorian)
        calendar.firstWeekday = 2
        calendar.locale = decoration.language.locale
        let formatter = DateFormatter()
        formatter.locale = decoration.language.locale
        let name = formatter.standaloneMonthSymbols[(month - 1 + 12) % 12].capitalized(with: decoration.language.locale)
        let isBeside = Self.monthIsBeside(b)
        let left = isBeside ? b.minX + b.width * 0.48 + 6 * m : b.minX + 8 * m, right = b.maxX - 8 * m
        let titleY = isBeside ? b.minY + 15 * m : p.maxY + 13 * m
        text(ctx, name, at: CGPoint(x: left, y: titleY), size: 9 * m, font: .serif, color: 0x222222)
        text(ctx, String(year), at: CGPoint(x: right, y: titleY), size: 6.5 * m, font: .serif, color: 0xB3202A, align: .right)
        ctx.setStrokeColor(color(0xCCCCCC))
        ctx.setLineWidth(0.25 * m)
        ctx.strokeLineSegments(between: [CGPoint(x: left, y: titleY + 3 * m), CGPoint(x: right, y: titleY + 3 * m)])
        let symbols = formatter.veryShortStandaloneWeekdaySymbols ?? ["S", "M", "T", "W", "T", "F", "S"]
        let mondayFirst = Array(symbols[1...]) + [symbols[0]]
        let cw = (right - left) / 7
        let headerY = titleY + 10 * m
        for (i, d) in mondayFirst.enumerated() {
            text(ctx, d.uppercased(with: decoration.language.locale), at: CGPoint(x: left + cw * (CGFloat(i) + 0.5), y: headerY), size: 3.2 * m,
                 font: .sansBold, color: i == 6 ? 0xB3202A : 0x888888, align: .center)
        }
        guard let first = calendar.date(from: DateComponents(year: year, month: month, day: 1)),
              let days = calendar.range(of: .day, in: .month, for: first) else { return }
        let weekdayOfFirst = (calendar.component(.weekday, from: first) + 5) % 7  // Monday = 0
        let weeks = Int(ceil(Double(weekdayOfFirst + days.count) / 7))
        let rowHeight = (b.maxY - 3 * m - 4 * m - headerY) / CGFloat(weeks)
        let holidays = Self.holidays(year: year, month: month, language: decoration.language)
        for day in days {
            let slot = weekdayOfFirst + day - 1
            let column = slot % 7, row = slot / 7
            let red = column == 6 || holidays.contains(day)
            text(ctx, String(day), at: CGPoint(x: left + cw * (CGFloat(column) + 0.5), y: headerY + rowHeight * (CGFloat(row) + 0.78)),
                 size: 5.2 * m, font: .sans, color: red ? 0xB3202A : 0x2B2B2B, align: .center)
        }
    }

    /// The national holidays of the month, printed in red like the Sundays: those of the country
    /// of the language (Germany: the ones of every state; Spain: the national ones). English has no
    /// single country and keeps Italy's, as before the other languages were added.
    static func holidays(year: Int, month: Int, language: AppLanguage) -> Set<Int> {
        var fixed: [(month: Int, day: Int)]
        /// Days after Easter Sunday: Good Friday -2, Easter Monday 1, Ascension 39, Whit Monday 50.
        let movable: [Int]
        switch language {
        case .english, .italian:
            fixed = [(1, 1), (1, 6), (4, 25), (5, 1), (6, 2), (8, 15), (11, 1), (12, 8), (12, 25), (12, 26)]
            if year >= 2026 { fixed.append((10, 4)) }  // Saint Francis, a holiday again since 2026
            movable = [1]
        case .german:
            fixed = [(1, 1), (5, 1), (10, 3), (12, 25), (12, 26)]
            movable = [-2, 1, 39, 50]
        case .french:
            fixed = [(1, 1), (5, 1), (5, 8), (7, 14), (8, 15), (11, 1), (11, 11), (12, 25)]
            movable = [1, 39, 50]
        case .spanish:
            fixed = [(1, 1), (1, 6), (5, 1), (8, 15), (10, 12), (11, 1), (12, 6), (12, 8), (12, 25)]
            movable = [-2]
        }
        let calendar = Calendar(identifier: .gregorian)
        if let easter = easterSunday(year: year) {
            for offset in movable {
                guard let date = calendar.date(byAdding: .day, value: offset, to: easter) else { continue }
                fixed.append((calendar.component(.month, from: date), calendar.component(.day, from: date)))
            }
        }
        return Set(fixed.filter { $0.month == month }.map(\.day))
    }

    /// Easter Sunday (anonymous Gregorian algorithm).
    static func easterSunday(year: Int) -> Date? {
        let a = year % 19, b = year / 100, c = year % 100, d = b / 4, e = b % 4, f = (b + 8) / 25, g = (b - f + 1) / 3
        let h = (19 * a + b - d - g + 15) % 30, i = c / 4, k = c % 4, l = (32 + 2 * e + 2 * i - h - k) % 7
        let m = (a + 11 * h + 22 * l) / 451
        let month = (h + l - 7 * m + 114) / 31, day = (h + l - 7 * m + 114) % 31 + 1
        return Calendar(identifier: .gregorian).date(from: DateComponents(year: year, month: month, day: day))
    }

    // MARK: Christmas (N1, N2, N4, N9)

    var greeting: String {
        switch decoration.language {
        case .english: "Merry Christmas"
        case .italian: "Buon Natale"
        case .german: "Frohe Weihnachten"
        case .french: "Joyeux Noël"
        case .spanish: "Feliz Navidad"
        }
    }

    /// The shorter greeting of the small places of a sheet of several photos.
    var shortGreeting: String {
        switch decoration.language {
        case .english: "Christmas"
        case .italian: "Natale"
        case .german: "Weihnachten"
        case .french: "Noël"
        case .spanish: "Navidad"
        }
    }

    func paintHolly(_ ctx: CGContext, bounds b: CGRect, photo p: CGRect, window w: Window) {
        let m = mm
        ctx.setStrokeColor(color(0xB3202A))
        ctx.setLineWidth(0.5 * m)
        let line = p.insetBy(dx: -2.2 * m, dy: -2.2 * m)
        ctx.stroke(line)
        ctx.saveGState()
        clipOutside(ctx, b, p)
        hollyCluster(ctx, at: CGPoint(x: p.minX - 3 * m, y: p.minY - 3 * m), scale: layout == .one ? 0.75 : 0.6, base: .pi, spread: [-0.12, 0.42, 1.25])
        hollyCluster(ctx, at: CGPoint(x: p.maxX + 3 * m, y: p.maxY + 3 * m), scale: layout == .one ? 0.75 : 0.6, base: 0, spread: [-0.12, 0.42, 1.25])
        ctx.restoreGState()
        let message = layout == .one ? "\(greeting) \(decoration.greetingYear)" : "\(shortGreeting) \(decoration.greetingYear)"
        if layout == .one {
            text(ctx, message, at: CGPoint(x: b.midX, y: p.maxY + w.band * 0.95), size: 6 * m, font: .script, color: 0x8D1A22, align: .center)
        } else {
            text(ctx, message, at: CGPoint(x: p.minX, y: p.maxY + w.band * 0.95), size: 6 * m, font: .script, color: 0x8D1A22)
        }
    }

    func hollyCluster(_ ctx: CGContext, at c: CGPoint, scale: CGFloat, base: CGFloat, spread: [CGFloat]) {
        let m = mm
        for da in spread { hollyLeaf(ctx, at: c, length: 26 * m * scale, width: 11 * m * scale, angle: base + da) }
        for (dx, dy) in [(0.0, 0.0), (2.6, -1.4), (2.2, 1.9)] {
            berry(ctx, CGPoint(x: c.x + dx * m * scale, y: c.y + dy * m * scale), 2.4 * m * scale)
        }
    }

    func hollyLeaf(_ ctx: CGContext, at c: CGPoint, length: CGFloat, width: CGFloat, angle: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: angle)
        let spikes = 4
        var top: [CGPoint] = [], bottom: [CGPoint] = []
        for i in 0...(spikes * 2) {
            let t = CGFloat(i) / CGFloat(spikes * 2)
            let half = width / 2 * pow(sin(.pi * t), 0.75)
            let k: CGFloat = i % 2 == 1 ? 1.0 : 0.62
            top.append(CGPoint(x: t * length, y: -half * k))
            bottom.append(CGPoint(x: t * length, y: half * k))
        }
        let path = CGMutablePath()
        path.move(to: .zero)
        for side in [top, Array(bottom.reversed())] {
            for i in 1..<side.count {
                let p0 = side[i - 1], p1 = side[i]
                let mid = CGPoint(x: (p0.x + p1.x) / 2, y: (p0.y + p1.y) / 2 * 0.80)
                path.addCurve(to: p1, control1: mid, control2: mid)
            }
        }
        path.closeSubpath()
        ctx.saveGState()
        ctx.addPath(path)
        ctx.clip()
        let gradient = CGGradient(colorsSpace: PrintRaster.outputSpace, colors: [color(0x2C7A45), color(0x1F5E33)] as CFArray, locations: [0, 1])!
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: -width / 2), end: CGPoint(x: 0, y: width / 2), options: [])
        ctx.restoreGState()
        ctx.addPath(path)
        ctx.setStrokeColor(color(0x174A28))
        ctx.setLineWidth(width * 0.025)
        ctx.strokePath()
        ctx.setStrokeColor(color(0x9FD3A8, alpha: 0.55))
        ctx.setLineWidth(width * 0.035)
        ctx.move(to: CGPoint(x: length * 0.03, y: 0))
        ctx.addCurve(to: CGPoint(x: length * 0.96, y: 0), control1: CGPoint(x: length * 0.4, y: -width * 0.02),
                     control2: CGPoint(x: length * 0.7, y: width * 0.02))
        ctx.strokePath()
        ctx.restoreGState()
    }

    func berry(_ ctx: CGContext, _ c: CGPoint, _ r: CGFloat) {
        ctx.saveGState()
        ctx.addEllipse(in: circle(c, r))
        ctx.clip()
        let gradient = CGGradient(colorsSpace: PrintRaster.outputSpace, colors: [color(0xFF6B6B), color(0xD01F2A), color(0x7D0F16)] as CFArray,
                                  locations: [0, 0.5, 1])!
        ctx.drawRadialGradient(gradient, startCenter: CGPoint(x: c.x - r * 0.35, y: c.y - r * 0.35), startRadius: r * 0.1, endCenter: c, endRadius: r,
                               options: [.drawsAfterEndLocation])
        ctx.restoreGState()
        ctx.setFillColor(color(0xFFFFFF, alpha: 0.75))
        ctx.fillEllipse(in: circle(CGPoint(x: c.x - r * 0.35, y: c.y - r * 0.38), r * 0.18))
    }

    func paintSnowflakes(_ ctx: CGContext, bounds b: CGRect, photo p: CGRect, index: Int) {
        let m = mm
        let mat = p.insetBy(dx: -1.6 * m, dy: -1.6 * m)
        ctx.setFillColor(color(0xFFFFFF))
        ctx.fill(mat)
        ctx.saveGState()
        clipOutside(ctx, b, mat)
        var random = SeededRandom(7 &+ UInt64(index))
        let margin = p.minY - b.minY
        for _ in 0..<46 {
            let side = random.int(4)
            let x: CGFloat, y: CGFloat
            switch side {
            case 0: x = random.uniform(b.minX, b.maxX); y = random.uniform(b.minY + 1.5 * m, b.minY + max(2 * m, margin - 2 * m))
            case 1: x = random.uniform(b.minX, b.maxX); y = random.uniform(b.maxY - max(2 * m, margin - 2 * m), b.maxY - 1.5 * m)
            case 2: y = random.uniform(b.minY, b.maxY); x = random.uniform(b.minX + 1.5 * m, p.minX - 2 * m)
            default: y = random.uniform(b.minY, b.maxY); x = random.uniform(p.maxX + 2 * m, b.maxX - 1.5 * m)
            }
            snowflake(ctx, CGPoint(x: x, y: y), radius: random.uniform(1.4, 3.6) * m, rotation: random.uniform(0, 1), alpha: random.uniform(0.55, 0.95))
        }
        ctx.restoreGState()
    }

    func snowflake(_ ctx: CGContext, _ c: CGPoint, radius r: CGFloat, rotation: CGFloat, alpha: CGFloat) {
        ctx.saveGState()
        ctx.translateBy(x: c.x, y: c.y)
        ctx.rotate(by: rotation)
        ctx.setStrokeColor(color(0xFFFFFF, alpha: alpha))
        ctx.setLineWidth(r * 0.09)
        ctx.setLineCap(.round)
        for k in 0..<6 {
            ctx.saveGState()
            ctx.rotate(by: CGFloat(k) * .pi / 3)
            ctx.move(to: .zero)
            ctx.addLine(to: CGPoint(x: r, y: 0))
            for (f, bl) in [(0.45, 0.32), (0.72, 0.22)] as [(CGFloat, CGFloat)] {
                for sign in [-1.0, 1.0] as [CGFloat] {
                    ctx.move(to: CGPoint(x: r * f, y: 0))
                    ctx.addLine(to: CGPoint(x: r * f + r * bl * 0.6, y: sign * r * bl))
                }
            }
            ctx.strokePath()
            ctx.restoreGState()
        }
        ctx.restoreGState()
    }

    func paintCandyCane(_ ctx: CGContext, bounds b: CGRect, photo p: CGRect) {
        let m = mm
        ctx.saveGState()
        clipOutside(ctx, b, p)
        ctx.setFillColor(color(0xC8202C))
        let stripe = 4.2 * m
        let h = b.height
        var k = -Int(h / stripe) - 2
        while CGFloat(k) * stripe * 2 < b.maxX + h {
            let x = b.minX + CGFloat(k) * stripe * 2
            ctx.addLines(between: [CGPoint(x: x, y: b.minY), CGPoint(x: x + stripe, y: b.minY),
                                   CGPoint(x: x + stripe - h, y: b.maxY), CGPoint(x: x - h, y: b.maxY)])
            ctx.closePath()
            k += 1
        }
        ctx.fillPath()
        ctx.restoreGState()
        ctx.setFillColor(color(0xFFFFFF))
        ctx.fill(p.insetBy(dx: -2.4 * m, dy: -2.4 * m))
    }

    static let goldStops: [(CGFloat, Int)] = [(0, 0x8A6A1F), (0.22, 0xF3DC8F), (0.45, 0xB8902F), (0.62, 0xFFF1B8), (0.8, 0xA67C22), (1, 0xE2C26A)]

    func goldGradient() -> CGGradient {
        CGGradient(colorsSpace: PrintRaster.outputSpace, colors: Self.goldStops.map { color($0.1) } as CFArray,
                   locations: Self.goldStops.map(\.0))!
    }

    /// Fills the current path with the gold gradient across `b`.
    func fillGold(_ ctx: CGContext, _ b: CGRect) {
        ctx.saveGState()
        ctx.clip()
        ctx.drawLinearGradient(goldGradient(), start: CGPoint(x: b.minX, y: b.minY), end: CGPoint(x: b.maxX, y: b.maxY), options: [])
        ctx.restoreGState()
    }

    func paintGreenGold(_ ctx: CGContext, bounds b: CGRect, photo p: CGRect, window w: Window, index: Int) {
        let m = mm
        let vignette = CGGradient(colorsSpace: PrintRaster.outputSpace, colors: [color(0x000000, alpha: 0), color(0x000000, alpha: 0.35)] as CFArray,
                                  locations: [0, 1])!
        ctx.drawRadialGradient(vignette, startCenter: CGPoint(x: b.midX, y: b.midY), startRadius: b.height * 0.2,
                               endCenter: CGPoint(x: b.midX, y: b.midY), endRadius: b.width * 0.7, options: [.drawsAfterEndLocation])
        ctx.saveGState()
        clipOutside(ctx, b, p)
        // Gold lines: drawn as stroked paths turned into fills so the gradient can paint them.
        for (off, lw) in [(2.2 * m, 0.55 * m), (4.0 * m, 0.25 * m)] {
            ctx.addPath(CGPath(rect: p.insetBy(dx: -off, dy: -off), transform: nil).copy(strokingWithWidth: lw, lineCap: .butt, lineJoin: .miter, miterLimit: 10))
            fillGold(ctx, b)
        }
        for (c, a0) in [(CGPoint(x: p.minX - 4 * m, y: p.minY - 4 * m), CGFloat.pi), (CGPoint(x: p.maxX + 4 * m, y: p.minY - 4 * m), -.pi / 2),
                        (CGPoint(x: p.minX - 4 * m, y: p.maxY + 4 * m), .pi / 2), (CGPoint(x: p.maxX + 4 * m, y: p.maxY + 4 * m), 0)] {
            let fan = CGMutablePath()
            for k in 0..<7 {
                let a = a0 + CGFloat(k) * (.pi / 2) / 6
                fan.move(to: c)
                fan.addLine(to: CGPoint(x: c.x + 5.5 * m * cos(a), y: c.y + 5.5 * m * sin(a)))
            }
            fan.addArc(center: c, radius: 5.5 * m, startAngle: a0, endAngle: a0 + .pi / 2, clockwise: false)
            ctx.addPath(fan.copy(strokingWithWidth: 0.3 * m, lineCap: .butt, lineJoin: .miter, miterLimit: 10))
            ctx.addPath(starPath(c, 1.6 * m))
            fillGold(ctx, b)
        }
        clipOutside(ctx, b, p.insetBy(dx: -7 * m, dy: -7 * m))
        var random = SeededRandom(5 &+ UInt64(index))
        for _ in 0..<26 {
            let c = CGPoint(x: random.uniform(b.minX + 3 * m, b.maxX - 3 * m), y: random.uniform(b.minY + 3 * m, b.maxY - 3 * m - w.band))
            ctx.addPath(starPath(c, random.uniform(0.5, 1.3) * m, rotation: random.uniform(0, 1)))
        }
        fillGold(ctx, b)
        ctx.restoreGState()
        // The greeting in gold, with a rule and a star each side.
        let size = 8.2 * m
        let font = SheetFont.scriptBold.ctFont(size: size)
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: greeting, attributes: [kCTFontAttributeName as NSAttributedString.Key: font]))
        let width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        let baseline = p.maxY + 4 * m + w.band * 0.70
        if let glyphs = textPath(line, origin: CGPoint(x: b.midX - width / 2, y: baseline)) {
            ctx.addPath(glyphs)
            fillGold(ctx, b)
        }
        for sign in [-1.0, 1.0] as [CGFloat] {
            let x0 = b.midX + sign * (width / 2 + 4 * m)
            let rule = CGMutablePath()
            rule.move(to: CGPoint(x: x0, y: baseline - 2.2 * m))
            rule.addLine(to: CGPoint(x: x0 + sign * 26 * m, y: baseline - 2.2 * m))
            ctx.addPath(rule.copy(strokingWithWidth: 0.3 * m, lineCap: .butt, lineJoin: .miter, miterLimit: 10))
            ctx.addPath(starPath(CGPoint(x: x0 + sign * 28 * m, y: baseline - 2.2 * m), 1.3 * m))
            fillGold(ctx, b)
        }
        text(ctx, String(decoration.greetingYear), at: CGPoint(x: b.midX, y: baseline + 4.6 * m), size: 3 * m, font: .serif, color: 0xE2C26A,
             align: .center, tracking: 0.9 * m)
    }

    // MARK: Occasions (S1, S2)

    func paintBirthday(_ ctx: CGContext, bounds b: CGRect, photo p: CGRect, window w: Window, index: Int) {
        let m = mm
        ctx.saveGState()
        clipOutside(ctx, b, p.insetBy(dx: -1.5 * m, dy: -1.5 * m))
        let colours = [0xE63946, 0xF4A261, 0x2A9D8F, 0x457B9D, 0xE9C46A, 0xB5179E, 0x43AA8B]
        var random = SeededRandom(21 &+ UInt64(index))
        let count = Int(260 * b.width * b.height / (1748 * 1181))
        for _ in 0..<count {
            let c = CGPoint(x: random.uniform(b.minX, b.maxX), y: random.uniform(b.minY, b.maxY))
            ctx.setFillColor(color(colours[random.int(colours.count)]))
            ctx.saveGState()
            ctx.translateBy(x: c.x, y: c.y)
            ctx.rotate(by: random.uniform(0, .pi))
            if random.uniform(0, 1) < 0.6 {
                ctx.fill(CGRect(x: -0.9 * m, y: -0.45 * m, width: 1.8 * m, height: 0.9 * m))
            } else {
                ctx.fillEllipse(in: circle(.zero, 0.6 * m))
            }
            ctx.restoreGState()
        }
        ctx.restoreGState()
        let baseline = p.maxY + w.band * 0.86
        let ribbon = CGRect(x: b.midX - 40 * m, y: baseline - 7.5 * m, width: 80 * m, height: 10 * m)
        ctx.addPath(CGPath(roundedRect: ribbon, cornerWidth: 2 * m, cornerHeight: 2 * m, transform: nil))
        ctx.setFillColor(color(0xFFFFFF))
        ctx.fillPath()
        text(ctx, "Happy Birthday!", at: CGPoint(x: b.midX, y: baseline), size: 7.2 * m, font: .scriptBold, color: 0xB5179E, align: .center)
    }

    func paintValentine(_ ctx: CGContext, bounds b: CGRect, photo p: CGRect, index: Int) {
        let m = mm
        let mat = p.insetBy(dx: -1.6 * m, dy: -1.6 * m)
        ctx.setFillColor(color(0xFFFFFF))
        ctx.fill(mat)
        ctx.saveGState()
        clipOutside(ctx, b, mat)
        var random = SeededRandom(14 &+ UInt64(index))
        for _ in 0..<70 {
            let x: CGFloat, y: CGFloat
            switch random.int(4) {
            case 0: x = random.uniform(b.minX, b.maxX); y = random.uniform(b.minY + 2 * m, p.minY - 2.5 * m)
            case 1: x = random.uniform(b.minX, b.maxX); y = random.uniform(p.maxY + 2.5 * m, b.maxY - 2 * m)
            case 2: y = random.uniform(b.minY, b.maxY); x = random.uniform(b.minX + 2 * m, p.minX - 3 * m)
            default: y = random.uniform(b.minY, b.maxY); x = random.uniform(p.maxX + 3 * m, b.maxX - 2 * m)
            }
            let size = random.uniform(2.2, 5.5) * m
            let path = heartPath(CGPoint(x: x, y: y), size: size, angle: random.uniform(-0.4, 0.4))
            ctx.addPath(path)
            if random.uniform(0, 1) < 0.5 {
                ctx.setFillColor(color([0xE5383B, 0xC9184A, 0xFF758F][random.int(3)], alpha: 0.9))
                ctx.fillPath()
            } else {
                ctx.setStrokeColor(color(0xC9184A, alpha: 0.8))
                ctx.setLineWidth(0.3 * m)
                ctx.strokePath()
            }
        }
        ctx.restoreGState()
    }

    func heartPath(_ c: CGPoint, size: CGFloat, angle: CGFloat) -> CGPath {
        let k = size / 32
        let path = CGMutablePath()
        for i in 0...60 {
            let t = 2 * CGFloat.pi * CGFloat(i) / 60
            let hx = 16 * pow(sin(t), 3)
            let hy = -(13 * cos(t) - 5 * cos(2 * t) - 2 * cos(3 * t) - cos(4 * t))
            let x = hx * k, y = hy * k
            let point = CGPoint(x: c.x + x * cos(angle) - y * sin(angle), y: c.y + x * sin(angle) + y * cos(angle))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

    // MARK: Helpers

    func color(_ hex: Int, alpha: CGFloat = 1) -> CGColor {
        let r = CGFloat((hex >> 16) & 0xFF) / 255, g = CGFloat((hex >> 8) & 0xFF) / 255, b = CGFloat(hex & 0xFF) / 255
        return CGColor(colorSpace: PrintRaster.outputSpace, components: [r, g, b, alpha])!
    }

    func circle(_ c: CGPoint, _ r: CGFloat) -> CGRect { CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r) }

    func starPath(_ c: CGPoint, _ r: CGFloat, rotation: CGFloat = -.pi / 2, inner: CGFloat = 0.4) -> CGPath {
        let path = CGMutablePath()
        for i in 0..<10 {
            let a = rotation + CGFloat(i) * .pi / 5
            let rr = i % 2 == 0 ? r : r * inner
            let point = CGPoint(x: c.x + rr * cos(a), y: c.y + rr * sin(a))
            if i == 0 { path.move(to: point) } else { path.addLine(to: point) }
        }
        path.closeSubpath()
        return path
    }

    /// Clips to everything in `bounds` except `hole` (decorations never fall on the photo).
    func clipOutside(_ ctx: CGContext, _ bounds: CGRect, _ hole: CGRect) {
        ctx.addRect(bounds.insetBy(dx: -bounds.width, dy: -bounds.height))
        ctx.addRect(hole)
        ctx.clip(using: .evenOdd)
    }

    func softShadow(_ ctx: CGContext, _ r: CGRect, offset: CGFloat, alpha: CGFloat) {
        for i in stride(from: 8, to: 0, by: -1) {
            let e = CGFloat(i) * offset / 8
            ctx.setFillColor(color(0x000000, alpha: alpha / 8))
            ctx.fill(CGRect(x: r.minX + offset * 0.4 - e, y: r.minY + offset * 0.6 - e, width: r.width + 2 * e, height: r.height + 2 * e))
        }
    }

    // MARK: Text

    enum Align { case left, center, right }

    /// The width of a line of text.
    static func width(of string: String, size: CGFloat, font: SheetFont, tracking: CGFloat = 0) -> CGFloat {
        guard !string.isEmpty else { return 0 }
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: [
            kCTFontAttributeName as NSAttributedString.Key: font.ctFont(size: size),
            kCTKernAttributeName as NSAttributedString.Key: tracking,
        ]))
        return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil)) - tracking
    }

    /// A text made to fit: as it is when there is room; else smaller, down to half its size; and if that is
    /// not enough, cut with an ellipsis. `measure` gives the width of a text at a size.
    static func fitted(_ string: String, size: CGFloat, maxWidth: CGFloat, measure: (String, CGFloat) -> CGFloat) -> (string: String, size: CGFloat) {
        let full = measure(string, size)
        guard full > maxWidth, maxWidth > 0 else { return (string, size) }
        let smallest = size / 2
        // A little under the exact size: the width of a text is not quite in proportion to it.
        let smaller = size * maxWidth / full * 0.99
        if smaller >= smallest, measure(string, smaller) <= maxWidth { return (string, smaller) }
        let characters = Array(string)
        func cut(_ count: Int) -> String { String(characters.prefix(count)).trimmingCharacters(in: .whitespaces) + "…" }
        var fits = 0, tooMany = characters.count
        while tooMany - fits > 1 {
            let middle = (fits + tooMany) / 2
            if measure(cut(middle), smallest) <= maxWidth { fits = middle } else { tooMany = middle }
        }
        return (cut(fits), smallest)
    }

    /// Draws `string` with its baseline at `point.y`; returns its width. Empty strings draw nothing.
    /// A text wider than `maxWidth` is made to fit (`fitted`).
    @discardableResult
    func text(_ ctx: CGContext, _ string: String, at point: CGPoint, size: CGFloat, font: SheetFont, color hex: Int,
              align: Align = .left, tracking: CGFloat = 0, maxWidth: CGFloat = .infinity) -> CGFloat {
        let (string, size) = Self.fitted(string, size: size, maxWidth: maxWidth) { Self.width(of: $0, size: $1, font: font, tracking: tracking) }
        return text(ctx, string, at: point, size: size, font: font, colorRef: color(hex), align: align, tracking: tracking)
    }

    @discardableResult
    func text(_ ctx: CGContext, _ string: String, at point: CGPoint, size: CGFloat, font: SheetFont, colorRef: CGColor,
              align: Align = .left, tracking: CGFloat = 0) -> CGFloat {
        guard !string.isEmpty else { return 0 }
        let attributes: [NSAttributedString.Key: Any] = [
            kCTFontAttributeName as NSAttributedString.Key: font.ctFont(size: size),
            kCTForegroundColorAttributeName as NSAttributedString.Key: colorRef,
            kCTKernAttributeName as NSAttributedString.Key: tracking,
        ]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
        var width = CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        if tracking != 0 { width -= tracking }
        let x: CGFloat = switch align {
        case .left: point.x
        case .center: point.x - width / 2
        case .right: point.x - width
        }
        ctx.saveGState()
        // The canvas is flipped (y down): flip the text back.
        ctx.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
        ctx.textPosition = CGPoint(x: x, y: point.y)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
        return width
    }

    /// The outline of a line of text, for fills such as gold.
    func textPath(_ line: CTLine, origin: CGPoint) -> CGPath? {
        let path = CGMutablePath()
        guard let runs = CTLineGetGlyphRuns(line) as? [CTRun] else { return nil }
        for run in runs {
            let attributes = CTRunGetAttributes(run) as NSDictionary
            // Checked, not forced: a run without a font is skipped instead of stopping the app.
            guard let value = attributes[kCTFontAttributeName as String] else { continue }
            let fontValue = value as CFTypeRef
            guard CFGetTypeID(fontValue) == CTFontGetTypeID() else { continue }
            let font = unsafeDowncast(fontValue, to: CTFont.self)
            let count = CTRunGetGlyphCount(run)
            var glyphs = [CGGlyph](repeating: 0, count: count)
            var positions = [CGPoint](repeating: .zero, count: count)
            CTRunGetGlyphs(run, CFRange(location: 0, length: count), &glyphs)
            CTRunGetPositions(run, CFRange(location: 0, length: count), &positions)
            for (glyph, position) in zip(glyphs, positions) {
                // Glyph outlines are y-up: flip them into the canvas.
                var transform = CGAffineTransform(translationX: origin.x + position.x, y: origin.y - position.y).scaledBy(x: 1, y: -1)
                if let outline = CTFontCreatePathForGlyph(font, glyph, &transform) { path.addPath(outline) }
            }
        }
        return path
    }

    /// Text along a circle (the postmark): centred on `angle`, reading outwards on top, inwards below. A text
    /// longer than `maxAngle` (radians) is made to fit (`fitted`).
    func arcText(_ ctx: CGContext, _ string: String, centre c: CGPoint, radius: CGFloat, angle: CGFloat, outward: Bool, size: CGFloat, color: CGColor,
                 maxAngle: CGFloat = .infinity) {
        guard !string.isEmpty else { return }
        let (string, size) = Self.fitted(string, size: size, maxWidth: maxAngle * radius) { string, size in
            string.reduce(0) { $0 + Self.width(of: String($1), size: size, font: .sansBold) } + size * 0.07 * CGFloat(max(0, string.count - 1))
        }
        let font = SheetFont.sansBold.ctFont(size: size)
        let characters = string.map { String($0) }
        let widths = characters.map { character -> CGFloat in
            let line = CTLineCreateWithAttributedString(NSAttributedString(string: character, attributes: [kCTFontAttributeName as NSAttributedString.Key: font]))
            return CGFloat(CTLineGetTypographicBounds(line, nil, nil, nil))
        }
        let spacing = size * 0.07
        let total = widths.reduce(0, +) + spacing * CGFloat(max(0, characters.count - 1))
        var a = outward ? angle - total / radius / 2 : angle + total / radius / 2
        for (character, width) in zip(characters, widths) {
            let mid = a + (width / 2 / radius) * (outward ? 1 : -1)
            ctx.saveGState()
            ctx.translateBy(x: c.x + radius * cos(mid), y: c.y + radius * sin(mid))
            ctx.rotate(by: mid + (outward ? .pi / 2 : -.pi / 2))
            text(ctx, character, at: CGPoint(x: 0, y: 0), size: size, font: .sansBold, colorRef: color, align: .center)
            ctx.restoreGState()
            a += (width + spacing) / radius * (outward ? 1 : -1)
        }
    }

    // MARK: Dates

    private func formatter(_ template: String) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = decoration.language.locale
        formatter.setLocalizedDateFormatFromTemplate(template)
        return formatter
    }

    /// "14 April 2024" / "14 aprile 2024".
    func longDate(_ date: Date?) -> String { date.map { formatter("dMMMMy").string(from: $0) } ?? "" }
    /// "14.04.2024".
    func numericDate(_ date: Date?) -> String {
        guard let date else { return "" }
        let f = DateFormatter()
        // The digits and the year of the calendar everyone reads on a photo, whatever the Mac is set to.
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "dd.MM.yyyy"
        return f.string(from: date)
    }
    /// "April 2024" / "aprile 2024".
    func monthYear(_ date: Date?) -> String { date.map { formatter("MMMMy").string(from: $0) } ?? "" }
    /// "APR · 2024".
    func shortMonthYear(_ date: Date?) -> String {
        guard let date else { return "" }
        let month = formatter("MMM").string(from: date).replacingOccurrences(of: ".", with: "")
        return "\(month) · \(Calendar(identifier: .gregorian).component(.year, from: date))"
    }
    /// "14 IV 24", as on a postmark.
    func postmarkDate(_ date: Date?) -> String {
        guard let date else { return "" }
        let parts = Calendar(identifier: .gregorian).dateComponents([.day, .month, .year], from: date)
        let roman = ["I", "II", "III", "IV", "V", "VI", "VII", "VIII", "IX", "X", "XI", "XII"]
        return "\(parts.day ?? 1) \(roman[((parts.month ?? 1) - 1) % 12]) \(String(format: "%02d", (parts.year ?? 0) % 100))"
    }
}

/// The faces of the printed texts: macOS fonts, with the system font if one is missing.
enum SheetFont: Sendable {
    case sans, sansBold, serif, serifBold, serifItalic, hand, typewriter, script, scriptBold

    var postScriptName: String {
        switch self {
        case .sans: "HelveticaNeue"
        case .sansBold: "HelveticaNeue-Bold"
        case .serif: "Baskerville"
        case .serifBold: "Baskerville-SemiBold"
        case .serifItalic: "Baskerville-Italic"
        case .hand: "BradleyHandITCTT-Bold"
        case .typewriter: "AmericanTypewriter"
        case .script: "SnellRoundhand"
        case .scriptBold: "SnellRoundhand-Bold"
        }
    }

    func ctFont(size: CGFloat) -> CTFont {
        CTFontCreateWithName(postScriptName as CFString, size, nil)
    }
}

/// Drawing on a printer raster with the origin at the top-left corner, y going down.
enum SheetCanvas {
    static func draw(on bitmap: inout PrintRaster.Bitmap, _ body: (CGContext) -> Void) {
        let width = bitmap.width, height = bitmap.height
        bitmap.pixels.withUnsafeMutableBytes { raw in
            guard let ctx = CGContext(data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: PrintRaster.outputSpace,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            else { return }
            ctx.translateBy(x: 0, y: CGFloat(height))
            ctx.scaleBy(x: 1, y: -1)
            ctx.setShouldAntialias(true)
            body(ctx)
        }
    }
}
