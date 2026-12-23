import Foundation

/// The albums as the sidebar lists them: searched by name and sorted by date or name, locally
/// (all albums are read at once: a few hundred are a few hundred kilobytes). The date of
/// an album is when its newest photo was taken. PhotoPrism's manual albums do not say it: it is
/// read once and kept until the album changes (its UpdatedAt or number of photos).
public struct ServerCatalogue: Sendable, Equatable {
    public enum Order: String, Sendable, CaseIterable {
        /// Newest first; albums without a date last.
        case date
        /// By title, as a person reads it (numbers by value, case and accents ignored).
        case name
    }

    /// What is known of an album's date, and for which state of the album.
    public struct DateEntry: Codable, Equatable, Sendable {
        public var updatedAt: String
        public var photoCount: Int
        /// nil: no photo with a date.
        public var date: Date?

        public init(updatedAt: String, photoCount: Int, date: Date?) {
            self.updatedAt = updatedAt
            self.photoCount = photoCount
            self.date = date
        }
    }

    public var albums: [ServerAlbum]
    /// By album UID.
    public var dates: [String: DateEntry]

    public init(albums: [ServerAlbum] = [], dates: [String: DateEntry] = [:]) {
        self.albums = albums
        self.dates = dates
    }

    /// The albums whose date must be read (new, or changed since it was read). Empty albums have none.
    public var albumsNeedingDates: [ServerAlbum] {
        albums.filter { album in
            guard album.photoCount > 0, album.newestDate == nil else { return false }
            guard let entry = dates[album.uid] else { return true }
            return entry.updatedAt != album.updatedAt || entry.photoCount != album.photoCount
        }
    }

    /// The date of an album, when known for its current state.
    public func date(of album: ServerAlbum) -> Date? {
        if let date = album.newestDate { return date }
        guard let entry = dates[album.uid], entry.updatedAt == album.updatedAt, entry.photoCount == album.photoCount else { return nil }
        return entry.date
    }

    public mutating func setDate(_ date: Date?, for album: ServerAlbum) {
        dates[album.uid] = DateEntry(updatedAt: album.updatedAt, photoCount: album.photoCount, date: date)
    }

    /// Forgets the dates of albums that are no longer on the server.
    public mutating func dropMissing() {
        let uids = Set(albums.map(\.uid))
        dates = dates.filter { uids.contains($0.key) }
    }

    /// Whether `album` matches what was typed: every word of it, anywhere in the title, ignoring
    /// case and accents.
    public static func matches(_ album: ServerAlbum, search: String) -> Bool {
        matches(album, words: searchWords(search))
    }

    /// The words typed, folded once for every album they are looked for in.
    private static func searchWords(_ search: String) -> [String] {
        search.split(whereSeparator: { $0.isWhitespace }).map { fold(String($0)) }
    }

    private static func matches(_ album: ServerAlbum, words: [String]) -> Bool {
        guard !words.isEmpty else { return true }
        let title = fold(album.title)
        return words.allSatisfy { title.contains($0) }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The albums to list: those matching `search`, in `order`.
    public func listed(search: String, order: Order) -> [ServerAlbum] {
        let words = Self.searchWords(search)
        let found = albums.filter { Self.matches($0, words: words) }
        switch order {
        case .name:
            return found.sorted { byName($0, $1) }
        case .date:
            return found.sorted { a, b in
                switch (date(of: a), date(of: b)) {
                case let (x?, y?) where x != y: return x > y
                case (.some, nil): return true
                case (nil, .some): return false
                default: return byName(a, b)
                }
            }
        }
    }

    private func byName(_ a: ServerAlbum, _ b: ServerAlbum) -> Bool {
        let order = a.title.compare(b.title, options: [.caseInsensitive, .diacriticInsensitive, .numeric])
        return order == .orderedSame ? a.uid < b.uid : order == .orderedAscending
    }
}

/// The photos of an album grouped by the day they were taken, in the order asked for; undated
/// photos in a group of their own at the end.
public struct ServerDayGroup: Equatable, Sendable, Identifiable {
    /// nil: photos without a date.
    public var day: Date?
    public var photos: [ServerPhoto]
    public var id: String { day.map { String(Int($0.timeIntervalSince1970)) } ?? "undated" }

    public static func grouped(_ photos: [ServerPhoto], order: PhotoServerOrder) -> [ServerDayGroup] {
        // Only the dates are sorted, with the places of the photos: moving the photos themselves
        // was slow with tens of thousands (this runs on the main thread, at every page read).
        var dated: [(date: Date, index: Int)] = []
        dated.reserveCapacity(photos.count)
        for index in photos.indices {
            if let date = photos[index].takenDate { dated.append((date, index)) }
        }
        dated.sort { a, b in
            if a.date == b.date { return photos[a.index].uid < photos[b.index].uid }
            return order == .oldest ? a.date < b.date : a.date > b.date
        }
        var groups: [ServerDayGroup] = []
        for (date, index) in dated {
            // The dates are read as UTC (`ServerDates`): a day starts at a multiple of 86400 seconds.
            let day = Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 86400).rounded(.down) * 86400)
            if groups.last?.day == day { groups[groups.count - 1].photos.append(photos[index]) } else { groups.append(ServerDayGroup(day: day, photos: [photos[index]])) }
        }
        let undated = photos.filter { $0.takenDate == nil }
        if !undated.isEmpty { groups.append(ServerDayGroup(day: nil, photos: undated)) }
        return groups
    }
}
