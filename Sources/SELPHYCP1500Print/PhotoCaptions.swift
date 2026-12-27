import Foundation
import ImageIO
import Observation

/// The texts written around each photo by the captions and frames (1.2): the caption and the
/// place typed for it in this session, and the date it was taken, read from its metadata.
@MainActor
@Observable
final class PhotoCaptions {
    static let shared = PhotoCaptions()

    private var captions: [URL: String] = [:]
    private var places: [URL: String] = [:]
    /// Dates read once per photo (nil inside: the photo has none). Observed: the views that show
    /// texts draw again once `loadDates` has read them in the background.
    private var dates: [URL: Date?] = [:]

    func caption(for photo: URL) -> String { captions[photo] ?? "" }
    func place(for photo: URL) -> String { places[photo] ?? "" }

    func setCaption(_ text: String, for photo: URL) { captions[photo] = text }
    func setPlace(_ text: String, for photo: URL) { places[photo] = text }

    func date(for photo: URL) -> Date? {
        if let known = dates[photo] { return known }
        let date = PhotoMetadata.dateTaken(photo)
        dates[photo] = date
        return date
    }

    /// The texts the photo server (PhotoPrism or Immich) knows of a photo added from it: its caption and place are
    /// written only where nothing was typed, and stay editable; its date replaces the one of the
    /// file (the server's may have been corrected there).
    func prefill(_ photo: URL, caption: String?, place: String?, date: Date?) {
        if let caption, !caption.isEmpty, (captions[photo] ?? "").isEmpty { captions[photo] = caption }
        if let place, !place.isEmpty, (places[photo] ?? "").isEmpty { places[photo] = place }
        if let date { dates[photo] = .some(date) }
    }

    /// The date of a photo if it has been read already (nil: not read yet), without opening its
    /// file: for the views, which ask `loadDates` to read it.
    func knownDate(for photo: URL) -> Date?? { dates[photo] }

    /// Reads, off the main thread, the dates of the photos not read yet (before a view that shows
    /// the texts of many photos at once).
    func loadDates(for photos: [URL]) async {
        let missing = Array(Set(photos.filter { dates[$0] == nil }))
        guard !missing.isEmpty else { return }
        let found = await Task.detached(priority: .utility) { missing.map { ($0, PhotoMetadata.dateTaken($0)) } }.value
        for (photo, date) in found where dates[photo] == nil { dates[photo] = .some(date) }
    }

    /// The texts of an original photo (nil: an empty place).
    func texts(for photo: URL?) -> SheetTexts {
        guard let photo else { return SheetTexts() }
        return SheetTexts(caption: caption(for: photo), date: date(for: photo), place: place(for: photo))
    }

    /// The texts as far as they are known, without reading a date on the main thread (no date until
    /// `loadDates` has read it): what the views draw.
    func shownTexts(for photo: URL?) -> SheetTexts {
        guard let photo else { return SheetTexts() }
        return SheetTexts(caption: caption(for: photo), date: knownDate(for: photo) ?? nil, place: place(for: photo))
    }
}

/// The frames chosen for single photos (1.2): a frame dragged onto a photo of the sheet replaces,
/// for that photo, the frame of all the others (`AppSettings.sheetStyle`). Kept while the app
/// is open, like the captions.
@MainActor
@Observable
final class PhotoFrames {
    static let shared = PhotoFrames()

    private var own: [URL: SheetStyle] = [:]

    /// The photo's own frame, if it has one.
    func ownStyle(for photo: URL?) -> SheetStyle? { photo.flatMap { own[$0] } }

    /// The frame a photo prints with: its own, or the one of all photos.
    func style(for photo: URL?, default common: SheetStyle) -> SheetStyle { ownStyle(for: photo) ?? common }

    /// Gives a photo a frame of its own; the frame of all photos takes the photo back to it.
    func set(_ style: SheetStyle, for photo: URL, common: SheetStyle) {
        own[photo] = style == common ? nil : style
    }

    func clear(_ photo: URL) { own[photo] = nil }

    /// Every photo back to the frame of all photos.
    func clearAll() { own.removeAll() }

    var hasOwnFrames: Bool { !own.isEmpty }
}

enum PhotoMetadata {
    /// When the photo was taken (from the file's primary image, as the photo itself is read):
    /// Exif DateTimeOriginal, else DateTimeDigitized, else the TIFF date.
    nonisolated static func dateTaken(_ url: URL) -> Date? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, PhotoFiles.primaryIndex(source), nil) as? [CFString: Any]
        else { return nil }
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        let candidates = [exif?[kCGImagePropertyExifDateTimeOriginal], exif?[kCGImagePropertyExifDateTimeDigitized],
                          tiff?[kCGImagePropertyTIFFDateTime]]
        for case let text as String in candidates {
            if let date = parse(text) { return date }
        }
        return nil
    }

    /// "2024:04:14 10:32:05", the Exif form (the time is the camera's local time).
    nonisolated static func parse(_ text: String, in zone: TimeZone = .current) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy:MM:dd HH:mm:ss"
        let text = text.trimmingCharacters(in: .whitespaces)
        if let date = formatter.date(from: text) { return date }
        // An hour that does not exist here, because the clocks went forward (the camera was not set, or
        // was abroad): still a good date, taken as the same time after the change.
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        guard let date = formatter.date(from: text) else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        calendar.timeZone = zone
        return calendar.date(from: parts)
    }
}
