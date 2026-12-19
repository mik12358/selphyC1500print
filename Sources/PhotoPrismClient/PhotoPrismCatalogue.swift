import Foundation

/// The albums as the sidebar lists them: searched by name and sorted by date or name, locally
/// (all albums are read at once: a few hundred are a few hundred kilobytes). Manual albums have no
/// date of their own, so the date of an album is when its newest photo was taken, read once and
/// kept until the album changes (its UpdatedAt or number of photos).
public struct PhotoPrismCatalogue: Sendable, Equatable {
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

    public var albums: [PhotoPrismAlbum]
    /// By album UID.
    public var dates: [String: DateEntry]

    public init(albums: [PhotoPrismAlbum] = [], dates: [String: DateEntry] = [:]) {
        self.albums = albums
        self.dates = dates
    }

    /// The albums whose date must be read (new, or changed since it was read). Empty albums have none.
    public var albumsNeedingDates: [PhotoPrismAlbum] {
        albums.filter { album in
            guard album.photoCount > 0 else { return false }
            guard let entry = dates[album.uid] else { return true }
            return entry.updatedAt != album.updatedAt || entry.photoCount != album.photoCount
        }
    }

    /// The date of an album, when known for its current state.
    public func date(of album: PhotoPrismAlbum) -> Date? {
        guard let entry = dates[album.uid], entry.updatedAt == album.updatedAt, entry.photoCount == album.photoCount else { return nil }
        return entry.date
    }

    public mutating func setDate(_ date: Date?, for album: PhotoPrismAlbum) {
        dates[album.uid] = DateEntry(updatedAt: album.updatedAt, photoCount: album.photoCount, date: date)
    }

    /// Forgets the dates of albums that are no longer on the server.
    public mutating func dropMissing() {
        let uids = Set(albums.map(\.uid))
        dates = dates.filter { uids.contains($0.key) }
    }

    /// Whether `album` matches what was typed: every word of it, anywhere in the title, ignoring
    /// case and accents.
    public static func matches(_ album: PhotoPrismAlbum, search: String) -> Bool {
        matches(album, words: searchWords(search))
    }

    /// The words typed, folded once for every album they are looked for in.
    private static func searchWords(_ search: String) -> [String] {
        search.split(whereSeparator: { $0.isWhitespace }).map { fold(String($0)) }
    }

    private static func matches(_ album: PhotoPrismAlbum, words: [String]) -> Bool {
        guard !words.isEmpty else { return true }
        let title = fold(album.title)
        return words.allSatisfy { title.contains($0) }
    }

    private static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    }

    /// The albums to list: those matching `search`, in `order`.
    public func listed(search: String, order: Order) -> [PhotoPrismAlbum] {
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

    private func byName(_ a: PhotoPrismAlbum, _ b: PhotoPrismAlbum) -> Bool {
        let order = a.title.compare(b.title, options: [.caseInsensitive, .diacriticInsensitive, .numeric])
        return order == .orderedSame ? a.uid < b.uid : order == .orderedAscending
    }
}

/// The photos of an album grouped by the day they were taken, in the order asked for; undated
/// photos in a group of their own at the end.
public struct PhotoPrismDayGroup: Equatable, Sendable, Identifiable {
    /// nil: photos without a date.
    public var day: Date?
    public var photos: [PhotoPrismPhoto]
    public var id: String { day.map { String(Int($0.timeIntervalSince1970)) } ?? "undated" }

    public static func grouped(_ photos: [PhotoPrismPhoto], order: PhotoPrismPhotoOrder) -> [PhotoPrismDayGroup] {
        let calendar = PhotoPrismDates.calendar
        var dated: [(photo: PhotoPrismPhoto, date: Date)] = []
        for photo in photos {
            if let date = photo.takenDate { dated.append((photo, date)) }
        }
        dated.sort { a, b in
            if a.date == b.date { return a.photo.uid < b.photo.uid }
            return order == .oldest ? a.date < b.date : a.date > b.date
        }
        var groups: [PhotoPrismDayGroup] = []
        for (photo, date) in dated {
            let day = calendar.startOfDay(for: date)
            if groups.last?.day == day { groups[groups.count - 1].photos.append(photo) } else { groups.append(PhotoPrismDayGroup(day: day, photos: [photo])) }
        }
        let undated = photos.filter { $0.takenDate == nil }
        if !undated.isEmpty { groups.append(PhotoPrismDayGroup(day: nil, photos: undated)) }
        return groups
    }
}
