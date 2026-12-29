import CoreGraphics
import Foundation
import SwiftUI

/// Which photo goes in which place of which sheet when two or four photos share a sheet. By default
/// the photos of the list in order; the user can move them between places and sheets.
struct SheetArrangement: Equatable, Sendable {
    /// The places, sheet after sheet (`perSheet` each); nil: an empty place, left white.
    private(set) var places: [URL?] = []
    private(set) var perSheet: Int = 1

    init() {}

    init(places: [URL?], perSheet: Int) {
        self.places = places
        self.perSheet = max(1, perSheet)
    }

    /// The photos in list order, sheet after sheet.
    static func listOrder(_ photos: [URL], layout: SheetLayout) -> SheetArrangement {
        SheetArrangement().reconciled(with: photos, layout: layout)
    }

    /// Every photo on a sheet of its own, in every place of it (Repeat each photo, 1.3): one
    /// sheet per photo, in list order.
    static func repeating(_ photos: [URL], layout: SheetLayout) -> SheetArrangement {
        let n = layout.rawValue
        return SheetArrangement(places: photos.flatMap { Array(repeating: Optional($0), count: n) }, perSheet: n)
    }

    /// Whether every sheet holds copies of one photo only.
    var repeatsEachPhoto: Bool {
        perSheet > 1 && !places.isEmpty && sheets.allSatisfy { sheet in sheet.allSatisfy { $0 != nil && $0 == sheet.first! } }
    }

    /// The photos, each once, in the order they are printed.
    var distinctPhotos: [URL] {
        var seen = Set<URL>()
        return photos.filter { seen.insert($0).inserted }
    }

    /// The arrangement for `photos` and `layout`. With the same number of photos per sheet, every
    /// photo still in the list keeps its place and a removed one leaves its place empty; a photo
    /// added goes in the first empty place, else on a new place at the end. With another number of
    /// photos per sheet the photos are laid out again in the order of their places. Sheets left
    /// with no photo at the end are dropped.
    func reconciled(with photos: [URL], layout: SheetLayout) -> SheetArrangement {
        let n = layout.rawValue
        let inList = Set(photos)
        var seen = Set<URL>()
        var result: [URL?]
        if n == perSheet {
            result = places.map { place in
                guard let url = place, inList.contains(url), seen.insert(url).inserted else { return nil }
                return url
            }
        } else {
            result = places.compactMap { $0 }.filter { inList.contains($0) && seen.insert($0).inserted }
        }
        for photo in photos where !seen.contains(photo) {
            seen.insert(photo)
            if let empty = result.firstIndex(where: { $0 == nil }) { result[empty] = photo } else { result.append(photo) }
        }
        while result.count % n != 0 { result.append(nil) }
        while result.count >= n, result.suffix(n).allSatisfy({ $0 == nil }) { result.removeLast(n) }
        return SheetArrangement(places: result, perSheet: n)
    }

    /// Without the photos left out of the print: the others close up, as if those were not in the list; an
    /// empty place of the user's stays empty.
    func leavingOut(_ leftOut: Set<URL>) -> SheetArrangement {
        guard !leftOut.isEmpty else { return self }
        var result = places.filter { place in place.map { !leftOut.contains($0) } ?? true }
        while result.count % perSheet != 0 { result.append(nil) }
        while result.count >= perSheet, result.suffix(perSheet).allSatisfy({ $0 == nil }) { result.removeLast(perSheet) }
        return SheetArrangement(places: result, perSheet: perSheet)
    }

    /// This arrangement of the whole list after its sheets, shown without the photos left out, were changed to
    /// `shown`: those photos keep their places for when they are printed again.
    func merging(_ shown: SheetArrangement, leavingOut leftOut: Set<URL>) -> SheetArrangement {
        guard !leftOut.isEmpty else { return shown }
        var next = shown.places[...]
        var result = places.map { place -> URL? in
            if let place, leftOut.contains(place) { return place }
            return next.popFirst() ?? nil
        }
        result += next
        while result.count % perSheet != 0 { result.append(nil) }
        while result.count >= perSheet, result.suffix(perSheet).allSatisfy({ $0 == nil }) { result.removeLast(perSheet) }
        return SheetArrangement(places: result, perSheet: perSheet)
    }

    /// What to keep when a photo left out of the print leaves the list `photos` too: the others stay where they are
    /// shown, instead of finding its place empty. The plain list order stays one.
    func removing(leftOut photo: URL, from photos: [URL], layout: SheetLayout) -> SheetArrangement {
        guard !places.isEmpty else { return self }
        return (layout.rawValue == perSheet ? reconciled(with: photos, layout: layout) : self).leavingOut([photo])
    }

    /// The sheets, place by place.
    var sheets: [[URL?]] {
        stride(from: 0, to: places.count, by: perSheet).map { Array(places[$0..<min($0 + perSheet, places.count)]) }
    }

    /// The photos in the order they are printed.
    var photos: [URL] { places.compactMap { $0 } }

    /// Whether this is the plain list order (no empty place before the last photo).
    func isListOrder(of photos: [URL]) -> Bool {
        self == Self.listOrder(photos, layout: SheetLayout(rawValue: perSheet) ?? .one)
    }

    /// Swaps the contents of two places (a photo moved onto an empty place leaves its own empty).
    mutating func swapPlaces(_ a: Int, _ b: Int) {
        guard places.indices.contains(a), places.indices.contains(b), a != b else { return }
        places.swapAt(a, b)
    }

    /// The same with each photo replaced by its copy (a photo without a copy leaves its place empty).
    func mapped(_ copies: [URL: URL]) -> [[URL?]] {
        sheets.map { $0.map { $0.flatMap { copies[$0] } } }
    }
}

/// The sheets of two or four photos as they will print: every sheet, each photo whole in its
/// place. A photo dragged onto another place swaps with it, also between sheets; a click shows it
/// in the preview.
struct SheetsLayoutView: View {
    let arrangement: SheetArrangement
    let layout: SheetLayout
    let listPhotos: [URL]
    let current: URL?
    let onChange: (SheetArrangement) -> Void
    var select: (URL) -> Void = { _ in }
    /// The white border between the photos and at the edge, as it will print.
    var spacing: PrintRaster.Spacing = .standard
    /// Borderless, or with the white border the printer leaves.
    var paper: SheetPaper = .borderless
    /// The frames (1.2): the frame of all photos, the calendar month and the language printed;
    /// each photo takes its own frame if it has one. Plain: the photos alone, as before.
    var decoration = SheetDecoration()
    /// A frame dragged onto a photo: that photo's own frame.
    var setFrame: (SheetStyle, URL) -> Void = { _, _ in }
    /// Repeat each photo (1.3): every sheet holds copies of one photo; the places are not moved.
    var repeating = false

    @State private var thumbnails: [URL: CGImage] = [:]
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
        let byHeight = available.height - 130
        return min(420, max(180, min(byWidth, byHeight)))
    }

    var body: some View {
        GeometryReader { geometry in
            let height = Self.sheetHeight(for: geometry.size, sheets: arrangement.sheets.count)
            content(sheetHeight: height, columns: Self.columns(for: geometry.size.width, sheetHeight: height))
        }
        // Again when a frame comes into use: its dates are read then (off the main thread).
        .task(id: ThumbnailsKey(photos: arrangement.distinctPhotos,
                                framed: decoration.style != .plain || PhotoFrames.shared.hasOwnFrames)) { await loadThumbnails() }
    }

    private struct ThumbnailsKey: Equatable {
        var photos: [URL]
        var framed: Bool
    }

    /// How many sheets fit side by side.
    static func columns(for width: CGFloat, sheetHeight: CGFloat) -> Int {
        let column = sheetHeight * CGFloat(PrintRaster.postcardWidth) / CGFloat(PrintRaster.postcardHeight) + 24
        return max(1, Int((width - 2 * Design.m - 2 * Design.s + Design.l) / (column + Design.l)))
    }

    private func content(sheetHeight: CGFloat, columns: Int) -> some View {
        VStack(alignment: .leading, spacing: Design.s) {
            HStack(spacing: Design.m) {
                Text(trf("Photos: %d · Sheets: %d · %d per sheet", arrangement.distinctPhotos.count, arrangement.sheets.count, layout.rawValue))
                    .font(.callout.weight(.medium))
                Spacer()
                if !repeating {
                    Button(tr("Back to the list order")) { onChange(.listOrder(listPhotos, layout: layout)) }
                        .disabled(arrangement.isListOrder(of: listPhotos))
                }
            }
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(sheetHeight * CGFloat(PrintRaster.postcardWidth) / CGFloat(PrintRaster.postcardHeight) + 24),
                                                             spacing: Design.l, alignment: .top), count: columns),
                          alignment: .leading, spacing: Design.l) {
                    ForEach(Array(arrangement.sheets.enumerated()), id: \.offset) { sheetIndex, places in
                        VStack(spacing: Design.xs) {
                            sheet(places, first: sheetIndex * layout.rawValue, height: sheetHeight)
                            Text(trf("Sheet %d", sheetIndex + 1)).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                    }
                }
                .padding(Design.s)
            }
            Text(repeating
                 ? tr("Every sheet holds copies of one photo, in list order. To move the photos between places, turn off “Repeat each photo”. The originals are shown here; the corrected copies are printed.")
                 : tr("Drag a photo onto another place, also of another sheet, to swap them; an empty place stays white. The originals are shown here; the corrected copies are printed."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(3)
        }
        .padding(Design.m)
    }

    private func sheet(_ places: [URL?], first: Int, height: CGFloat) -> some View {
        let dots = CGSize(width: PrintRaster.postcardWidth, height: PrintRaster.postcardHeight)
        let scale = height / dots.height
        let size = CGSize(width: dots.width * scale, height: height)
        let area = paper.area
        let cells = PrintRaster.cells(for: layout, width: area.width, height: area.height, spacing: spacing)
        let decorated = sheetDecoration(for: places)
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
                place(index < places.count ? places[index] : nil, number: first + index, cell: cell, scale: scale,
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
    private func place(_ photo: URL?, number: Int, cell: PrintRaster.PixelRect, scale: CGFloat,
                       decoration: SheetDecoration, index: Int) -> some View {
        let targeted = target == number
        let style = decoration.style(at: index)
        ZStack {
            if let photo {
                Group {
                    if let image = thumbnails[photo] {
                        if style == .plain {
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
                .accessibilityLabel(trf("Place %d: %@", number % layout.rawValue + 1, photo.lastPathComponent))
                .accessibilityValue(style == .plain ? "" : style.title)
            } else {
                RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(Color.gray.opacity(0.6), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
                    .overlay(Text(tr("empty")).font(.caption2).foregroundStyle(Color.gray))
                    .accessibilityLabel(trf("Place %d: empty", number % layout.rawValue + 1))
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

    private func loadThumbnails() async {
        // The dates the frames write, read off the main thread first.
        if decoration.style != .plain || PhotoFrames.shared.hasOwnFrames {
            await PhotoCaptions.shared.loadDates(for: arrangement.distinctPhotos)
        }
        for photo in arrangement.distinctPhotos where thumbnails[photo] == nil {
            let made = await Task.detached(priority: .utility) {
                ThumbnailCache.shared.thumbnail(url: photo, maxPixel: 400)
            }.value
            if Task.isCancelled { return }
            if let made { thumbnails[photo] = made }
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
