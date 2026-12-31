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
        let ranges = self.ranges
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
        if hasOwnCounts, n != perSheet, let chosen = SheetLayout(rawValue: perSheet) {
            // The photos added since go first where they were shown, some of them on a sheet that stays as it is.
            let whole = reconciled(with: photos, layout: chosen)
            if whole != self { return whole.reconciled(with: photos, layout: layout) }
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
        // Filled in order: the next empty place is always after the last one filled.
        var next = 0
        for photo in photos where seen.insert(photo).inserted {
            if let empty = result[next...].firstIndex(where: { $0 == nil }) { result[empty] = photo; next = empty + 1 } else { result.append(photo); next = result.count }
        }
        return SheetArrangement(places: result, perSheet: n, ownCounts: counts).squared()
    }

    /// Without the photos left out of the print: the others close up, as if those were not in the list; an
    /// empty place of the user's stays empty. A sheet with a number of its own keeps it with its photos: none of them moves to
    /// another sheet, and the places freed there are filled from the sheets that follow, up to the next one with its own. A
    /// sheet with nothing else on it goes with its number, so that the sheets after it stay as they are.
    func leavingOut(_ leftOut: Set<URL>) -> SheetArrangement {
        guard !leftOut.isEmpty else { return self }
        var result: [URL?] = [], counts: [Int?] = []
        // The last sheet with its own number, and the places of those without one after it.
        var numbered: (places: [URL?], count: Int)?
        var run: [URL?] = []
        func close() {
            if let sheet = numbered {
                let filling = run.prefix(sheet.count - sheet.places.count)
                run.removeFirst(filling.count)
                result += sheet.places + filling
                result += Array(repeating: nil, count: sheet.count - sheet.places.count - filling.count)
                counts.append(sheet.count)
            }
            let sheets = Self.sheets(of: run, perSheet: perSheet)
            result += sheets
            counts += Array(repeating: nil, count: sheets.count / perSheet)
            numbered = nil
            run = []
        }
        for (sheet, range) in ranges.enumerated() {
            let own = ownCount(ofSheet: sheet)
            if own != nil { close() }
            guard !holdsOnly(leftOut, sheet: places[range]) else { continue }
            let kept = places[range].filter { place in place.map { !leftOut.contains($0) } ?? true }
            if let own { numbered = (kept, own) } else { run += kept }
        }
        close()
        // The empty places that close up can fill a sheet: it would be shown, and never printed.
        return SheetArrangement(places: result, perSheet: perSheet, ownCounts: counts).withoutEmptySheets()
    }

    /// Places in a row as whole sheets, without empty ones at the end.
    private static func sheets(of run: [URL?], perSheet: Int) -> [URL?] {
        var places = run
        while let last = places.last, last == nil { places.removeLast() }
        while places.count % perSheet != 0 { places.append(nil) }
        return places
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
        if wanted == leavingOut(leftOut) { return self }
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
        let near = nearTheirNeighbours(leftOut, in: wanted)
        if near.leavingOut(leftOut) == wanted { return near }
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

    /// `shown` with the photos left out put back each before the photo it had after it here, on a sheet with a number of its
    /// own if it was on one that is still there. For the caller to check: not every change leaves such places.
    private func nearTheirNeighbours(_ leftOut: Set<URL>, in shown: SheetArrangement) -> SheetArrangement {
        // The sheets shown: each with its own number by itself, the others in runs.
        var parts: [(places: [URL?], own: Int?)] = []
        for (sheet, range) in shown.ranges.enumerated() {
            let own = shown.ownCount(ofSheet: sheet)
            if own == nil, let last = parts.last, last.own == nil {
                parts[parts.count - 1].places += shown.places[range]
            } else {
                parts.append((Array(shown.places[range]), own))
            }
        }
        func part(of photo: URL?) -> Int? { photo.flatMap { photo in parts.firstIndex { $0.places.contains(photo) } } }
        func trim(_ index: Int) { while let last = parts[index].places.last, last == nil { parts[index].places.removeLast() } }
        for (sheet, range) in ranges.enumerated() {
            let own = ownCount(ofSheet: sheet)
            func next(after index: Int) -> URL? { places[(index + 1)...].lazy.compactMap { $0 }.first { !leftOut.contains($0) } }
            if own != nil, holdsOnly(leftOut, sheet: places[range]) {
                // The whole sheet again, before that of the photo after it.
                let following = next(after: range.upperBound - 1)
                var at = part(of: following) ?? parts.count
                if at < parts.count, parts[at].own == nil, let index = parts[at].places.firstIndex(of: following) {
                    let before = parts[at].places[..<index].count { place in place.map { !leftOut.contains($0) } ?? true }
                    var toKeep = before / perSheet * perSheet, split = 0
                    while toKeep > 0 {
                        if parts[at].places[split].map({ !leftOut.contains($0) }) ?? true { toKeep -= 1 }
                        split += 1
                    }
                    if split > 0 {
                        let rest = Array(parts[at].places[split...])
                        parts[at].places.removeSubrange(split...)
                        at += 1
                        parts.insert((rest, nil), at: at)
                    }
                }
                parts.insert((Array(places[range]), own), at: at)
                continue
            }
            for index in range {
                guard let photo = places[index], leftOut.contains(photo) else { continue }
                let following = next(after: index)
                if own != nil, let mate = places[range].compactMap({ $0 }).last(where: { !leftOut.contains($0) }),
                   let at = part(of: mate), let count = parts[at].own {
                    let place = parts[at].places.firstIndex(of: following) ?? parts[at].places.firstIndex(of: mate)! + 1
                    if let empty = parts[at].places[place...].firstIndex(of: nil) { parts[at].places.remove(at: empty) }
                    parts[at].places.insert(photo, at: place)
                    // One more than fits: it came from the sheets after this one.
                    if parts[at].places.count > count {
                        let last = parts[at].places.removeLast()
                        if at + 1 == parts.count || parts[at + 1].own != nil { parts.insert(([], nil), at: at + 1) }
                        parts[at + 1].places.insert(last, at: 0)
                    }
                } else if let at = part(of: following), parts[at].own == nil {
                    parts[at].places.insert(photo, at: parts[at].places.firstIndex(of: following)!)
                } else {
                    // Before a sheet with its own number, or last: at the end of the sheets before it.
                    var at = part(of: following) ?? parts.count
                    if at == 0 || parts[at - 1].own != nil { parts.insert(([], nil), at: at) } else { at -= 1 }
                    trim(at)
                    parts[at].places.append(photo)
                }
            }
        }
        var result: [URL?] = [], counts: [Int?] = []
        for part in parts {
            let sheets = part.own == nil ? Self.sheets(of: part.places, perSheet: perSheet) : part.places
            result += sheets
            counts += part.own == nil ? Array(repeating: nil, count: sheets.count / perSheet) : [part.own]
        }
        return SheetArrangement(places: result, perSheet: perSheet, ownCounts: counts).withoutEmptySheets()
    }

    /// What to keep of the sheets of `photos` (this is their arrangement) once those shown, without the ones left out,
    /// were changed to `shown`. In list order only the numbers are kept, the photos left out in order too: from here on
    /// the sheets follow the list, as before any photo was moved (a photo removed leaves no empty place).
    func changed(to shown: SheetArrangement, of photos: [URL], leavingOut leftOut: Set<URL>) -> SheetArrangement {
        let shown = shown.withoutEmptySheets()
        let merged = merging(shown, leavingOut: leftOut)
        if merged.isListOrder(of: photos) { return merged.countsOnly }
        // Nothing changed: nor do the photos left out.
        guard shown != leavingOut(leftOut), shown.isListOrder(of: photos.filter { !leftOut.contains($0) }) else { return merged }
        for numbers in [merged.countsOnly, shown.countsOnly] {
            let inOrder = numbers.inListOrder(photos)
            if inOrder.leavingOut(leftOut) == shown, inOrder.keepsNumbers(of: leftOut, from: merged) { return numbers }
        }
        return merged
    }

    /// Whether each photo of `photos` that is on a sheet with a number of its own in `other` is on such a sheet here, with the
    /// same photos.
    private func keepsNumbers(of photos: Set<URL>, from other: SheetArrangement) -> Bool {
        func numbered(_ arrangement: SheetArrangement) -> [Int: Set<Set<URL>>] {
            var result: [Int: Set<Set<URL>>] = [:]
            for (sheet, range) in arrangement.ranges.enumerated() {
                guard let own = arrangement.ownCount(ofSheet: sheet) else { continue }
                let there = Set(arrangement.places[range].compactMap { $0 })
                if !there.isDisjoint(with: photos) { result[own, default: []].insert(there) }
            }
            return result
        }
        return numbered(self) == numbered(other)
    }

    /// Without the sheets whose last photo was moved away; their numbers go with them.
    func withoutEmptySheets() -> SheetArrangement {
        let ranges = self.ranges
        let kept = ranges.indices.filter { places[ranges[$0]].contains { $0 != nil } }
        return SheetArrangement(places: kept.flatMap { places[ranges[$0]] }, perSheet: perSheet, ownCounts: kept.map(ownCount(ofSheet:))).squared()
    }

    /// What to keep of a choice when `photo` leaves the list `photos`: a sheet that is gone takes its number with it, and the
    /// others keep theirs with their photos. A photo that was left out of the print
    /// (`leftOut`: all of those) leaves no empty place either: the sheets stay as they are shown.
    func removing(_ photo: URL, from photos: [URL], leavingOut leftOut: Set<URL> = [], layout: SheetLayout) -> SheetArrangement {
        if hasOwnCounts, layout.rawValue != perSheet {
            // The common number changed since: the sheets are now these.
            let current = reconciled(with: photos, layout: layout)
            return (current.isListOrder(of: photos) ? current.countsOnly : current).removing(photo, from: photos, leavingOut: leftOut, layout: layout)
        }
        if places.isEmpty, !hasOwnCounts { return self }
        let remaining = photos.filter { $0 != photo }
        let whole: SheetArrangement
        if places.isEmpty {
            let kept = without([photo], from: photos)
            guard leftOut.contains(photo) else { return kept }
            whole = inListOrder(photos)
            if kept.reconciled(with: remaining, layout: layout).leavingOut(leftOut) == whole.leavingOut(leftOut) { return kept }
        } else {
            // With another number per sheet now, the photos added since are laid out after these: not yet.
            let isCurrent = layout.rawValue == perSheet, placed = Set(self.photos)
            func following(_ list: [URL]) -> SheetArrangement {
                reconciled(with: isCurrent ? list : list.filter(placed.contains), layout: SheetLayout(rawValue: perSheet) ?? .one)
            }
            if !leftOut.contains(photo), !hasOwnCounts { return self }
            whole = following(photos)
            // From the sheets as they are, with the photos added since where they are shown.
            if !leftOut.contains(photo) { return whole.reconciled(with: remaining, layout: layout) }
        }
        let shown = whole.leavingOut(leftOut), others = leftOut.subtracting([photo])
        let result = whole.leavingOut([photo])
        if result.leavingOut(others) == shown { return result }
        // Its sheet is left out altogether: the photos still on it keep it, with its number.
        var vacated = whole
        for index in vacated.places.indices where vacated.places[index] == photo { vacated.places[index] = nil }
        vacated = vacated.withoutEmptySheets()
        return vacated.leavingOut(others) == shown ? vacated : result.merging(shown, leavingOut: others)
    }

    /// The numbers chosen for the sheets of `photos`, in list order, once some of them are gone: only the numbers as long as the
    /// sheets are still the list in order, else the places too, so that each number stays with its photos.
    func without(_ gone: Set<URL>, from photos: [URL]) -> SheetArrangement {
        guard places.isEmpty, hasOwnCounts, !gone.isEmpty else { return self }
        let result = inListOrder(photos).leavingOut(gone)
        return result.isListOrder(of: photos.filter { !gone.contains($0) }) ? result.countsOnly : result
    }

    /// The sheets of the last session (`saved`, of the photos `savedPhotos`) before those chosen meanwhile (`current`, of
    /// `currentPhotos`, some of which can be in both and stay on their saved sheet), for the list of the first and then the
    /// second: each number stays with its photos.
    static func reopening(_ saved: SheetArrangement, of savedPhotos: [URL], before current: SheetArrangement, of currentPhotos: [URL],
                          layout: SheetLayout) -> SheetArrangement {
        let wasChosen = !current.places.isEmpty || current.hasOwnCounts
        let inBoth = !Set(savedPhotos).isDisjoint(with: currentPhotos)
        guard wasChosen ? saved.hasOwnCounts || current.hasOwnCounts : saved.hasOwnCounts && inBoth else { return wasChosen ? current : saved }
        var result = saved.reconciled(with: savedPhotos, layout: layout)
        // Photos only added are not placed yet: they go where any photo added does.
        guard wasChosen else { return result }
        let added = current.reconciled(with: currentPhotos, layout: layout).leavingOut(Set(savedPhotos))
        result = SheetArrangement(places: result.places + added.places, perSheet: result.perSheet,
                                  ownCounts: result.ranges.indices.map(result.ownCount(ofSheet:)) + added.ownCounts)
        return result.isListOrder(of: savedPhotos + currentPhotos.filter { !savedPhotos.contains($0) }) && !inBoth ? result.countsOnly : result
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
