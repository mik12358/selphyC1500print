import Foundation

/// Which photo goes in which place of which sheet. By default the photos of the list in order; the user can
/// move them between places and sheets, and give a sheet its own number of photos (2.2).
struct SheetArrangement: Equatable, Sendable {
    /// The places, sheet after sheet (`count(ofSheet:)` each); nil: an empty place, left white.
    private(set) var places: [URL?] = []
    /// The photos of a sheet that has no number of its own.
    private(set) var perSheet: Int = 1
    /// The numbers chosen for single sheets, by sheet (nil, or past the end: `perSheet`). With no places, the photos
    /// of the list in order on sheets of these numbers.
    private(set) var ownCounts: [Int?] = []

    init() {}

    init(places: [URL?], perSheet: Int, ownCounts: [Int?] = []) {
        self.places = places
        self.perSheet = max(1, perSheet)
        self.ownCounts = Self.trimmed(ownCounts.map { $0.flatMap { SheetLayout(rawValue: $0) == nil ? nil : $0 } })
    }

    private static func trimmed(_ counts: [Int?]) -> [Int?] {
        var result = counts
        while let last = result.last, last == nil { result.removeLast() }
        return result
    }

    /// The photos in list order, sheet after sheet.
    static func listOrder(_ photos: [URL], layout: SheetLayout, ownCounts: [Int?] = []) -> SheetArrangement {
        SheetArrangement(places: photos.map { Optional($0) }, perSheet: layout.rawValue, ownCounts: ownCounts).squared()
    }

    /// Every photo on a sheet of its own, in every place of it (Repeat each photo, 1.3): one
    /// sheet per photo, in list order. `own`: the photos with a number of copies of their own.
    static func repeating(_ photos: [URL], layout: SheetLayout, own: [URL: SheetLayout] = [:]) -> SheetArrangement {
        let n = layout.rawValue
        let counts = photos.map { own[$0]?.rawValue ?? n }
        return SheetArrangement(places: zip(photos, counts).flatMap { Array(repeating: Optional($0), count: $1) }, perSheet: n,
                                ownCounts: counts.map { $0 == n ? nil : $0 })
    }

    // MARK: The number of photos of each sheet

    func count(ofSheet sheet: Int) -> Int { ownCount(ofSheet: sheet) ?? perSheet }

    /// nil: the common one.
    private func ownCount(ofSheet sheet: Int) -> Int? { ownCounts.indices.contains(sheet) ? ownCounts[sheet] : nil }

    func layout(ofSheet sheet: Int) -> SheetLayout { SheetLayout(rawValue: count(ofSheet: sheet)) ?? .one }

    /// Whether a sheet has a number of its own.
    var hasOwnCounts: Bool { !ownCounts.isEmpty }

    /// The places of each sheet.
    var ranges: [Range<Int>] {
        var result: [Range<Int>] = []
        var start = 0
        while start < places.count {
            let end = min(start + count(ofSheet: result.count), places.count)
            result.append(start..<end)
            start = end
        }
        return result
    }

    /// The number of photos of each sheet.
    var layouts: [SheetLayout] { ranges.indices.map(layout(ofSheet:)) }

    /// The number of photos of the sheet each photo is on.
    var layoutByPhoto: [URL: SheetLayout] {
        var result: [URL: SheetLayout] = [:]
        for (sheet, range) in ranges.enumerated() {
            for case let photo? in places[range] { result[photo] = layout(ofSheet: sheet) }
        }
        return result
    }

    /// Gives one sheet its own number of photos (the common one takes the choice back). Those that no longer fit
    /// move on to the next sheet, before the photos there; the places added stay empty until they are filled.
    mutating func setCount(_ layout: SheetLayout, ofSheet sheet: Int) {
        var groups = sheets
        guard groups.indices.contains(sheet), layout.rawValue != count(ofSheet: sheet) else { return }
        let count = layout.rawValue
        while ownCounts.count <= sheet { ownCounts.append(nil) }
        ownCounts[sheet] = count == perSheet ? nil : count
        ownCounts = Self.trimmed(ownCounts)
        let content = groups[sheet]
        var moving: [URL] = []
        if content.dropFirst(count).allSatisfy({ $0 == nil }) {
            groups[sheet] = Array(content.prefix(count))
        } else {
            let photos = content.compactMap { $0 }
            groups[sheet] = Array(photos.prefix(count))
            moving = Array(photos.dropFirst(count))
        }
        groups[sheet] += Array(repeating: nil, count: count - groups[sheet].count)
        var next = sheet + 1
        while !moving.isEmpty {
            if next == groups.count { groups.append([]) }
            let photos = moving + groups[next].compactMap { $0 }, room = self.count(ofSheet: next)
            groups[next] = Array(photos.prefix(room))
            groups[next] += Array(repeating: nil, count: room - groups[next].count)
            moving = Array(photos.dropFirst(room))
            next += 1
        }
        places = groups.flatMap { $0 }
        self = squared()
    }

    /// The same photos in the same order, with one number for all the sheets.
    func alike() -> SheetArrangement {
        hasOwnCounts ? SheetArrangement(places: photos.map { Optional($0) }, perSheet: perSheet).squared() : self
    }

    /// Whole sheets: the last one filled with empty places, those left with no photo at the end dropped.
    private func squared() -> SheetArrangement {
        var result = self
        if let last = ranges.indices.last {
            let missing = count(ofSheet: last) - ranges[last].count
            result.places += Array(repeating: nil, count: missing)
        }
        for range in result.ranges.reversed() {
            guard result.places[range].allSatisfy({ $0 == nil }) else { break }
            result.places.removeSubrange(range)
        }
        // The number of a sheet that is gone is not that of the next one made there.
        result.ownCounts = Self.trimmed(Array(ownCounts.prefix(result.ranges.count)))
        return result
    }

    // MARK: Following the list

    /// Whether every sheet holds copies of one photo only.
    var repeatsEachPhoto: Bool {
        !places.isEmpty && layouts.contains { $0 != .one }
            && sheets.allSatisfy { sheet in sheet.allSatisfy { $0 != nil && $0 == sheet.first! } }
    }

    /// The photos, each once, in the order they are printed.
    var distinctPhotos: [URL] {
        var seen = Set<URL>()
        return photos.filter { seen.insert($0).inserted }
    }

    /// The arrangement for `photos` and `layout`. With the same number of photos per sheet, every
    /// photo still in the list keeps its place and a removed one leaves its place empty; a photo
    /// added goes in the first empty place, else on a new sheet at the end. With another number of
    /// photos per sheet the photos are laid out again in the order of their places, except on the sheets with a
    /// number of their own, which stay as they are. Sheets left with no photo are dropped.
    func reconciled(with photos: [URL], layout: SheetLayout) -> SheetArrangement {
        let n = layout.rawValue
        if places.isEmpty {
            // The sheets as they were when their numbers were chosen: a number stays with its photos.
            let made = inListOrder(photos)
            return made.perSheet == n || made.places.isEmpty ? .listOrder(photos, layout: layout, ownCounts: ownCounts) : made.reconciled(with: photos, layout: layout)
        }
        let inList = Set(photos)
        var seen = Set<URL>()
        var result: [URL?] = [], counts: [Int?] = []
        // The photos of the sheets without a number of their own, to be laid out again.
        var loose: [URL?] = []
        func layOutLoose() {
            while loose.count % n != 0 { loose.append(nil) }
            counts += Array(repeating: nil, count: loose.count / n)
            result += loose
            loose = []
        }
        for (sheet, range) in ranges.enumerated() {
            let kept = places[range].map { place -> URL? in
                guard let url = place, inList.contains(url), seen.insert(url).inserted else { return nil }
                return url
            }
            guard kept.contains(where: { $0 != nil }) else { continue }
            let own = ownCount(ofSheet: sheet)
            if own == nil, n != perSheet {
                loose += kept.filter { $0 != nil }
            } else {
                layOutLoose()
                counts.append(own)
                result += kept
                // Damaged on disk: a last sheet that is not whole.
                result += Array(repeating: nil, count: (own ?? n) - kept.count)
            }
        }
        layOutLoose()
        for photo in photos where seen.insert(photo).inserted {
            if let empty = result.firstIndex(where: { $0 == nil }) { result[empty] = photo } else { result.append(photo) }
        }
        return SheetArrangement(places: result, perSheet: n, ownCounts: counts).squared()
    }

    /// Without the photos left out of the print: the others close up, as if those were not in the list; an
    /// empty place of the user's stays empty. A sheet with nothing else on it goes with its number, so that the sheets
    /// after it stay as they are.
    func leavingOut(_ leftOut: Set<URL>) -> SheetArrangement {
        guard !leftOut.isEmpty else { return self }
        var result: [URL?] = [], counts: [Int?] = []
        for (sheet, range) in ranges.enumerated() where !holdsOnly(leftOut, sheet: places[range]) {
            result += places[range].filter { place in place.map { !leftOut.contains($0) } ?? true }
            counts.append(ownCount(ofSheet: sheet))
        }
        // The empty places that close up can fill a sheet: it would be shown, and never printed.
        return SheetArrangement(places: result, perSheet: perSheet, ownCounts: counts).withoutEmptySheets()
    }

    /// Whether every photo of a sheet, and there is one, is among `photos`.
    private func holdsOnly(_ photos: Set<URL>, sheet: ArraySlice<URL?>) -> Bool {
        let there = sheet.compactMap { $0 }
        return !there.isEmpty && there.allSatisfy(photos.contains)
    }

    /// This arrangement of the whole list after its sheets, shown without the photos left out, were changed to
    /// `shown`: those photos keep their places for when they are printed again, and the others are where they are shown.
    func merging(_ shown: SheetArrangement, leavingOut leftOut: Set<URL>) -> SheetArrangement {
        guard !leftOut.isEmpty else { return shown }
        let wanted = shown.withoutEmptySheets()
        // The places shown with the photos left out in between, and the sheets that have only such photos.
        var next = wanted.places[...]
        var flow: [URL?] = [], apart: [(at: Int, places: [URL?], own: Int?)] = []
        for (sheet, range) in ranges.enumerated() {
            if holdsOnly(leftOut, sheet: places[range]) {
                apart.append((flow.count, Array(places[range]), ownCount(ofSheet: sheet)))
                continue
            }
            for place in places[range] {
                if let place, leftOut.contains(place) { flow.append(place) } else if let there = next.popFirst() { flow.append(there) }
            }
        }
        flow += next
        let filled = SheetArrangement(places: flow, perSheet: perSheet, ownCounts: wanted.ownCounts).squared()
        var result: [URL?] = [], counts: [Int?] = []
        var waiting = apart[...]
        func putSheetsApart(upTo place: Int) {
            while let first = waiting.first, first.at <= place {
                waiting.removeFirst()
                result += first.places
                counts.append(first.own)
            }
        }
        for (sheet, range) in filled.ranges.enumerated() {
            putSheetsApart(upTo: range.lowerBound)
            result += filled.places[range]
            counts.append(filled.ownCount(ofSheet: sheet))
        }
        putSheetsApart(upTo: .max)
        let merged = SheetArrangement(places: result, perSheet: perSheet, ownCounts: counts).withoutEmptySheets()
        if merged.leavingOut(leftOut) == wanted { return merged }
        // Their places are no more: they go after the sheets shown, which must not change for them.
        result = wanted.places
        counts = wanted.ranges.indices.map(wanted.ownCount(ofSheet:))
        for sheet in apart {
            result += sheet.places
            counts.append(sheet.own)
        }
        result += flow.filter { place in place.map(leftOut.contains) ?? false }
        return SheetArrangement(places: result, perSheet: perSheet, ownCounts: counts).squared()
    }

    /// What to keep of the sheets of `photos` (this is their arrangement) once those shown, without the ones left out,
    /// were changed to `shown`. In list order only the numbers are kept, the photos left out in order too: from here on
    /// the sheets follow the list, as before any photo was moved (a photo removed leaves no empty place).
    func changed(to shown: SheetArrangement, of photos: [URL], leavingOut leftOut: Set<URL>) -> SheetArrangement {
        let shown = shown.withoutEmptySheets()
        let merged = merging(shown, leavingOut: leftOut)
        if merged.isListOrder(of: photos) { return merged.countsOnly }
        let numbers = shown.countsOnly
        if shown.isListOrder(of: photos.filter { !leftOut.contains($0) }),
           numbers.inListOrder(photos).leavingOut(leftOut) == shown { return numbers }
        return merged
    }

    /// Without the sheets whose last photo was moved away; their numbers go with them.
    func withoutEmptySheets() -> SheetArrangement {
        let kept = ranges.indices.filter { places[ranges[$0]].contains { $0 != nil } }
        return SheetArrangement(places: kept.flatMap { places[ranges[$0]] }, perSheet: perSheet, ownCounts: kept.map(ownCount(ofSheet:))).squared()
    }

    /// What to keep of a choice when `photo` leaves the list `photos`: a sheet that is gone takes its number with it, so
    /// that the other sheets keep theirs and one made later has the common one. A photo that was left out of the print
    /// (`leftOut`: all of those) leaves no empty place either: the sheets stay as they are shown.
    func removing(_ photo: URL, from photos: [URL], leavingOut leftOut: Set<URL> = [], layout: SheetLayout) -> SheetArrangement {
        let remaining = photos.filter { $0 != photo }
        let whole: SheetArrangement
        if places.isEmpty {
            guard hasOwnCounts else { return self }
            whole = inListOrder(photos)
            let kept = whole.ranges.indices.filter { whole.places[whole.ranges[$0]].contains { $0 != nil && $0 != photo } }
            let numbers = SheetArrangement(places: [], perSheet: whole.perSheet, ownCounts: kept.map(whole.ownCount(ofSheet:))).inListOrder(remaining)
            if !leftOut.contains(photo) || numbers.leavingOut(leftOut) == whole.leavingOut(leftOut) { return numbers.countsOnly }
        } else {
            // With another number per sheet now, the photos added since are laid out after these: not yet.
            let isCurrent = layout.rawValue == perSheet, placed = Set(self.photos)
            func following(_ list: [URL]) -> SheetArrangement {
                reconciled(with: isCurrent ? list : list.filter(placed.contains), layout: SheetLayout(rawValue: perSheet) ?? .one)
            }
            guard leftOut.contains(photo) else { return hasOwnCounts ? following(remaining) : self }
            whole = following(photos)
        }
        let shown = whole.leavingOut(leftOut), others = leftOut.subtracting([photo])
        let result = whole.leavingOut([photo])
        return result.leavingOut(others) == shown ? result : result.merging(shown, leavingOut: others)
    }

    /// What to keep when the sheets are the list in order: only their numbers, so that they go on following the list.
    var countsOnly: SheetArrangement { SheetArrangement(places: [], perSheet: perSheet, ownCounts: ownCounts) }

    /// The photos of the list in order, on sheets of the numbers chosen here.
    func inListOrder(_ photos: [URL]) -> SheetArrangement {
        .listOrder(photos, layout: SheetLayout(rawValue: perSheet) ?? .one, ownCounts: ownCounts)
    }

    // MARK: Reading and moving

    /// The sheets, place by place.
    var sheets: [[URL?]] { ranges.map { Array(places[$0]) } }

    /// The photos in the order they are printed.
    var photos: [URL] { places.compactMap { $0 } }

    /// Whether this is the plain list order (no empty place before the last photo), whatever the number of each sheet.
    func isListOrder(of photos: [URL]) -> Bool { places == inListOrder(photos).places }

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
