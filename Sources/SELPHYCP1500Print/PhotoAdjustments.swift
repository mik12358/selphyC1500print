import Foundation
import Observation
import SELPHYColorCore

/// The adjustments of one photo (2.3), applied to it before the printer conversion (see
/// `selphy_adjust.c`). Whole numbers only: what is saved, compared and shown is exactly the same.
struct PhotoAdjustments: Hashable, Sendable {
    enum Control: String, CaseIterable, Identifiable, Sendable {
        case exposure, contrast, highlights, midtones, shadows, temperature, tint, vibrance

        var id: String { rawValue }

        static let tones: [Control] = [.exposure, .contrast, .highlights, .midtones, .shadows]
        static let colours: [Control] = [.temperature, .tint, .vibrance]

        /// The farthest value on each side; the exposure counts tenths of EV.
        var limit: Int { self == .exposure ? Int(SELPHY_ADJUST_EXPOSURE_MAX) : Int(SELPHY_ADJUST_MAX) }
    }

    static let none = PhotoAdjustments()

    /// Only the controls moved from 0.
    private var values: [Control: Int] = [:]

    init(_ values: [Control: Int] = [:]) {
        for (control, value) in values { self[control] = value }
    }

    /// 0 when untouched; a value out of range is brought back to the nearest end.
    subscript(control: Control) -> Int {
        get { values[control] ?? 0 }
        set {
            let value = min(control.limit, max(-control.limit, newValue))
            values[control] = value == 0 ? nil : value
        }
    }

    var isNone: Bool { values.isEmpty }

    /// For the caches kept by text keys: the same adjustments give the same text.
    var key: String { Control.allCases.map { String(self[$0]) }.joined(separator: ",") }

    var coreValue: selphy_adjustments {
        func value(_ control: Control) -> Int32 { Int32(self[control]) }
        return selphy_adjustments(exposure: value(.exposure), contrast: value(.contrast), highlights: value(.highlights),
                                  midtones: value(.midtones), shadows: value(.shadows), temperature: value(.temperature),
                                  tint: value(.tint), vibrance: value(.vibrance))
    }
}

/// Written as a dictionary of the controls moved. Anything unknown, or that cannot be read, is left out: it must never
/// cost the list of photos it is saved with.
extension PhotoAdjustments: Codable {
    private struct Name: CodingKey {
        var stringValue: String
        var intValue: Int? { nil }
        init(stringValue: String) { self.stringValue = stringValue }
        init?(intValue: Int) { nil }
    }

    init(from decoder: Decoder) throws {
        self.init()
        guard let container = try? decoder.container(keyedBy: Name.self) else { return }
        for control in Control.allCases {
            if let value = try? container.decode(Int.self, forKey: Name(stringValue: control.rawValue)) { self[control] = value }
        }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: Name.self)
        for control in Control.allCases where self[control] != 0 {
            try container.encode(self[control], forKey: Name(stringValue: control.rawValue))
        }
    }
}

/// How the value of a control is written and read back in its field.
extension PhotoAdjustments.Control {
    /// "+0.3", "-25", "0": the exposure in EV, the others in steps.
    func text(_ value: Int, decimalSeparator: String) -> String {
        let sign = value > 0 ? "+" : value < 0 ? "\u{2212}" : ""
        let size = abs(value)
        return sign + (self == .exposure ? "\(size / 10)\(decimalSeparator)\(size % 10)" : "\(size)")
    }

    /// The value typed, with a point or a comma and any minus sign (nil: not a number).
    func value(from text: String) -> Int? {
        var plain = text.uppercased().replacingOccurrences(of: "EV", with: "").filter { !$0.isWhitespace }
        plain = plain.replacingOccurrences(of: ",", with: ".")
        for minus in ["\u{2212}", "\u{2013}"] { plain = plain.replacingOccurrences(of: minus, with: "-") }
        if plain.hasPrefix("+") { plain.removeFirst() }
        guard let number = Double(plain), number.isFinite else { return nil }
        let steps = (self == .exposure ? number * 10 : number).rounded()
        return Int(min(Double(limit), max(-Double(limit), steps)))
    }

    /// Whether `value` is what `text`, being typed, stands for (`before`: the value it leaves when it is not a number).
    func isTyped(_ text: String, value: Int, before: Int) -> Bool { (self.value(from: text) ?? before) == value }
}

/// The adjustments of the photos of the list. The values and the set of the photos that have some are observed
/// apart: while a slider moves, only the panel and the preview draw again, not the whole window.
@MainActor
@Observable
final class PhotoEdits {
    static let shared = PhotoEdits()

    private var values: [URL: PhotoAdjustments] = [:]
    /// The photos with adjustments, for the list.
    private(set) var adjusted: Set<URL> = []
    /// What *Copy* took, for *Paste*.
    private(set) var copied: PhotoAdjustments?

    func adjustments(of photo: URL?) -> PhotoAdjustments { photo.flatMap { values[$0] } ?? PhotoAdjustments.none }

    func set(_ adjustments: PhotoAdjustments, for photo: URL) {
        guard self.adjustments(of: photo) != adjustments else { return }
        values[photo] = adjustments.isNone ? nil : adjustments
        if adjustments.isNone {
            adjusted.remove(photo)
        } else if !adjusted.contains(photo) {
            adjusted.insert(photo)
        }
    }

    func set(_ value: Int, of control: PhotoAdjustments.Control, for photo: URL) {
        var adjustments = self.adjustments(of: photo)
        adjustments[control] = value
        set(adjustments, for: photo)
    }

    func copy(from photo: URL) { copied = adjustments(of: photo) }

    /// How many of `photos` have adjustments of their own that *Apply to all* would replace.
    func replaced(applying photo: URL, to photos: [URL]) -> Int {
        let new = adjustments(of: photo)
        return photos.filter { $0 != photo && !adjustments(of: $0).isNone && adjustments(of: $0) != new }.count
    }

    func apply(from photo: URL, to photos: [URL]) {
        let new = adjustments(of: photo)
        for other in photos { set(new, for: other) }
    }

    /// The adjustments of the photos of each sheet added to the queue, as it holds them (since the app was opened).
    private var queued: [UUID: [URL: PhotoAdjustments]] = [:]

    func noteQueued(_ sheet: UUID, _ adjustments: [URL: PhotoAdjustments]) { queued[sheet] = adjustments }

    /// Whether a photo of a sheet of the queue was adjusted again after it was added.
    func changed(sinceQueued sheet: UUID) -> Bool {
        queued[sheet]?.contains { adjustments(of: $0.key) != $0.value } ?? false
    }

    /// The last test sheet made of each photo.
    private var testSheets: [URL: TestSheet] = [:]

    func testSheet(of photo: URL) -> TestSheet? { testSheets[photo] }

    func setTestSheet(_ sheet: TestSheet?, for photo: URL) { testSheets[photo] = sheet }

    /// The photo leaves the list: put back later, it starts untouched.
    func clear(_ photo: URL) {
        set(.none, for: photo)
        if testSheets[photo] != nil { testSheets[photo] = nil }
        for sheet in queued.keys where queued[sheet]?[photo] != nil { queued[sheet]?[photo] = nil }
    }

    func clearAll() {
        queued.removeAll()
        testSheets.removeAll()
        guard !values.isEmpty else { return }
        values.removeAll()
        adjusted.removeAll()
    }

    /// Those of these photos that have some.
    func all(of photos: [URL]) -> [URL: PhotoAdjustments] {
        Dictionary(photos.compactMap { photo in values[photo].map { (photo, $0) } }, uniquingKeysWith: { first, _ in first })
    }
}
