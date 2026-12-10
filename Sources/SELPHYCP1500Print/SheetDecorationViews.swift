import CoreGraphics
import SwiftUI

/// The choice of captions, dates and frames, and the texts of the photo on screen (1.2).
struct FrameControls: View {
    @Environment(AppSettings.self) private var settings
    let photo: URL?

    var body: some View {
        @Bindable var settings = settings
        let captions = PhotoCaptions.shared
        let style = settings.sheetStyle
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 10) {
                Picker(tr("Frame"), selection: $settings.sheetStyle) {
                    ForEach(SheetStyle.Group.allCases, id: \.self) { group in
                        Section(group == .noFrame ? "" : group.title) {
                            ForEach(group.styles) { Text($0.title).tag($0) }
                        }
                    }
                }
                .pickerStyle(.menu)
                .frame(minWidth: 160, idealWidth: 240, maxWidth: 260)
                if style != .plain {
                    Text(tr("The photo is made smaller to leave room for the frame: never cropped, its colours unchanged."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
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
        SheetDecoration(style: settings.sheetStyle, texts: [PhotoCaptions.shared.texts(for: photo)],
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
