import CoreGraphics
import SwiftUI

/// The choice of captions, dates and frames, and the texts of the photo on screen (1.2).
struct FrameControls: View {
    @Environment(AppSettings.self) private var settings
    let photo: URL?

    var body: some View {
        @Bindable var settings = settings
        let captions = PhotoCaptions.shared
        // The fields follow the frame of the photo on screen (its own, or the one of all photos).
        let style = PhotoFrames.shared.style(for: photo, default: settings.sheetStyle)
        VStack(alignment: .leading, spacing: 6) {
            FrameStrip(photo: photo)
            Text(settings.photosPerSheet == .one
                 ? tr("Click a frame to choose it. The photo is made smaller to leave room for the frame: never cropped, its colours unchanged.")
                 : tr("Click a frame for every photo, or drag it onto one photo of a sheet for that photo only (right-click the photo to give it back the frame of all). The photos are made smaller, never cropped, their colours unchanged."))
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
                    if style.usesDate {
                        Text(captions.date(for: photo).map {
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

    private var decoration: SheetDecoration {
        SheetDecoration(style: PhotoFrames.shared.style(for: photo, default: settings.sheetStyle),
                        texts: [PhotoCaptions.shared.texts(for: photo)],
                        calendarYear: settings.calendarYear, calendarMonth: settings.calendarMonth,
                        greetingYear: Calendar(identifier: .gregorian).component(.year, from: Date()), language: settings.language,
                        spacing: settings.sheetSpacing)
    }

    var body: some View {
        let decoration = self.decoration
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
        .task(id: Key(decoration: decoration, layout: layout, image: ObjectIdentifier(image))) {
            // While a caption is typed, every key changes the sheet: wait for a pause, so that
            // only the last text is drawn (a task replaced by a newer one is cancelled here).
            if rendered != nil {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
            }
            let sheet = await Self.render(image: image, layout: layout, decoration: decoration)
            if !Task.isCancelled { rendered = sheet }
        }
    }

    private struct Key: Equatable {
        var decoration: SheetDecoration
        var layout: SheetLayout
        var image: ObjectIdentifier
    }

    /// The whole Postcard, as printing makes it (shown portrait or landscape as it is held).
    nonisolated static func render(image: CGImage, layout: SheetLayout, decoration: SheetDecoration) async -> CGImage? {
        await Task.detached(priority: .userInitiated) {
            guard let bitmap = try? PrintRaster.bitmap(from: image) else { return nil }
            var places: [PrintRaster.Bitmap?] = Array(repeating: nil, count: layout.rawValue)
            places[0] = bitmap
            let area = PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)
            guard var sheet = try? PrintRaster.renderDecorated(places: places, layout: layout, area: area, fit: .fit, decoration: decoration)
            else { return nil }
            // A single landscape photo prints turned on the portrait sheet: shown the way it is held.
            if layout == .one, decoration.style != .calendar, bitmap.width > bitmap.height {
                sheet = PrintRaster.turned(sheet)
                sheet = PrintRaster.turned(PrintRaster.turned(sheet))
            }
            return try? PrintRaster.image(from: sheet)
        }.value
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

/// The frames as small pictures, by group, in place of a menu: a click gives the frame to every
/// photo; a picture dragged onto a photo of a sheet gives that photo its own frame.
struct FrameStrip: View {
    @Environment(AppSettings.self) private var settings
    let photo: URL?
    private let icons = FrameIcons.shared

    var body: some View {
        let own = PhotoFrames.shared.ownStyle(for: photo)
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 14) {
                ForEach(SheetStyle.Group.allCases, id: \.self) { group in
                    VStack(alignment: .leading, spacing: 3) {
                        Text(group.title).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        HStack(spacing: 6) {
                            ForEach(group.styles) { style in
                                tile(style, common: style == settings.sheetStyle, own: style == own)
                            }
                        }
                    }
                }
            }
            .padding(.vertical, 3)
            .padding(.horizontal, 2)
        }
        .scrollIndicators(.visible)
        .task(id: IconKey(language: settings.language, year: settings.calendarYear, month: settings.calendarMonth)) {
            await icons.prepare(language: settings.language, calendarYear: settings.calendarYear, calendarMonth: settings.calendarMonth)
        }
    }

    private struct IconKey: Equatable {
        var language: AppLanguage
        var year: Int
        var month: Int
    }

    /// One frame: the picture, outlined when it is the frame of all photos, with a dot when it is
    /// the photo on screen's own frame.
    private func tile(_ style: SheetStyle, common: Bool, own: Bool) -> some View {
        let height: CGFloat = 58
        return ZStack(alignment: .topTrailing) {
            Group {
                if let icon = icons.icon(for: style) {
                    Image(decorative: icon, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                } else {
                    RoundedRectangle(cornerRadius: 3).fill(Color.secondary.opacity(0.15))
                        .aspectRatio(CGFloat(PrintRaster.postcardHeight) / CGFloat(PrintRaster.postcardWidth), contentMode: .fit)
                }
            }
            .frame(height: height)
            .padding(3)
            .background(RoundedRectangle(cornerRadius: 5).fill(common ? Color.accentColor.opacity(0.18) : Color.clear))
            .overlay(RoundedRectangle(cornerRadius: 5).strokeBorder(common ? Color.accentColor : Color.secondary.opacity(0.35),
                                                                    lineWidth: common ? 2 : 1))
            if own {
                Image(systemName: "photo.artframe")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(3)
                    .background(Circle().fill(Color.accentColor))
                    .offset(x: 4, y: -4)
                    .accessibilityHidden(true)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { choose(style) }
        .draggable(FrameDrag.payload(style)) {
            if let icon = icons.icon(for: style) {
                Image(decorative: icon, scale: 1).resizable().aspectRatio(contentMode: .fit).frame(height: 70)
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

/// The small pictures of the frames: each frame drawn once around a sample photo (a soft
/// landscape), as it prints on one sheet, then reduced. Made in the background, kept while the
/// language and the calendar month stay the same.
@MainActor
@Observable
final class FrameIcons {
    static let shared = FrameIcons()

    private var icons: [SheetStyle: CGImage] = [:]
    @ObservationIgnored private var madeFor: String?
    @ObservationIgnored private var making = false

    func icon(for style: SheetStyle) -> CGImage? { icons[style] }

    func prepare(language: AppLanguage, calendarYear: Int, calendarMonth: Int) async {
        let key = "\(language.rawValue)-\(calendarYear)-\(calendarMonth)"
        guard madeFor != key, !making else { return }
        making = true
        defer { making = false }
        madeFor = key
        var decoration = SheetDecoration(texts: [Self.sampleTexts(language)], calendarYear: calendarYear, calendarMonth: calendarMonth,
                                         greetingYear: calendarYear, language: language)
        for style in SheetStyle.allCases {
            decoration.style = style
            let made = decoration
            if let icon = await Task.detached(priority: .utility, operation: { Self.makeIcon(made) }).value {
                icons[style] = icon
            }
        }
    }

    nonisolated static func sampleTexts(_ language: AppLanguage) -> SheetTexts {
        SheetTexts(caption: language == .italian ? "Estate" : "Summer",
                   date: DateComponents(calendar: Calendar(identifier: .gregorian), year: 2026, month: 7, day: 14).date,
                   place: language == .italian ? "Roma" : "Rome")
    }

    /// A soft landscape (sky, hills, sun): the stand-in photo of the pictures.
    nonisolated static func samplePhoto() -> CGImage? {
        let width = 300, height = 200
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let sky = CGGradient(colorsSpace: space, colors: [CGColor(srgbRed: 0.98, green: 0.80, blue: 0.55, alpha: 1),
                                                          CGColor(srgbRed: 0.45, green: 0.66, blue: 0.86, alpha: 1)] as CFArray,
                             locations: [0, 1])!
        ctx.drawLinearGradient(sky, start: CGPoint(x: 0, y: 60), end: CGPoint(x: 0, y: CGFloat(height)), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
        ctx.setFillColor(CGColor(srgbRed: 1, green: 0.93, blue: 0.7, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: 200, y: 120, width: 38, height: 38))
        ctx.setFillColor(CGColor(srgbRed: 0.36, green: 0.55, blue: 0.36, alpha: 1))
        ctx.move(to: CGPoint(x: 0, y: 0))
        ctx.addLine(to: CGPoint(x: 0, y: 95))
        ctx.addCurve(to: CGPoint(x: 300, y: 70), control1: CGPoint(x: 90, y: 140), control2: CGPoint(x: 190, y: 40))
        ctx.addLine(to: CGPoint(x: 300, y: 0))
        ctx.fillPath()
        return ctx.makeImage()
    }

    /// The frame on one sheet around the sample photo, shown the way it is held, about 120 dots tall.
    nonisolated static func makeIcon(_ decoration: SheetDecoration) -> CGImage? {
        guard let photo = samplePhoto(), let bitmap = try? PrintRaster.bitmap(from: photo) else { return nil }
        let area = PrintRaster.PixelRect(x: 0, y: 0, width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)
        guard var sheet = try? PrintRaster.renderDecorated(places: [bitmap], layout: .one, area: area, fit: .fit, decoration: decoration)
        else { return nil }
        if decoration.style != .calendar {
            sheet = PrintRaster.turned(PrintRaster.turned(PrintRaster.turned(sheet)))
        }
        guard let image = try? PrintRaster.image(from: sheet) else { return nil }
        return reduced(image, height: 120)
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
