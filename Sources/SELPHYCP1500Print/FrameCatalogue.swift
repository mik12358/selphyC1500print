import CoreGraphics
import Foundation

// The catalogue of frames (1.2): what each style is, in one place.
//
// Adding a frame:
//  1. a case in `SheetStyle` (its raw value is what Settings keep: never rename one);
//  2. a design below (group, title, texts used, backdrop, where the photo goes, what is drawn);
//  3. its line in `SheetStyle.design`, which the compiler asks for;
//  4. the Italian entry of its title in `ItalianStrings.swift`.
// `SheetDecorationTests` then runs it through the photo checks with one to four photos
// (photo pixels exact, proportions kept, something drawn around it, the same every time).
// Drawing helpers shared by the designs (text, dates, stamps, holly, gold...) are on `SheetPainter`.

/// What one frame style is made of.
protocol FrameDesign: Sendable {
    /// The submenu of the Frame picker it belongs to.
    var group: SheetStyle.Group { get }
    /// The name in the Frame picker (through `tr`).
    var title: String { get }
    /// The photo texts it writes (the inspector shows only the fields used).
    var texts: FrameTexts { get }
    /// The colour behind the frame and around the photos of a sheet of several; nil: white.
    var backdrop: Int? { get }
    /// Whether the place keeps its own orientation instead of turning with the photo.
    var keepsPlaceOrientation: Bool { get }
    /// The radius of the photo's corners, as a part of its shorter side; 0: square, the photo whole.
    var cornerRadius: CGFloat { get }
    /// Where the photo goes in its place (it is then scaled whole into `rect`, centred).
    func window(_ place: FramePlace) -> FrameWindow
    /// What is drawn around the photo, after the backdrop and before the photo is pasted.
    func paint(_ frame: FramePainting)
}

extension FrameDesign {
    var texts: FrameTexts { [] }
    var backdrop: Int? { nil }
    var keepsPlaceOrientation: Bool { false }
    var cornerRadius: CGFloat { 0 }
    func paint(_ frame: FramePainting) {}
}

/// The photo texts a frame writes.
struct FrameTexts: OptionSet, Sendable {
    let rawValue: Int
    static let caption = FrameTexts(rawValue: 1)
    static let date = FrameTexts(rawValue: 2)
    static let place = FrameTexts(rawValue: 4)
}

/// Where the photo goes, and what surrounds it.
struct FrameWindow {
    var rect: CGRect
    /// The paper the photo is printed on (stamps, deckle-edged print, album print, washi print).
    var paper: CGRect = .null
    /// The height of the band under the photo, in dots.
    var band: CGFloat = 0
}

/// A place of the sheet, upright for the photo, while its window is chosen.
struct FramePlace {
    let painter: SheetPainter
    let bounds: CGRect
    let photo: CGSize

    var mm: CGFloat { painter.mm }
    var layout: SheetLayout { painter.layout }

    /// The bounds less margins in millimetres (left, top, right, bottom), with a band under the photo.
    func inset(_ l: CGFloat, _ t: CGFloat, _ r: CGFloat, _ bottom: CGFloat, band: CGFloat = 0) -> FrameWindow {
        let b = bounds, m = mm
        return FrameWindow(rect: CGRect(x: b.minX + l * m, y: b.minY + t * m, width: b.width - (l + r) * m, height: b.height - (t + bottom) * m),
                           band: band * m)
    }

    /// A paper that hugs the photo: sized from the photo's proportions, centred (or moved left
    /// to leave room on the right, or up to leave room at the bottom).
    func hugging(margin: CGFloat, border: CGFloat, band: CGFloat, reserveRight: CGFloat = 0, reserveBottom: CGFloat = 0) -> FrameWindow {
        let b = bounds, m = mm
        let availW = b.width - 2 * margin * m - 2 * border * m - reserveRight * m
        let availH = b.height - 2 * margin * m - 2 * border * m - band * m - reserveBottom * m
        let s = min(availW / photo.width, availH / photo.height)
        let pw = photo.width * s + 2 * border * m, ph = photo.height * s + 2 * border * m + band * m
        let x = reserveRight > 0 ? b.minX + margin * m : b.midX - pw / 2
        let paper = CGRect(x: x, y: (b.minY + b.maxY - reserveBottom * m) / 2 - ph / 2, width: pw, height: ph)
        let rect = CGRect(x: paper.minX + border * m, y: paper.minY + border * m,
                          width: paper.width - 2 * border * m, height: paper.height - 2 * border * m - band * m)
        return FrameWindow(rect: rect, paper: paper, band: band * m)
    }
}

/// Everything a design draws with: the context (flipped: y grows downwards), the place, the
/// photo's final rectangle, its window and texts, and its index on the sheet (for scatter seeds).
struct FramePainting {
    let painter: SheetPainter
    let ctx: CGContext
    let bounds: CGRect
    let photo: CGRect
    let window: FrameWindow
    let texts: SheetTexts
    let index: Int

    var mm: CGFloat { painter.mm }
    var layout: SheetLayout { painter.layout }
    var decoration: SheetDecoration { painter.decoration }
    /// The top of the band under the photo.
    var below: CGFloat { photo.maxY }
}

extension SheetStyle {
    /// The design of each style: the one list of frames.
    var design: any FrameDesign {
        switch self {
        case .plain: return NoFrame()
        case .polaroid: return PolaroidCaption()
        case .classic: return ClassicCaption()
        case .typewriter: return TypewriterCaption()
        case .dateOnly: return DateOnlyCaption()
        case .stamp: return StampFrame(title: tr("Stamp"), band: 0)
        case .stampValue: return StampFrame(title: tr("Stamp with caption and year"), band: 6.5, texts: [.caption, .date])
        case .stampPostmark: return StampFrame(title: tr("Stamp with postmark"), band: 0, texts: [.date, .place], postmark: true)
        case .mat: return MatFrame()
        case .film: return FilmFrame()
        case .deckle: return DeckleFrame()
        case .album: return AlbumFrame()
        case .washi: return WashiFrame()
        case .rounded: return RoundedFrame()
        case .calendar: return CalendarFrame()
        case .holly: return HollyFrame()
        case .snowflakes: return SnowflakesFrame()
        case .candyCane: return CandyCaneFrame()
        case .greenGold: return GreenGoldFrame()
        case .birthday: return BirthdayFrame()
        case .valentine: return ValentineFrame()
        }
    }
}

// MARK: - No frame

struct NoFrame: FrameDesign {
    var group: SheetStyle.Group { .noFrame }
    var title: String { tr("No frame") }
    func window(_ place: FramePlace) -> FrameWindow { FrameWindow(rect: place.bounds) }
}

// MARK: - Captions and dates (D1, D3, D4, D6)

struct PolaroidCaption: FrameDesign {
    var group: SheetStyle.Group { .captions }
    var title: String { tr("Instant photo") }
    var texts: FrameTexts { [.caption, .date] }
    func window(_ place: FramePlace) -> FrameWindow { place.inset(0, 6, 0, 24, band: 24) }
    func paint(_ f: FramePainting) {
        let p = f.painter, m = f.mm, b = f.bounds
        p.text(f.ctx, f.texts.caption, at: CGPoint(x: b.midX, y: f.below + f.window.band * 0.52), size: 6 * m, font: .hand, color: 0x1F2A44, align: .center,
               maxWidth: b.width - 6 * m)
        p.text(f.ctx, p.longDate(f.texts.date), at: CGPoint(x: b.midX, y: f.below + f.window.band * 0.84), size: 4.2 * m, font: .hand,
               color: 0x5A6275, align: .center)
    }
}

struct ClassicCaption: FrameDesign {
    var group: SheetStyle.Group { .captions }
    var title: String { tr("Classic caption") }
    var texts: FrameTexts { [.caption, .date] }
    func window(_ place: FramePlace) -> FrameWindow { place.inset(9, 9, 9, 9 + 15, band: 15) }
    func paint(_ f: FramePainting) {
        let p = f.painter, m = f.mm, b = f.bounds
        p.text(f.ctx, f.texts.caption, at: CGPoint(x: b.midX, y: f.below + f.window.band * 0.50), size: 5 * m, font: .serifItalic,
               color: 0x2B2B2B, align: .center, maxWidth: b.width - 6 * m)
        p.text(f.ctx, p.monthYear(f.texts.date).uppercased(with: f.decoration.language.locale),
               at: CGPoint(x: b.midX, y: f.below + f.window.band * 0.86), size: 2.6 * m, font: .serif, color: 0x7A7A7A, align: .center,
               tracking: 0.9 * m)
    }
}

struct TypewriterCaption: FrameDesign {
    var group: SheetStyle.Group { .captions }
    var title: String { tr("Typewriter") }
    var texts: FrameTexts { [.caption, .date] }
    func window(_ place: FramePlace) -> FrameWindow { place.inset(8, 8, 8, 8 + 13, band: 13) }
    func paint(_ f: FramePainting) {
        let p = f.painter, m = f.mm
        p.text(f.ctx, f.texts.caption, at: CGPoint(x: f.photo.minX, y: f.below + f.window.band * 0.48), size: 4 * m, font: .typewriter, color: 0x262626,
               maxWidth: f.bounds.maxX - 3 * m - f.photo.minX)
        p.text(f.ctx, p.numericDate(f.texts.date), at: CGPoint(x: f.photo.minX, y: f.below + f.window.band * 0.86), size: 3.2 * m,
               font: .typewriter, color: 0x6B6B6B)
    }
}

struct DateOnlyCaption: FrameDesign {
    var group: SheetStyle.Group { .captions }
    var title: String { tr("Date only") }
    var texts: FrameTexts { [.date] }
    func window(_ place: FramePlace) -> FrameWindow { place.inset(4, 4, 4, 4 + 7, band: 7) }
    func paint(_ f: FramePainting) {
        f.painter.text(f.ctx, f.painter.longDate(f.texts.date), at: CGPoint(x: f.photo.maxX, y: f.below + f.window.band * 0.66), size: 3 * f.mm,
                       font: .sans, color: 0x8A8A8A, align: .right)
    }
}

// MARK: - Stamps (F1, F2, F3; F5 and F6 are the same frames on a portrait photo and on several photos)

struct StampFrame: FrameDesign {
    let title: String
    /// The band under the photo for the caption and year (millimetres).
    let band: CGFloat
    var texts: FrameTexts = []
    /// A postmark and wavy cancel lines beside the stamp (with several photos per sheet too,
    /// smaller: owner's choice, 2026-12-13).
    var postmark = false

    var group: SheetStyle.Group { .stamps }
    var backdrop: Int? { 0xE7E2D6 }
    func window(_ place: FramePlace) -> FrameWindow {
        guard postmark else { return place.hugging(margin: 4.2, border: 3.5, band: band) }
        let room = 22 * place.painter.postmarkScale(place.bounds)
        return place.painter.postmarkBelow(place.bounds)
            ? place.hugging(margin: 4.2, border: 3.5, band: band, reserveBottom: room)
            : place.hugging(margin: 4.2, border: 3.5, band: band, reserveRight: room)
    }
    func paint(_ f: FramePainting) {
        f.painter.paintStamp(f.ctx, bounds: f.bounds, photo: f.photo, window: f.window, texts: f.texts,
                             value: band > 0, withPostmark: postmark)
    }
}

// MARK: - Classic frames (G1 to G5, and the rounded corners of 2.4)

struct MatFrame: FrameDesign {
    var group: SheetStyle.Group { .classic }
    var title: String { tr("Gallery mat") }
    /// The year follows the caption.
    var texts: FrameTexts { [.caption, .date] }
    var backdrop: Int? { 0xF2EEE6 }
    func window(_ place: FramePlace) -> FrameWindow { place.inset(15, 12, 15, 17) }
    func paint(_ f: FramePainting) { f.painter.paintMat(f.ctx, bounds: f.bounds, photo: f.photo, texts: f.texts) }
}

struct FilmFrame: FrameDesign {
    var group: SheetStyle.Group { .classic }
    var title: String { tr("35 mm film") }
    var backdrop: Int? { 0x141414 }
    func window(_ place: FramePlace) -> FrameWindow { place.inset(4, 14, 4, 14) }
    func paint(_ f: FramePainting) { f.painter.paintFilm(f.ctx, bounds: f.bounds, photo: f.photo, index: f.index) }
}

struct DeckleFrame: FrameDesign {
    var group: SheetStyle.Group { .classic }
    var title: String { tr("Deckle-edged print") }
    var texts: FrameTexts { [.date] }
    var backdrop: Int? { 0xE7E2D6 }
    func window(_ place: FramePlace) -> FrameWindow { place.hugging(margin: 6, border: 5, band: 5) }
    func paint(_ f: FramePainting) { f.painter.paintDeckle(f.ctx, photo: f.photo, window: f.window, texts: f.texts) }
}

struct AlbumFrame: FrameDesign {
    var group: SheetStyle.Group { .classic }
    var title: String { tr("Album page") }
    var texts: FrameTexts { [.caption, .date] }
    var backdrop: Int? { 0x1C1C1B }
    func window(_ place: FramePlace) -> FrameWindow { place.hugging(margin: 7, border: 5.5, band: 0, reserveBottom: 11) }
    func paint(_ f: FramePainting) { f.painter.paintAlbum(f.ctx, bounds: f.bounds, photo: f.photo, window: f.window, texts: f.texts) }
}

struct WashiFrame: FrameDesign {
    var group: SheetStyle.Group { .classic }
    var title: String { tr("Washi tape") }
    var backdrop: Int? { 0xE7E2D6 }
    func window(_ place: FramePlace) -> FrameWindow { place.hugging(margin: 9, border: 5, band: 0) }
    func paint(_ f: FramePainting) { f.painter.paintWashi(f.ctx, bounds: f.bounds, photo: f.photo, window: f.window) }
}

/// Rounded corners on white paper, which can be cut out along them (owner's request and example, 2027-01-02). Alone on the sheet
/// the photo has a thin white border, which survives the shift of a borderless print; with others, the one chosen for the sheet.
struct RoundedFrame: FrameDesign {
    var group: SheetStyle.Group { .classic }
    var title: String { tr("Rounded corners") }
    var cornerRadius: CGFloat { 0.12 }
    func window(_ place: FramePlace) -> FrameWindow { place.layout == .one ? place.inset(3, 3, 3, 3) : FrameWindow(rect: place.bounds) }
}

// MARK: - Calendar (T2)

struct CalendarFrame: FrameDesign {
    var group: SheetStyle.Group { .calendar }
    var title: String { tr("Month calendar") }
    /// The photo sits above the month (beside it in a low strip), whatever way it lies.
    var keepsPlaceOrientation: Bool { true }
    func window(_ place: FramePlace) -> FrameWindow {
        let b = place.bounds, m = place.mm
        if SheetPainter.monthIsBeside(b) {
            return FrameWindow(rect: CGRect(x: b.minX + 8 * m, y: b.minY + 8 * m, width: b.width * 0.48 - 8 * m, height: b.height - 16 * m))
        }
        let top = b.height * 0.40
        return FrameWindow(rect: CGRect(x: b.minX + 8 * m, y: b.minY + 8 * m, width: b.width - 16 * m, height: top - 8 * m))
    }
    func paint(_ f: FramePainting) { f.painter.paintCalendar(f.ctx, bounds: f.bounds, photo: f.photo) }
}

// MARK: - Christmas (N1, N2, N4, N9; N6 is holly with two photos)

struct HollyFrame: FrameDesign {
    var group: SheetStyle.Group { .christmas }
    var title: String { tr("Holly") }
    func window(_ place: FramePlace) -> FrameWindow { place.inset(13, 13, 13, 13 + 9, band: 9) }
    func paint(_ f: FramePainting) { f.painter.paintHolly(f.ctx, bounds: f.bounds, photo: f.photo, window: f.window) }
}

struct SnowflakesFrame: FrameDesign {
    var group: SheetStyle.Group { .christmas }
    var title: String { tr("Snowflakes") }
    var backdrop: Int? { 0x9E1B25 }
    func window(_ place: FramePlace) -> FrameWindow { place.inset(12, 12, 12, 12) }
    func paint(_ f: FramePainting) { f.painter.paintSnowflakes(f.ctx, bounds: f.bounds, photo: f.photo, index: f.index) }
}

struct CandyCaneFrame: FrameDesign {
    var group: SheetStyle.Group { .christmas }
    var title: String { tr("Candy cane") }
    func window(_ place: FramePlace) -> FrameWindow { place.inset(11, 11, 11, 11) }
    func paint(_ f: FramePainting) { f.painter.paintCandyCane(f.ctx, bounds: f.bounds, photo: f.photo) }
}

struct GreenGoldFrame: FrameDesign {
    var group: SheetStyle.Group { .christmas }
    var title: String { tr("Green and gold") }
    var backdrop: Int? { 0x0E3B2C }
    func window(_ place: FramePlace) -> FrameWindow { place.inset(10, 10, 10, 10 + 12, band: 12) }
    func paint(_ f: FramePainting) { f.painter.paintGreenGold(f.ctx, bounds: f.bounds, photo: f.photo, window: f.window, index: f.index) }
}

// MARK: - Other occasions (S1, S2)

struct BirthdayFrame: FrameDesign {
    var group: SheetStyle.Group { .occasions }
    var title: String { tr("Birthday") }
    func window(_ place: FramePlace) -> FrameWindow { place.inset(12, 12, 12, 12 + 11, band: 11) }
    func paint(_ f: FramePainting) { f.painter.paintBirthday(f.ctx, bounds: f.bounds, photo: f.photo, window: f.window, index: f.index) }
}

struct ValentineFrame: FrameDesign {
    var group: SheetStyle.Group { .occasions }
    var title: String { tr("Valentine's Day") }
    var backdrop: Int? { 0xF9DFE3 }
    func window(_ place: FramePlace) -> FrameWindow { place.inset(11, 11, 11, 11) }
    func paint(_ f: FramePainting) { f.painter.paintValentine(f.ctx, bounds: f.bounds, photo: f.photo, index: f.index) }
}
