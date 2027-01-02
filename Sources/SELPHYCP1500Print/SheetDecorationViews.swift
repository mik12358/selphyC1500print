import CoreGraphics
import Foundation
import SwiftUI

/// The choice of captions, dates and frames, and the texts of the photo on screen (1.2).
struct FrameControls: View {
    @Environment(AppSettings.self) private var settings
    let photo: URL?
    /// Beside the sheets of several photos, where a frame can be dragged onto one of them.
    var onSheets = false

    var body: some View {
        @Bindable var settings = settings
        let captions = PhotoCaptions.shared
        // The fields follow the frame of the photo on screen (its own, or the one of all photos).
        let style = PhotoFrames.shared.style(for: photo, default: settings.sheetStyle)
        VStack(alignment: .leading, spacing: 6) {
            FrameStrip(photo: photo)
            Text(!onSheets
                 ? tr("Click a frame to choose it. The photo is made smaller to leave room for it, never cropped.")
                 : tr("Click a frame for all the photos, or drag it onto one photo for that photo only (right-click the photo to go back). The photos are made smaller, never cropped."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let photo, style.usesCaption || style.usesPlace || style.usesDate {
                HStack(spacing: 10) {
                    if style.usesCaption {
                        TextField(tr("Caption"), text: Binding(get: { captions.caption(for: photo) },
                                                                 set: { captions.setCaption($0, for: photo) }))
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 260)
                    }
                    if style.usesPlace {
                        TextField(tr("Place in the postmark"), text: Binding(get: { captions.place(for: photo) },
                                                                             set: { captions.setPlace($0, for: photo) }))
                            .textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 200)
                    }
                    if style.usesDate, let known = captions.knownDate(for: photo) {
                        Text(known.map {
                            trf("Date taken: %@", $0.formatted(Date.FormatStyle(date: .long, time: .omitted).locale(settings.language.locale)))
                        } ?? tr("The photo has no date taken: none is printed."))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            if style == .calendar {
                HStack(spacing: 10) {
                    Picker(tr("Month"), selection: $settings.calendarMonth) {
                        ForEach(1...12, id: \.self) { month in
                            Text(monthName(month)).tag(month)
                        }
                    }
                    .frame(maxWidth: 200)
                    Stepper(value: $settings.calendarYear, in: 2000...2100) {
                        Text(String(settings.calendarYear)).monospacedDigit()
                    }
                }
            }
        }
    }

    private func monthName(_ month: Int) -> String {
        let formatter = DateFormatter()
        formatter.locale = settings.language.locale
        return formatter.standaloneMonthSymbols[month - 1].capitalized(with: settings.language.locale)
    }
}

/// The sheet as it will print with its frame, the photo on screen in its place (the other
/// places, with several photos per sheet, show the frame only).
struct DecoratedSheetPreview: View {
    @Environment(AppSettings.self) private var settings
    let image: CGImage
    let photo: URL?
    let layout: SheetLayout

    @State private var rendered: CGImage?
    /// What `rendered` shows.
    @State private var drawn: Key?
    /// The photo as its adjustments change, drawn in the same frame.
    @State private var photos = NewestWaiting()

    private var decoration: SheetDecoration {
        SheetDecoration(style: PhotoFrames.shared.style(for: photo, default: settings.sheetStyle),
                        texts: [PhotoCaptions.shared.shownTexts(for: photo)],
                        calendarYear: settings.calendarYear, calendarMonth: settings.calendarMonth,
                        greetingYear: Calendar(identifier: .gregorian).component(.year, from: Date()), language: settings.language,
                        spacing: settings.sheetSpacing)
    }

    var body: some View {
        let decoration = self.decoration, paper = settings.sheetPaper
        GeometryReader { geometry in
            ZStack {
                if let rendered {
                    Image(decorative: rendered, scale: 1)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .overlay(Rectangle().stroke(Color.secondary, lineWidth: 1))
                        .padding(12)
                        .frame(width: geometry.size.width, height: geometry.size.height)
                } else {
                    ProgressView()
                }
            }
        }
        .task(id: Key(decoration: decoration, layout: layout, paper: paper, image: ObjectIdentifier(image))) {
            // The date, read in the background first (a date found changes the key: this task
            // stops and a new one draws the sheet with it, once).
            var decoration = decoration
            if let photo, decoration.style.usesDate, PhotoCaptions.shared.knownDate(for: photo) == nil {
                await PhotoCaptions.shared.loadDates(for: [photo])
                if Task.isCancelled { return }
                decoration = self.decoration
            }
            // While a caption is typed, every key changes the sheet: wait for a pause, so that
            // only the last text is drawn (a task replaced by a newer one is cancelled, and its
            // drawing stopped). Any other change (a frame chosen) is drawn at once.
            let key = Key(decoration: decoration, layout: layout, paper: paper, image: ObjectIdentifier(image))
            if rendered != nil, let drawn, drawn.layout == key.layout, drawn.paper == key.paper, drawn.image == key.image,
               decoration.differsOnlyInTexts(from: drawn.decoration) {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
            }
            // Another picture in the same frame, as at each step of a slider of the adjustments: the sheet follows it, and is not
            // left as it was until the slider stops.
            if rendered != nil, let drawn, drawn.differsOnlyInImage(from: key) {
                let image = image, decoration = decoration
                photos.run {
                    var decoration = decoration
                    decoration.colours = await frameColours()
                    guard let sheet = await Self.render(image: image, layout: layout, paper: paper, decoration: decoration),
                          // (Another frame, or a caption, drawn meanwhile: this one is old.)
                          self.drawn?.differsOnlyInImage(from: key) == true else { return }
                    rendered = sheet
                    self.drawn = key
                }
                return
            }
            // The photo on screen is the expected print: the frame's colours go the same way.
            decoration.colours = await frameColours()
            if Task.isCancelled { return }
            let sheet = await Self.render(image: image, layout: layout, paper: paper, decoration: decoration)
            if !Task.isCancelled, let sheet {
                rendered = sheet
                drawn = key
            }
        }
    }

    /// The frame's colours as they are expected to print, with the options of the preview; the
    /// design's own if the profile cannot be read (the preview of the photo then says so).
    private func frameColours() async -> FrameColours? {
        guard decoration.style != .plain, let profile = try? settings.readProfile() else { return nil }
        let intent = settings.renderingIntent, bpc = settings.blackPointCompensation
        let purpose = FrameColours.Purpose.preview(paperWhite: settings.simulatePaperWhite, monitorBlack: settings.previewMonitorBlack)
        return await Task.detached(priority: .userInitiated) {
            try? FrameColours.make(printerICC: profile, intent: intent, blackPointCompensation: bpc, purpose: purpose)
        }.value
    }

    private struct Key: Equatable {
        var decoration: SheetDecoration
        var layout: SheetLayout
        var paper: SheetPaper
        var image: ObjectIdentifier

        func differsOnlyInImage(from other: Key) -> Bool {
            image != other.image && layout == other.layout && paper == other.paper && decoration == other.decoration
        }
    }

    /// The whole Postcard, as printing makes it (shown portrait or landscape as it is held).
    nonisolated static func render(image: CGImage, layout: SheetLayout, paper: SheetPaper = .borderless, decoration: SheetDecoration) async -> CGImage? {
        await Background.run(priority: .userInitiated) { stop in
            guard let bitmap = try? PrintRaster.bitmap(from: image), !stop.isRaised else { return nil }
            var places: [PrintRaster.Bitmap?] = Array(repeating: nil, count: layout.rawValue)
            places[0] = bitmap
            let area = paper.area
            guard var sheet = try? PrintRaster.renderDecorated(places: places, layout: layout, area: area, fit: .fit, decoration: decoration),
                  !stop.isRaised
            else { return nil }
            if paper == .withBorder {
                var whole = PrintRaster.Bitmap(white: PrintRaster.postcardWidth, PrintRaster.postcardHeight)
                whole.paste(sheet, x: area.x, y: area.y)
                sheet = whole
            }
            // A single landscape photo prints turned on the portrait sheet: shown the way it is held.
            if layout == .one, decoration.style != .calendar, bitmap.width > bitmap.height {
                sheet = PrintRaster.turnedClockwise(sheet)
            }
            return stop.isRaised ? nil : try? PrintRaster.image(from: sheet)
        }
    }
}

// MARK: - Frames as small pictures

/// What a frame dragged from the strip carries: its style, behind a prefix that tells it from a
/// photo dragged between places (which carries its place number).
enum FrameDrag {
    static let prefix = "frame:"

    static func payload(_ style: SheetStyle) -> String { prefix + style.rawValue }

    static func style(from payload: String) -> SheetStyle? {
        guard payload.hasPrefix(prefix) else { return nil }
        return SheetStyle(rawValue: String(payload.dropFirst(prefix.count)))
    }
}

/// How the frame strip shows the frames (owner's choice, 2026-12-12: both, chosen in Settings).
enum FrameThumbnailStyle: String, CaseIterable, Identifiable, Sendable {
    /// The selected photo in each frame, as it prints.
    case photo
    /// A drawing of each frame: its mark and its colours, sharp at any size.
    case drawing

    var id: String { rawValue }

    var title: String {
        switch self {
        case .photo: tr("Selected photo in each frame")
        case .drawing: tr("Drawings of the frames")
        }
    }

    var explanation: String {
        switch self {
        case .photo: tr("The pictures of the frames show the photo on screen in each frame, as it prints.")
        case .drawing: tr("The pictures of the frames are simple drawings: each frame's mark and colours, easy to read.")
        }
    }
}

/// The frames as cards with their names, by group, in place of a menu: a click gives the frame to
/// every photo; a card dragged onto a photo of a sheet gives that photo its own frame.
struct FrameStrip: View {
    @Environment(AppSettings.self) private var settings
    let photo: URL?
    private let icons = FrameIcons.shared

    static let cardSize = CGSize(width: 128, height: 88)

    var body: some View {
        let own = PhotoFrames.shared.ownStyle(for: photo)
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 18) {
                ForEach(SheetStyle.Group.allCases, id: \.self) { group in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(group.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        HStack(alignment: .top, spacing: 8) {
                            ForEach(group.styles) { style in
                                tile(style, common: style == settings.sheetStyle, own: style == own)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 4)
            .padding(.horizontal, 3)
        }
        .scrollIndicators(.visible)
        .task(id: IconKey(photo: settings.frameThumbnails == .photo ? photo : nil,
                          adjustments: settings.frameThumbnails == .photo ? PhotoEdits.shared.adjustments(of: photo) : .none,
                          texts: settings.frameThumbnails == .photo ? photo.map { PhotoCaptions.shared.shownTexts(for: $0) } : nil,
                          style: settings.frameThumbnails, language: settings.language,
                          year: settings.calendarYear, month: settings.calendarMonth)) {
            if settings.frameThumbnails == .photo {
                // The photo's date, read in the background first (a date found changes the key:
                // this task stops and a new one draws the pictures with it).
                if let photo, PhotoCaptions.shared.knownDate(for: photo) == nil {
                    await PhotoCaptions.shared.loadDates(for: [photo])
                    if Task.isCancelled { return }
                }
                await icons.prepare(photo: photo, adjustments: PhotoEdits.shared.adjustments(of: photo), language: settings.language, calendarYear: settings.calendarYear,
                                    calendarMonth: settings.calendarMonth)
            }
        }
    }

    private struct IconKey: Equatable {
        var photo: URL?
        var adjustments: PhotoAdjustments
        /// The photo's caption, place and date: the pictures write them.
        var texts: SheetTexts?
        var style: FrameThumbnailStyle
        var language: AppLanguage
        var year: Int
        var month: Int
    }

    private func picture(_ style: SheetStyle) -> CGImage? {
        settings.frameThumbnails == .photo ? icons.icon(for: style) : icons.drawing(for: style)
    }

    /// One frame: a card with its picture and its name; outlined in the accent colour when it is the
    /// frame of all photos, with a badge when it is the photo on screen's own frame.
    private func tile(_ style: SheetStyle, common: Bool, own: Bool) -> some View {
        let card = Self.cardSize
        return VStack(spacing: 4) {
            ZStack {
                RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(common ? 0.13 : 0.07))
                if let image = picture(style) {
                    Image(decorative: image, scale: 1)
                        .resizable()
                        .interpolation(.high)
                        .aspectRatio(contentMode: .fit)
                        .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
                        .padding(7)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(width: card.width, height: card.height)
            .overlay(RoundedRectangle(cornerRadius: 8)
                .strokeBorder(common ? Color.accentColor : Color.primary.opacity(0.12), lineWidth: common ? 2.5 : 1))
            .overlay(alignment: .topTrailing) {
                if own {
                    Image(systemName: "photo.artframe")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(4)
                        .background(Circle().fill(Color.accentColor))
                        .offset(x: 5, y: -5)
                        .accessibilityHidden(true)
                }
            }
            Text(style.title)
                .font(.caption)
                .fontWeight(common ? .semibold : .regular)
                .foregroundStyle(common ? Color.primary : Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(width: card.width)
        }
        .contentShape(Rectangle())
        .onTapGesture { choose(style) }
        .draggable(FrameDrag.payload(style)) {
            if let image = picture(style) {
                Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit).frame(height: 80)
            }
        }
        .help(style.title)
        .accessibilityElement()
        .accessibilityLabel(style.title)
        .accessibilityAddTraits(common ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { choose(style) }
    }

    /// A click: the frame of every photo (frames of their own are let go).
    private func choose(_ style: SheetStyle) {
        PhotoFrames.shared.clearAll()
        settings.sheetStyle = style
    }
}

/// The pictures of the frames. With the photo: each frame drawn around the photo on screen (a
/// sample landscape when there is none), as it prints on one sheet, then reduced; made in the
/// background each time the photo changes. As drawings: `FrameDrawings`, made once.
@MainActor
@Observable
final class FrameIcons {
    static let shared = FrameIcons()

    private var icons: [SheetStyle: CGImage] = [:]
    @ObservationIgnored private var drawings: [SheetStyle: CGImage] = [:]
    /// What the pictures on show were drawn for (photo, texts, language, month).
    @ObservationIgnored private var shown: String?
    @ObservationIgnored private var recent: [(key: String, icons: [SheetStyle: CGImage])] = []

    func icon(for style: SheetStyle) -> CGImage? { icons[style] }

    func drawing(for style: SheetStyle) -> CGImage? {
        if let made = drawings[style] { return made }
        let made = FrameDrawings.image(style)
        drawings[style] = made
        return made
    }

    /// Draws every frame around `photo`, with its texts. The set on show changes only once the new
    /// one is complete (never half one photo, half another); the sets of the last few photos are
    /// kept, so that going back to a photo shows them at once. A call replaced by a newer one (the
    /// view's task, cancelled) stops before drawing.
    func prepare(photo: URL?, adjustments: PhotoAdjustments = .none, language: AppLanguage, calendarYear: Int, calendarMonth: Int) async {
        var texts = photo.map { PhotoCaptions.shared.shownTexts(for: $0) } ?? Self.sampleTexts(language)
        if texts.caption.isEmpty { texts.caption = Self.sampleTexts(language).caption }
        if texts.place.isEmpty { texts.place = Self.sampleTexts(language).place }
        let key = [photo?.path ?? "-", adjustments.key, language.rawValue, "\(calendarYear)-\(calendarMonth)", texts.caption, texts.place,
                   texts.date.map { "\($0.timeIntervalSinceReferenceDate)" } ?? "-"].joined(separator: "|")
        guard shown != key else { return }
        if let index = recent.firstIndex(where: { $0.key == key }) {
            let set = recent.remove(at: index)
            recent.insert(set, at: 0)
            icons = set.icons
            shown = key
            return
        }
        // A pause first: browsing through the photos, or typing a caption, starts nothing.
        try? await Task.sleep(for: .milliseconds(300))
        if Task.isCancelled { return }
        let decoration = SheetDecoration(texts: [texts], calendarYear: calendarYear, calendarMonth: calendarMonth,
                                         greetingYear: calendarYear, language: language)
        let made = await Background.run(priority: .utility) { stop -> [SheetStyle: CGImage] in
            guard let source = photo.flatMap({ ThumbnailCache.shared.thumbnail(url: $0, maxPixel: Self.photoPixels, adjustments: adjustments) }) ?? Self.samplePhoto()
            else { return [:] }
            return Self.makeIcons(decoration, photo: source, stop: stop)
        }
        if Task.isCancelled || made.isEmpty { return }
        icons = made
        shown = key
        recent.insert((key, made), at: 0)
        if recent.count > Self.keptPhotos { recent.removeLast(recent.count - Self.keptPhotos) }
    }

    /// The size of the photo drawn in the pictures: the one the sheets view uses, so the same
    /// thumbnail serves both.
    nonisolated static let photoPixels = 400
    /// The sets of pictures kept for the last photos (about 3 MB each).
    static let keptPhotos = 6

    /// Every frame around the photo, drawn side by side on a few of the processor's cores (each
    /// drawing holds a whole 300 dpi sheet, 8 MB, while it is made); the photo is made a bitmap
    /// once for all. Stops, with nothing, once `stop` is raised.
    nonisolated static func makeIcons(_ decoration: SheetDecoration, photo: CGImage, stop: StopFlag? = nil) -> [SheetStyle: CGImage] {
        guard let bitmap = try? PrintRaster.bitmap(from: photo) else { return [:] }
        let styles = SheetStyle.allCases
        let workers = min(maxWorkers, styles.count)
        var made = [CGImage?](repeating: nil, count: styles.count)
        made.withUnsafeMutableBufferPointer { results in
            let results = results
            DispatchQueue.concurrentPerform(iterations: workers) { worker in
                for index in stride(from: worker, to: styles.count, by: workers) {
                    if stop?.isRaised == true { return }
                    var one = decoration
                    one.style = styles[index]
                    results[index] = makeIcon(one, bitmap: bitmap)
                }
            }
        }
        if stop?.isRaised == true { return [:] }
        var icons: [SheetStyle: CGImage] = [:]
        for (style, icon) in zip(styles, made) { icons[style] = icon }
        return icons
    }

    /// How many pictures are drawn at once: enough for speed, few enough for memory.
    nonisolated static let maxWorkers = 4

    nonisolated static func sampleTexts(_ language: AppLanguage) -> SheetTexts {
        let words: (caption: String, place: String) = switch language {
        case .english: ("Summer", "Rome")
        case .italian: ("Estate", "Roma")
        case .german: ("Sommer", "Rom")
        case .french: ("Été", "Rome")
        case .spanish: ("Verano", "Roma")
        }
        return SheetTexts(caption: words.caption,
                   date: DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 7, day: 14).date,
                   place: words.place)
    }

    /// A soft landscape (sky, hills, sun): the stand-in photo when there is none.
    nonisolated static func samplePhoto() -> CGImage? {
        var bitmap = PrintRaster.Bitmap(white: 300, 200)
        SheetCanvas.draw(on: &bitmap) { ctx in FrameDrawings.landscape(ctx, CGRect(x: 0, y: 0, width: 300, height: 200)) }
        return try? PrintRaster.image(from: bitmap)
    }

    /// The frame on one sheet around the photo, shown the way it is held, 240 dots on its long side.
    nonisolated static func makeIcon(_ decoration: SheetDecoration, photo: CGImage? = nil) -> CGImage? {
        guard let photo = photo ?? samplePhoto(), let bitmap = try? PrintRaster.bitmap(from: photo) else { return nil }
        return makeIcon(decoration, bitmap: bitmap)
    }

    nonisolated static func makeIcon(_ decoration: SheetDecoration, bitmap: PrintRaster.Bitmap) -> CGImage? {
        let area = PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)
        guard var sheet = try? PrintRaster.renderDecorated(places: [bitmap], layout: .one, area: area, fit: .fit, decoration: decoration)
        else { return nil }
        if decoration.style != .calendar, bitmap.width > bitmap.height {
            sheet = PrintRaster.turnedClockwise(sheet)
        }
        guard let image = try? PrintRaster.image(from: sheet) else { return nil }
        let scale = 240 / CGFloat(max(image.width, image.height))
        return reduced(image, height: Int((CGFloat(image.height) * scale).rounded()))
    }

    nonisolated static func reduced(_ image: CGImage, height: Int) -> CGImage? {
        let width = max(1, Int((CGFloat(image.width) * CGFloat(height) / CGFloat(max(1, image.height))).rounded()))
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return ctx.makeImage()
    }
}

/// Simple, sharp drawings of the frames (owner's choice C, 2026-12-12): a plain landscape for the
/// photo and, around it, only what tells each frame apart, in its own colours. Not the print.
enum FrameDrawings {
    static let size = CGSize(width: 240, height: 162)

    static func image(_ style: SheetStyle) -> CGImage? {
        var bitmap = PrintRaster.Bitmap(white: Int(size.width), Int(size.height))
        SheetCanvas.draw(on: &bitmap) { ctx in draw(style, in: ctx, CGRect(origin: .zero, size: size)) }
        return try? PrintRaster.image(from: bitmap)
    }

    private static let painter = SheetPainter(decoration: SheetDecoration(), layout: .one)

    private static func color(_ hex: Int, _ alpha: CGFloat = 1) -> CGColor { painter.color(hex, alpha: alpha) }

    private static func fill(_ ctx: CGContext, _ rect: CGRect, _ hex: Int, _ alpha: CGFloat = 1) {
        ctx.setFillColor(color(hex, alpha))
        ctx.fill(rect)
    }

    /// Sky, sun and a hill: the photo.
    static func landscape(_ ctx: CGContext, _ r: CGRect) {
        ctx.saveGState()
        ctx.clip(to: r)
        if let sky = CGGradient(colorsSpace: PrintRaster.outputSpace, colors: [color(0x8CBFF2), color(0xD9E6FA)] as CFArray, locations: [0, 1]) {
            ctx.drawLinearGradient(sky, start: CGPoint(x: r.minX, y: r.minY), end: CGPoint(x: r.minX, y: r.maxY), options: [])
        }
        ctx.setFillColor(color(0xFFD159))
        ctx.fillEllipse(in: painter.circle(CGPoint(x: r.minX + r.width * 0.72, y: r.minY + r.height * 0.32), r.height * 0.13))
        ctx.setFillColor(color(0x549E61))
        ctx.move(to: CGPoint(x: r.minX, y: r.minY + r.height * 0.72))
        ctx.addCurve(to: CGPoint(x: r.maxX, y: r.minY + r.height * 0.6), control1: CGPoint(x: r.minX + r.width * 0.3, y: r.minY + r.height * 0.45),
                     control2: CGPoint(x: r.minX + r.width * 0.6, y: r.minY + r.height * 0.85))
        ctx.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        ctx.addLine(to: CGPoint(x: r.minX, y: r.maxY))
        ctx.closePath()
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// A rectangle in fractions of the picture.
    private static func part(_ b: CGRect, _ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: b.minX + b.width * x, y: b.minY + b.height * y, width: b.width * w, height: b.height * h)
    }

    private static func label(_ ctx: CGContext, _ text: String, _ point: CGPoint, size: CGFloat, font: SheetFont, _ hex: Int,
                              align: SheetPainter.Align = .left) {
        _ = painter.text(ctx, text, at: point, size: size, font: font, color: hex, align: align)
    }

    private static func heart(_ ctx: CGContext, _ c: CGPoint, _ s: CGFloat) {
        ctx.move(to: CGPoint(x: c.x, y: c.y + s * 0.3))
        ctx.addCurve(to: CGPoint(x: c.x, y: c.y - s * 0.45), control1: CGPoint(x: c.x - s, y: c.y - s * 0.4), control2: CGPoint(x: c.x - s * 0.4, y: c.y - s * 1.1))
        ctx.addCurve(to: CGPoint(x: c.x, y: c.y + s * 0.3), control1: CGPoint(x: c.x + s * 0.4, y: c.y - s * 1.1), control2: CGPoint(x: c.x + s, y: c.y - s * 0.4))
        ctx.closePath()
        ctx.fillPath()
    }

    // swiftlint:disable:next cyclomatic_complexity function_body_length
    static func draw(_ style: SheetStyle, in ctx: CGContext, _ b: CGRect) {
        let w = b.width, h = b.height
        switch style {
        case .plain:
            fill(ctx, b, 0xFFFFFF)
            landscape(ctx, part(b, 0.05, 0.07, 0.9, 0.86))
        case .polaroid:
            fill(ctx, b, 0xE6E6E6)
            fill(ctx, part(b, 0.2, 0.06, 0.6, 0.88), 0xFFFFFF)
            landscape(ctx, part(b, 0.25, 0.12, 0.5, 0.56))
            ctx.setStrokeColor(color(0x3A3A6A))
            ctx.setLineWidth(2.4)
            ctx.move(to: CGPoint(x: b.minX + w * 0.3, y: b.minY + h * 0.82))
            for i in 0..<8 {
                let x0 = b.minX + w * 0.3 + CGFloat(i) * w * 0.05
                ctx.addCurve(to: CGPoint(x: x0 + w * 0.05, y: b.minY + h * 0.82), control1: CGPoint(x: x0 + w * 0.015, y: b.minY + h * 0.76),
                             control2: CGPoint(x: x0 + w * 0.035, y: b.minY + h * 0.88))
            }
            ctx.strokePath()
        case .classic, .typewriter, .dateOnly:
            fill(ctx, b, 0xFFFFFF)
            landscape(ctx, part(b, 0.1, 0.08, 0.8, style == .dateOnly ? 0.84 : 0.62))
            switch style {
            case .classic:
                fill(ctx, part(b, 0.25, 0.8, 0.5, 0.025), 0x333333)
                fill(ctx, part(b, 0.36, 0.89, 0.28, 0.018), 0x777777)
            case .typewriter:
                for i in 0..<8 { fill(ctx, part(b, 0.18 + CGFloat(i) * 0.082, 0.8, 0.055, 0.08), 0x222222) }
            default:
                label(ctx, "’26", CGPoint(x: b.minX + w * 0.86, y: b.minY + h * 0.86), size: h * 0.14, font: .sansBold, 0xE07A1F, align: .right)
            }
        case .stamp, .stampValue, .stampPostmark:
            fill(ctx, b, 0xE7E2D6)
            let s = part(b, 0.12, 0.12, style == .stampPostmark ? 0.6 : 0.76, 0.76)
            fill(ctx, s, 0xFFFFFF)
            ctx.setFillColor(color(0xE7E2D6))
            let hole = w * 0.022
            for i in 0...10 {
                for y in [s.minY, s.maxY] { ctx.fillEllipse(in: painter.circle(CGPoint(x: s.minX + CGFloat(i) * s.width / 10, y: y), hole)) }
            }
            for j in 0...7 {
                for x in [s.minX, s.maxX] { ctx.fillEllipse(in: painter.circle(CGPoint(x: x, y: s.minY + CGFloat(j) * s.height / 7), hole)) }
            }
            let photo = CGRect(x: s.minX + s.width * 0.1, y: s.minY + s.height * 0.1, width: s.width * 0.8,
                               height: s.height * (style == .stampValue ? 0.6 : 0.8))
            landscape(ctx, photo)
            if style == .stampValue {
                label(ctx, "26", CGPoint(x: photo.maxX, y: s.maxY - s.height * 0.07), size: h * 0.15, font: .serifBold, 0x8A2B2B, align: .right)
            }
            if style == .stampPostmark {
                ctx.setStrokeColor(color(0x2A2A33, 0.85))
                ctx.setLineWidth(2)
                ctx.strokeEllipse(in: painter.circle(CGPoint(x: b.minX + w * 0.8, y: b.minY + h * 0.33), h * 0.17))
                for k in 0..<3 {
                    let y = b.minY + h * (0.6 + CGFloat(k) * 0.1)
                    ctx.move(to: CGPoint(x: b.minX + w * 0.62, y: y))
                    for i in 1...12 { ctx.addLine(to: CGPoint(x: b.minX + w * (0.62 + CGFloat(i) * 0.028), y: y + sin(CGFloat(i) * 1.4) * 2)) }
                    ctx.strokePath()
                }
            }
        case .mat:
            fill(ctx, b, 0xF6F3EC)
            fill(ctx, part(b, 0.14, 0.12, 0.72, 0.68), 0xDCD5C8)
            landscape(ctx, part(b, 0.18, 0.17, 0.64, 0.58))
        case .film:
            fill(ctx, b, 0x141414)
            ctx.setFillColor(color(0xFFFFFF))
            for i in 0..<9 {
                for y in [0.06, 0.84] {
                    ctx.addPath(CGPath(roundedRect: part(b, 0.05 + CGFloat(i) * 0.1, CGFloat(y), 0.055, 0.1), cornerWidth: 2, cornerHeight: 2, transform: nil))
                }
            }
            ctx.fillPath()
            landscape(ctx, part(b, 0.12, 0.23, 0.76, 0.54))
        case .deckle:
            fill(ctx, b, 0xF2EEE6)
            let p = part(b, 0.14, 0.12, 0.72, 0.76)
            ctx.setFillColor(color(0xFFFFFF))
            ctx.fill(p)
            let r = p.width / 24
            var x = p.minX + r
            while x <= p.maxX - r + 0.5 {
                ctx.fillEllipse(in: painter.circle(CGPoint(x: x, y: p.minY), r))
                ctx.fillEllipse(in: painter.circle(CGPoint(x: x, y: p.maxY), r))
                x += 2 * r
            }
            var y = p.minY + r
            while y <= p.maxY - r + 0.5 {
                ctx.fillEllipse(in: painter.circle(CGPoint(x: p.minX, y: y), r))
                ctx.fillEllipse(in: painter.circle(CGPoint(x: p.maxX, y: y), r))
                y += 2 * r
            }
            landscape(ctx, p.insetBy(dx: w * 0.06, dy: h * 0.08))
        case .album:
            fill(ctx, b, 0x1C1C1B)
            landscape(ctx, part(b, 0.16, 0.14, 0.68, 0.72))
            ctx.setFillColor(color(0xDDD8CC))
            let a = w * 0.13
            let (x0, y0, x1, y1) = (b.minX + w * 0.13, b.minY + h * 0.11, b.minX + w * 0.87, b.minY + h * 0.89)
            for (cx, cy, sx, sy) in [(x0, y0, 1.0, 1.0), (x1, y0, -1.0, 1.0), (x0, y1, 1.0, -1.0), (x1, y1, -1.0, -1.0)] {
                ctx.move(to: CGPoint(x: cx, y: cy))
                ctx.addLine(to: CGPoint(x: cx + sx * a, y: cy))
                ctx.addLine(to: CGPoint(x: cx, y: cy + sy * a))
                ctx.closePath()
                ctx.fillPath()
            }
        case .washi:
            fill(ctx, b, 0xF4F1EA)
            fill(ctx, part(b, 0.14, 0.12, 0.72, 0.76), 0xFFFFFF)
            landscape(ctx, part(b, 0.18, 0.17, 0.64, 0.66))
            for (x, angle, hex) in [(0.2, -0.6, 0xE9A6B8), (0.8, 0.6, 0x8EC3D6)] {
                ctx.saveGState()
                ctx.translateBy(x: b.minX + w * CGFloat(x), y: b.minY + h * 0.13)
                ctx.rotate(by: CGFloat(angle))
                ctx.setFillColor(color(hex, 0.92))
                ctx.fill(CGRect(x: -w * 0.11, y: -h * 0.05, width: w * 0.22, height: h * 0.1))
                ctx.restoreGState()
            }
        case .rounded:
            fill(ctx, b, 0xFFFFFF)
            let photo = part(b, 0.06, 0.08, 0.88, 0.84)
            ctx.saveGState()
            ctx.addPath(CGPath(roundedRect: photo, cornerWidth: h * 0.16, cornerHeight: h * 0.16, transform: nil))
            ctx.clip()
            landscape(ctx, photo)
            ctx.restoreGState()
        case .calendar:
            fill(ctx, b, 0xFFFFFF)
            landscape(ctx, part(b, 0.08, 0.06, 0.84, 0.42))
            for row in 0..<4 {
                for column in 0..<7 {
                    fill(ctx, part(b, 0.12 + CGFloat(column) * 0.11, 0.58 + CGFloat(row) * 0.09, 0.06, 0.05), column == 6 ? 0xC0392B : 0x555555)
                }
            }
        case .holly, .snowflakes, .candyCane, .greenGold, .birthday, .valentine:
            let backgrounds: [SheetStyle: Int] = [.holly: 0xFFFFFF, .snowflakes: 0x9E1B25, .candyCane: 0xFFFFFF, .greenGold: 0x0E3B2C,
                                                  .birthday: 0xFFFFFF, .valentine: 0xF9DFE3]
            fill(ctx, b, backgrounds[style] ?? 0xFFFFFF)
            if style == .candyCane {
                ctx.saveGState()
                ctx.addRect(b)
                ctx.addRect(part(b, 0.1, 0.1, 0.8, 0.8))
                ctx.clip(using: .evenOdd)
                ctx.setFillColor(color(0xC8102E))
                for i in -12..<22 {
                    let x = b.minX + CGFloat(i) * w * 0.1
                    ctx.move(to: CGPoint(x: x, y: b.minY))
                    ctx.addLine(to: CGPoint(x: x + w * 0.05, y: b.minY))
                    ctx.addLine(to: CGPoint(x: x + w * 0.05 - h, y: b.maxY))
                    ctx.addLine(to: CGPoint(x: x - h, y: b.maxY))
                    ctx.closePath()
                }
                ctx.fillPath()
                ctx.restoreGState()
            }
            if style == .greenGold {
                ctx.setStrokeColor(color(0xC9A44C))
                ctx.setLineWidth(2.4)
                ctx.stroke(part(b, 0.07, 0.07, 0.86, 0.86))
                ctx.setLineWidth(1.2)
                ctx.stroke(part(b, 0.1, 0.1, 0.8, 0.8))
            }
            landscape(ctx, part(b, 0.15, 0.15, 0.7, style == .birthday ? 0.6 : 0.68))
            switch style {
            case .holly:
                for (hx, hy, base) in [(0.15, 0.15, 0.0), (0.85, 0.83, CGFloat.pi)] {
                    let c = CGPoint(x: b.minX + w * CGFloat(hx), y: b.minY + h * CGFloat(hy))
                    for k in 0..<3 {
                        ctx.saveGState()
                        ctx.translateBy(x: c.x, y: c.y)
                        ctx.rotate(by: CGFloat(base) + CGFloat(k) * 0.9 - 0.9)
                        ctx.scaleBy(x: 1, y: 0.45)
                        ctx.setFillColor(color(0x1E6B3A))
                        ctx.fillEllipse(in: CGRect(x: 0, y: -w * 0.07, width: w * 0.14, height: w * 0.14))
                        ctx.restoreGState()
                    }
                    ctx.setFillColor(color(0xC0182A))
                    for (dx, dy) in [(-3.0, 3.0), (3.0, 4.0), (0.0, -2.0)] {
                        ctx.fillEllipse(in: painter.circle(CGPoint(x: c.x + dx, y: c.y + dy), w * 0.022))
                    }
                }
            case .snowflakes:
                ctx.setStrokeColor(color(0xFFFFFF))
                ctx.setLineWidth(1.6)
                for (fx, fy) in [(0.07, 0.1), (0.93, 0.2), (0.08, 0.86), (0.92, 0.88), (0.5, 0.92), (0.3, 0.07), (0.7, 0.07)] {
                    let c = CGPoint(x: b.minX + w * CGFloat(fx), y: b.minY + h * CGFloat(fy))
                    for k in 0..<3 {
                        let a = CGFloat(k) * .pi / 3
                        ctx.move(to: CGPoint(x: c.x - cos(a) * 5, y: c.y - sin(a) * 5))
                        ctx.addLine(to: CGPoint(x: c.x + cos(a) * 5, y: c.y + sin(a) * 5))
                    }
                    ctx.strokePath()
                }
            case .birthday:
                let colours = [0xE74C3C, 0xF1C40F, 0x3498DB, 0x2ECC71, 0x9B59B6]
                var random = SeededRandom(3)
                var placed = 0
                while placed < 26 {
                    let x = random.uniform(0, 1), y = random.uniform(0, 0.8)
                    if x > 0.12, x < 0.88, y > 0.12 { continue }
                    ctx.setFillColor(color(colours[placed % colours.count]))
                    ctx.fillEllipse(in: painter.circle(CGPoint(x: b.minX + w * x, y: b.minY + h * y), 2.4))
                    placed += 1
                }
                label(ctx, "Happy Birthday!", CGPoint(x: b.midX, y: b.minY + h * 0.91), size: h * 0.1, font: .sansBold, 0xC0392B, align: .center)
            case .valentine:
                ctx.setFillColor(color(0xD6336C))
                for (hx, hy, s) in [(0.08, 0.14, 8.0), (0.92, 0.12, 6.0), (0.9, 0.88, 9.0), (0.1, 0.86, 6.0), (0.5, 0.93, 5.0)] {
                    heart(ctx, CGPoint(x: b.minX + w * CGFloat(hx), y: b.minY + h * CGFloat(hy)), CGFloat(s))
                }
            default:
                break
            }
        }
    }
}
