import CoreGraphics
import Foundation
import SwiftUI

/// All the sheets as they will print, each with its number of photos (chosen under it, 2.2): several photos whole in
/// their places, one placed as *Image placement* says. A photo dragged onto another place swaps with it, also between
/// sheets; a click shows it in the preview.
struct SheetsLayoutView: View {
    let arrangement: SheetArrangement
    let listPhotos: [URL]
    let current: URL?
    let onChange: (SheetArrangement) -> Void
    var select: (URL) -> Void = { _ in }
    /// The white border between the photos and at the edge, and the margin around one alone, as they will print.
    var spacing: PrintRaster.Spacing = .standard
    /// How a photo alone on its sheet is placed, and where its crop lies with *Fill the paper*.
    var fit: PrintFit = .fit
    var cropPosition: (URL) -> CropPosition = { _ in .centre }
    /// Borderless, or with the white border the printer leaves.
    var paper: SheetPaper = .borderless
    /// The frames (1.2): the frame of all photos, the calendar month and the language printed;
    /// each photo takes its own frame if it has one. Plain: the photos alone, as before.
    var decoration = SheetDecoration()
    /// A frame dragged onto a photo: that photo's own frame.
    var setFrame: (SheetStyle, URL) -> Void = { _, _ in }
    /// Repeat each photo (1.3): every sheet holds copies of one photo; the places are not moved.
    var repeating = false
    /// The number of photos (or of copies, while repeating) chosen for one sheet.
    var setCount: (SheetLayout, Int) -> Void = { _, _ in }
    /// The sizes of the photos in pixels: they decide the places, as in the print (the thumbnail's until one is known).
    var sizes: [URL: CGSize] = [:]

    @State private var thumbnails: [URL: CGImage] = [:]
    /// Those made large, for a photo alone on its sheet.
    @State private var largeThumbnails: Set<URL> = []
    /// The adjustments each thumbnail was made with.
    @State private var adjustedWith: [URL: PhotoAdjustments] = [:]
    @State private var target: Int?

    /// What Repeat each photo does, for its switches.
    static var repeatHelp: String {
        tr("Each sheet filled with copies of one photo: one sheet per photo. Off: the photos of the list share the sheets.")
    }

    /// The height of a sheet on screen: every sheet side by side when the area allows it, as large
    /// as the area's height allows, within limits (more sheets scroll).
    static func sheetHeight(for available: CGSize, sheets: Int) -> CGFloat {
        let aspect = CGFloat(PrintRaster.postcardWidth) / CGFloat(PrintRaster.postcardHeight)
        let n = CGFloat(max(1, sheets))
        let byWidth = (available.width - 2 * Design.m - 2 * Design.s - (n - 1) * Design.l - n * 24) / n / aspect
        let byHeight = available.height - 154
        return min(420, max(180, min(byWidth, byHeight)))
    }

    var body: some View {
        GeometryReader { geometry in
            let height = Self.sheetHeight(for: geometry.size, sheets: arrangement.sheets.count)
            content(sheetHeight: height, columns: Self.columns(for: geometry.size.width, sheetHeight: height))
        }
        // Again when a frame comes into use: its dates are read then (off the main thread).
        .task(id: ThumbnailsKey(photos: arrangement.distinctPhotos, alone: photosAlone,
                                adjustments: PhotoEdits.shared.all(of: arrangement.distinctPhotos),
                                framed: decoration.style != .plain || PhotoFrames.shared.hasOwnFrames)) { await loadThumbnails() }
    }

    private struct ThumbnailsKey: Equatable {
        var photos: [URL]
        var alone: Set<URL>
        var adjustments: [URL: PhotoAdjustments]
        var framed: Bool
    }

    private var photosAlone: Set<URL> { Set(arrangement.layoutByPhoto.filter { $0.value == .one }.keys) }

    /// How many sheets fit side by side.
    static func columns(for width: CGFloat, sheetHeight: CGFloat) -> Int {
        let column = sheetHeight * CGFloat(PrintRaster.postcardWidth) / CGFloat(PrintRaster.postcardHeight) + 24
        return max(1, Int((width - 2 * Design.m - 2 * Design.s + Design.l) / (column + Design.l)))
    }

    private func content(sheetHeight: CGFloat, columns: Int) -> some View {
        VStack(alignment: .leading, spacing: Design.s) {
            HStack(spacing: Design.m) {
                Text(countLine).font(.callout.weight(.medium))
                Spacer()
                if !repeating {
                    if arrangement.hasOwnCounts {
                        Button(tr("Same number on every sheet")) { onChange(arrangement.alike()) }
                            .help(tr("Every sheet with the number of photos chosen for all."))
                    }
                    Button(tr("Back to the list order")) { onChange(arrangement.inListOrder(listPhotos)) }
                        .disabled(arrangement.isListOrder(of: listPhotos))
                        .help(tr("The photos in the order of the list, filling the empty places. Each sheet keeps its number of photos."))
                }
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(sheetHeight * CGFloat(PrintRaster.postcardWidth) / CGFloat(PrintRaster.postcardHeight) + 24),
                                                             spacing: Design.l, alignment: .top), count: columns),
                          alignment: .leading, spacing: Design.l) {
                    ForEach(Array(arrangement.ranges.enumerated()), id: \.offset) { sheetIndex, range in
                        VStack(spacing: Design.xs) {
                            sheet(Array(arrangement.places[range]), first: range.lowerBound, layout: arrangement.layout(ofSheet: sheetIndex),
                                  height: sheetHeight)
                            Text(trf("Sheet %d", sheetIndex + 1)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                            countPicker(sheetIndex)
                        }
                    }
                }
                .padding(Design.s)
            }
            Text(repeating
                 ? tr("Every sheet holds copies of one photo, in list order: their number is chosen under each sheet. To move the photos between places, turn off “Repeat each photo”. The photos are shown here before the correction; the corrected copies are printed.")
                 : tr("Under each sheet, its number of photos: those that no longer fit move to the next sheet. Drag a photo onto another place, also of another sheet, to swap them; an empty place stays white. The photos are shown here before the correction; the corrected copies are printed."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(4)
        }
        .padding(Design.m)
    }

    private var countLine: String {
        let photos = arrangement.distinctPhotos.count, layouts = arrangement.layouts
        guard let common = layouts.first, layouts.allSatisfy({ $0 == common }) else { return trf("Photos: %d · Sheets: %d", photos, layouts.count) }
        return trf("Photos: %d · Sheets: %d · %d per sheet", photos, layouts.count, common.rawValue)
    }

    private func countPicker(_ sheet: Int) -> some View {
        Picker(trf("Photos on sheet %d", sheet + 1), selection: Binding(get: { arrangement.layout(ofSheet: sheet) }, set: { setCount($0, sheet) })) {
            ForEach(SheetLayout.allCases) { Text($0.title).tag($0) }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .controlSize(.small)
        .fixedSize()
        .help(repeating ? tr("The number of copies on this sheet") : tr("The number of photos on this sheet"))
    }

    private func sheet(_ places: [URL?], first: Int, layout: SheetLayout, height: CGFloat) -> some View {
        let dots = CGSize(width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)
        let scale = height / dots.height
        let size = CGSize(width: dots.width * scale, height: height)
        let area = paper.area
        let decorated = sheetDecoration(for: places)
        let photos = places.map { photo -> CGSize? in
            guard let photo else { return nil }
            return sizes[photo] ?? thumbnails[photo].map { CGSize(width: $0.width, height: $0.height) }
        }
        var layoutDecoration = decorated
        layoutDecoration.spacing = spacing
        let cells = PrintRaster.cells(for: layout, photos: photos, width: area.width, height: area.height, decoration: layoutDecoration)
        let parts = PrintRaster.regions(of: cells, width: area.width, height: area.height)
        return ZStack(alignment: .topLeading) {
            Rectangle().fill(Color.white)
            // The colour behind each place's frame, over its part of the sheet.
            ForEach(parts.indices, id: \.self) { index in
                if let backdrop = decorated.style(at: index).design.backdrop {
                    let part = parts[index]
                    Rectangle().fill(Self.colour(backdrop))
                        .frame(width: CGFloat(part.width) * scale, height: CGFloat(part.height) * scale)
                        .offset(x: CGFloat(area.x + part.x) * scale, y: CGFloat(area.y + part.y) * scale)
                }
            }
            ForEach(cells.indices, id: \.self) { index in
                let cell = cells[index]
                let rect = CGRect(x: CGFloat(area.x + cell.x) * scale, y: CGFloat(area.y + cell.y) * scale,
                                  width: CGFloat(cell.width) * scale, height: CGFloat(cell.height) * scale)
                place(index < places.count ? places[index] : nil, number: first + index, layout: layout, cell: cell, scale: scale,
                      decoration: decorated, index: index)
                    .frame(width: rect.width, height: rect.height)
                    .offset(x: rect.minX, y: rect.minY)
            }
        }
        .frame(width: size.width, height: size.height)
        .overlay(Rectangle().stroke(Color.secondary, lineWidth: 1))
    }

    /// The sheet's decoration: the frame of all photos, and their own frames (the dates as far as
    /// `loadThumbnails` has read them).
    private func sheetDecoration(for places: [URL?]) -> SheetDecoration {
        var sheet = decoration
        let own = places.map { PhotoFrames.shared.ownStyle(for: $0) }
        sheet.styles = own.contains { $0 != nil } ? own : []
        // The texts only where a frame writes them (reading a date opens the photo's file).
        sheet.texts = places.indices.map { index in
            let style = sheet.style(at: index)
            return style.usesCaption || style.usesDate || style.usesPlace ? PhotoCaptions.shared.shownTexts(for: places[index]) : SheetTexts()
        }
        return sheet
    }

    /// What one place's picture depends on: its own frame, without the other places' texts (a
    /// caption typed for one photo redraws that photo only).
    nonisolated static func placeOnly(_ decoration: SheetDecoration, _ index: Int) -> SheetDecoration {
        var place = decoration.forPlace(index)
        place.texts = []
        return place
    }

    static func colour(_ hex: Int) -> Color {
        Color(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }

    @ViewBuilder
    private func place(_ photo: URL?, number: Int, layout: SheetLayout, cell: PrintRaster.PixelRect, scale: CGFloat,
                       decoration: SheetDecoration, index: Int) -> some View {
        let targeted = target == number
        let style = decoration.style(at: index)
        ZStack {
            if let photo {
                Group {
                    if let image = thumbnails[photo] {
                        if style == .plain, layout == .one {
                            alone(image, at: cropPosition(photo), in: cell, scale: scale)
                        } else if style == .plain {
                            placed(image, in: cell, scale: scale)
                        } else {
                            FramedPlaceView(thumbnail: image, cell: cell, decoration: Self.placeOnly(decoration, index),
                                            texts: index < decoration.texts.count ? decoration.texts[index] : SheetTexts(),
                                            layout: layout, index: index)
                        }
                    } else {
                        Rectangle().fill(Color.gray.opacity(0.25))
                    }
                }
                .overlay {
                    if photo == current {
                        Rectangle().strokeBorder(Color.accentColor, lineWidth: 2)
                    }
                }
                .overlay(alignment: .topLeading) {
                    if PhotoFrames.shared.ownStyle(for: photo) != nil {
                        Image(systemName: "photo.artframe")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(3)
                            .background(Circle().fill(Color.accentColor))
                            .padding(4)
                            .help(trf("Its own frame: %@", style.title))
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { select(photo) }
                .contextMenu {
                    if PhotoFrames.shared.ownStyle(for: photo) != nil {
                        Button(tr("Use the frame of all photos")) { PhotoFrames.shared.clear(photo) }
                    }
                }
                .movablePlace(number, enabled: !repeating, thumbnail: thumbnails[photo])
                .accessibilityElement()
                .accessibilityLabel(trf("Place %d: %@", index + 1, photo.lastPathComponent))
                .accessibilityValue(style == .plain ? "" : style.title)
            } else {
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Color.gray.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .overlay(Text(tr("empty")).font(.caption2).foregroundStyle(Color.gray))
                    .accessibilityLabel(trf("Place %d: empty", index + 1))
            }
            if targeted {
                RoundedRectangle(cornerRadius: 3).fill(Color.accentColor.opacity(0.25))
                RoundedRectangle(cornerRadius: 3).strokeBorder(Color.accentColor, lineWidth: 2)
            }
        }
        .dropDestination(for: String.self) { items, _ in
            if let frame = items.first.flatMap(FrameDrag.style(from:)) {
                guard let photo else { return false }
                setFrame(frame, photo)
                return true
            }
            guard !repeating, let from = items.first.flatMap(Int.init) else { return false }
            var changed = arrangement
            changed.swapPlaces(from, number)
            onChange(changed)
            return true
        } isTargeted: { inside in
            if inside { target = number } else if target == number { target = nil }
        }
    }

    /// The photo whole in its place, turned if it lies the other way, as PrintRaster places it.
    private func placed(_ image: CGImage, in cell: PrintRaster.PixelRect, scale: CGFloat) -> some View {
        let turn = PrintRaster.needsTurn(width: image.width, height: image.height, area: cell)
        let width = turn ? image.height : image.width, height = turn ? image.width : image.height
        let placed = PrintRaster.placedSize(width: width, height: height, area: cell, fit: .fit)
        let w = CGFloat(placed.width) * scale, h = CGFloat(placed.height) * scale
        return Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(.medium)
            .frame(width: turn ? h : w, height: turn ? w : h)
            .rotationEffect(.degrees(turn ? -90 : 0))
            .frame(width: w, height: h)
    }

    /// The only photo of its sheet, as PrintRaster places it: whole, filling the paper or with a margin.
    private func alone(_ image: CGImage, at position: CropPosition, in cell: PrintRaster.PixelRect, scale: CGFloat) -> some View {
        let (turn, rect) = PrintRaster.placement(width: image.width, height: image.height, area: cell, fit: fit, position: position,
                                                 margin: spacing.margin)
        let w = CGFloat(rect.width) * scale, h = CGFloat(rect.height) * scale
        return Image(decorative: image, scale: 1)
            .resizable()
            .interpolation(.medium)
            .frame(width: turn ? h : w, height: turn ? w : h)
            .rotationEffect(.degrees(turn ? -90 : 0))
            .frame(width: w, height: h)
            .offset(x: CGFloat(rect.x) * scale, y: CGFloat(rect.y) * scale)
            .frame(width: CGFloat(cell.width) * scale, height: CGFloat(cell.height) * scale, alignment: .topLeading)
            .clipped()
    }

    private func loadThumbnails() async {
        // The dates the frames write, read off the main thread first.
        if decoration.style != .plain || PhotoFrames.shared.hasOwnFrames {
            await PhotoCaptions.shared.loadDates(for: arrangement.distinctPhotos)
        }
        let alone = photosAlone, adjustments = PhotoEdits.shared.all(of: arrangement.distinctPhotos)
        func isOld(_ photo: URL) -> Bool { thumbnails[photo] != nil && (adjustedWith[photo] ?? PhotoAdjustments.none) != (adjustments[photo] ?? PhotoAdjustments.none) }
        // While a slider moves, only its last value is drawn: each one reads the photo again.
        if arrangement.distinctPhotos.contains(where: isOld) {
            try? await Task.sleep(for: .milliseconds(200))
            if Task.isCancelled { return }
        }
        for photo in arrangement.distinctPhotos where thumbnails[photo] == nil || isOld(photo) || alone.contains(photo) && !largeThumbnails.contains(photo) {
            let isLarge = alone.contains(photo), adjusted = adjustments[photo] ?? PhotoAdjustments.none
            let made = await Task.detached(priority: .utility) {
                ThumbnailCache.shared.thumbnail(url: photo, maxPixel: isLarge ? 800 : 400, adjustments: adjusted)
            }.value
            if Task.isCancelled { return }
            if let made { thumbnails[photo] = made }
            adjustedWith[photo] = adjusted
            if isLarge { largeThumbnails.insert(photo) } else { largeThumbnails.remove(photo) }
        }
    }
}

private extension View {
    /// A place whose photo can be dragged onto another place (not while each photo is repeated).
    @ViewBuilder
    func movablePlace(_ number: Int, enabled: Bool, thumbnail: CGImage?) -> some View {
        if enabled {
            draggable(String(number)) {
                if let thumbnail {
                    Image(decorative: thumbnail, scale: 1).resizable().aspectRatio(contentMode: .fit).frame(width: 80)
                }
            }
        } else {
            self
        }
    }
}

/// One photo of a sheet in its frame, drawn as the print draws it (from the thumbnail), reduced
/// for the screen.
struct FramedPlaceView: View {
    let thumbnail: CGImage
    let cell: PrintRaster.PixelRect
    let decoration: SheetDecoration
    let texts: SheetTexts
    let layout: SheetLayout
    let index: Int

    @State private var framed: CGImage?
    /// What `framed` shows.
    @State private var drawn: Key?

    private struct Key: Equatable {
        var thumbnail: ObjectIdentifier
        var cell: PrintRaster.PixelRect
        var decoration: SheetDecoration
        var texts: SheetTexts
        var layout: SheetLayout
        var index: Int

        /// The same place with other texts only (a caption being typed).
        func onlyTextsChanged(from other: Key) -> Bool {
            var same = other
            same.texts = texts
            same.decoration.texts = decoration.texts
            return same == self && other != self
        }
    }

    var body: some View {
        Group {
            if let framed {
                Image(decorative: framed, scale: 1).resizable().interpolation(.high)
            } else {
                Rectangle().fill(Color.gray.opacity(0.25))
            }
        }
        .task(id: key) {
            // While a caption is typed, wait for a pause: only the last text is drawn. Any other
            // change (a frame chosen or dragged here) is drawn at once.
            let key = self.key
            if framed != nil, let drawn, key.onlyTextsChanged(from: drawn) {
                try? await Task.sleep(for: .milliseconds(250))
                if Task.isCancelled { return }
            }
            let (thumbnail, cell, decoration, texts, layout, index) = (thumbnail, cell, decoration, texts, layout, index)
            let made = await Background.run(priority: .userInitiated) { stop in
                Self.render(thumbnail: thumbnail, cell: cell, decoration: decoration, texts: texts, layout: layout, index: index, stop: stop)
            }
            if !Task.isCancelled, let made {
                framed = made
                drawn = key
            }
        }
    }

    private var key: Key {
        Key(thumbnail: ObjectIdentifier(thumbnail), cell: cell, decoration: decoration, texts: texts, layout: layout, index: index)
    }

    nonisolated static func render(thumbnail: CGImage, cell: PrintRaster.PixelRect, decoration: SheetDecoration, texts: SheetTexts,
                                   layout: SheetLayout, index: Int, stop: StopFlag? = nil) -> CGImage? {
        guard let bitmap = try? PrintRaster.bitmap(from: thumbnail), stop?.isRaised != true,
              let placed = try? SheetPainter(decoration: decoration, layout: layout).framedCell(photo: bitmap, cell: cell, texts: texts, index: index),
              stop?.isRaised != true,
              let image = try? PrintRaster.image(from: placed) else { return nil }
        return FrameIcons.reduced(image, height: min(image.height, 700))
    }
}
