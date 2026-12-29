import XCTest
@testable import SELPHYCP1500Print

@MainActor
final class LocalizationTests: XCTestCase {
    override func tearDown() {
        Localizer.shared.language = .english
        super.tearDown()
    }

    /// Figures and dates follow the language of the app, not that of the Mac, like the texts beside them.
    func testFiguresAndDatesFollowTheLanguage() {
        let date = Date(timeIntervalSince1970: 1_798_000_000)   // December 2026
        for (language, figure, month) in [(AppLanguage.english, "4.5", "December"), (.italian, "4,5", "dicembre"), (.german, "4,5", "Dezember"),
                                          (.french, "4,5", "décembre"), (.spanish, "4,5", "diciembre")] {
            Localizer.shared.language = language
            XCTAssertEqual(localized("%.1f", 4.5), figure)
            XCTAssertEqual(trf("%@ mm", localized("%.1f", 4.5)), "\(figure) mm")
            XCTAssertTrue(date.localized(date: .long, time: .omitted).contains(month), language.rawValue)
        }
        XCTAssertEqual(twoDecimals(nil), "–")
        XCTAssertEqual(twoDecimals(1), "1,00")
    }

    private var sourcesDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Sources/SELPHYCP1500Print")
    }

    /// Every text passed to tr/trf/trn in the sources.
    private func keysUsedInSources() throws -> Set<String> {
        let files = try FileManager.default.contentsOfDirectory(at: sourcesDirectory, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "swift" && !$0.lastPathComponent.hasSuffix("Strings.swift") }
        let literal = #""((?:[^"\\]|\\.)*)""#
        let patterns = [#"\btr\("#, #"\btrf\("#, #"\bone: "#, #"\bother: "#].map { try! NSRegularExpression(pattern: $0 + literal) }
        var keys = Set<String>()
        for file in files {
            let text = try String(contentsOf: file, encoding: .utf8)
            let range = NSRange(text.startIndex..., in: text)
            for regex in patterns {
                for match in regex.matches(in: text, range: range) {
                    keys.insert(String(text[Range(match.range(at: 1), in: text)!]))
                }
            }
        }
        return keys
    }

    private let placeholderPattern = try! NSRegularExpression(pattern: #"%(?:\+?\.\d+)?[@dfs]|%%"#)

    private func placeholders(_ text: String) -> [String] {
        let regex = placeholderPattern
        return regex.matches(in: text, range: NSRange(text.startIndex..., in: text)).map {
            String(text[Range($0.range, in: text)!])
        }
    }

    /// Every language: every text of the sources translated, no entry left over, the same
    /// placeholders in the same order.
    func testEveryLanguageTranslatesEveryTextWithTheSamePlaceholders() throws {
        let keys = try keysUsedInSources()
        XCTAssertGreaterThan(keys.count, 80, "the scan should find the interface texts")
        let wanted = Dictionary(uniqueKeysWithValues: keys.map { ($0, placeholders($0)) })
        for language in AppLanguage.allCases where language != .english {
            let table = try XCTUnwrap(language.table, language.nativeName)
            let missing = keys.filter { table[$0] == nil }.sorted()
            XCTAssertTrue(missing.isEmpty, "\(language): missing translations: \(missing)")
            let dead = table.keys.filter { !keys.contains($0) }.sorted()
            XCTAssertTrue(dead.isEmpty, "\(language): entries not used by the code: \(dead)")
            for (english, translated) in table where wanted[english] != nil {
                XCTAssertEqual(wanted[english], placeholders(translated), "\(language): placeholders differ: \(english)")
                XCTAssertFalse(translated.isEmpty)
            }
        }
        XCTAssertNil(AppLanguage.english.table)
    }

    /// The languages the app declares to macOS (file dialogs, menus) are those of the picker.
    func testTheInfoPlistDeclaresEveryLanguage() throws {
        let plist = sourcesDirectory.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Packaging/Info.plist")
        let info = try XCTUnwrap(NSDictionary(contentsOf: plist))
        XCTAssertEqual(info["CFBundleLocalizations"] as? [String], AppLanguage.allCases.map(\.rawValue))
    }

    func testEnglishIsTheDefaultAndItalianCanBeSelected() throws {
        let suite = "selphy-l10n-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.language, .english)
        XCTAssertEqual(tr("Cancel"), "Cancel")
        XCTAssertEqual(RenderingIntent.perceptual.title, "Perceptual")

        settings.language = .italian
        XCTAssertEqual(tr("Cancel"), "Annulla")
        XCTAssertEqual(RenderingIntent.perceptual.title, "Percettivo")
        XCTAssertEqual(OutputFormat.png.title, "PNG (senza perdita)")

        // The choice survives a restart.
        Localizer.shared.language = .english
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.language, .italian)
        XCTAssertEqual(Localizer.shared.language, .italian)
    }

    func testFormattingPluralsAndFallback() {
        Localizer.shared.language = .english
        XCTAssertEqual(trn(1, one: "1 photo", other: "%d photos"), "1 photo")
        XCTAssertEqual(trn(3, one: "1 photo", other: "%d photos"), "3 photos")
        XCTAssertEqual(trf("Black-and-white photo: predicted residual tint in reproducible tones C* %.1f (0 = neutral).", 1.24),
                       "Black-and-white photo: predicted residual tint in reproducible tones C* 1.2 (0 = neutral).")

        Localizer.shared.language = .italian
        XCTAssertEqual(trn(3, one: "1 photo", other: "%d photos"), "3 foto")
        XCTAssertEqual(trn(1, one: "1 photo", other: "%d photos"), "1 foto")
        XCTAssertTrue(trf("Black-and-white photo: predicted residual tint in reproducible tones C* %.1f (0 = neutral).", 1.3).contains("1,3"),
                      "Italian uses the decimal comma")
        XCTAssertEqual(tr("Text that is not translated"), "Text that is not translated", "unknown keys fall back to English")
    }

    func testErrorMessagesFollowTheLanguage() {
        Localizer.shared.language = .english
        let english = ColorCorrectionService.CorrectionError.cancelled.errorDescription
        Localizer.shared.language = .italian
        let italian = ColorCorrectionService.CorrectionError.cancelled.errorDescription
        XCTAssertEqual(english, "Conversion cancelled.")
        XCTAssertEqual(italian, "Conversione annullata.")
    }
}
