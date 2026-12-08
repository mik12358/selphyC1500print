import Foundation

/// The Farbenwerk ICC profile of the SELPHY CP1500, shipped inside the app with Farbenwerk's
/// written permission (2026-12-08): only this version, credited as below, and only while the app
/// is free and not offered commercially.
enum BuiltInProfile {
    static let fileName = "ICC-Profile165-CP1500c.icc"

    /// The credit Farbenwerk asked for, word for word (not translated).
    static let credit = "ICC profile provided by https://www.farbenwerk.com"

    static let website = URL(string: "https://www.farbenwerk.com")!

    /// The profile in the app's resources; nil outside the app bundle (tests, `swift run`).
    static var url: URL? {
        Bundle.main.url(forResource: "ICC-Profile165-CP1500c", withExtension: "icc")
    }
}
