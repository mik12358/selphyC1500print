import Foundation

/// The five test pictures that come with the app, one per role of the physical test (sources and
/// licences in Packaging/TestPhotos/CREDITS.md):
/// - a portrait among leaves (light skin and greens; Adobe RGB, 667 x 1000, portrait orientation);
/// - a portrait with flowers (deep skin, saturated reds), a Tuscan landscape (sky from storm grey
///   to blue, cloud highlights, wheat) and a market stall (reds and oranges beyond the printer's
///   gamut): free photographs prepared by `scripts/make-test-photos.py`, sRGB, 1800 x 1200;
/// - a pattern rendered by `scripts/make-pattern-chart.py` (hue ramps, skin and sky gradients,
///   neutral ramp and wedge, shadow and highlight steps, ColorChecker), 16-bit linear ProPhoto.
enum BuiltInTestPhotos {
    static func fileName(for role: PhotoRole) -> String {
        switch role {
        case .portraitLeaves: "portrait-leaves.png"
        case .portraitFlowers: "portrait-flowers.png"
        case .landscape: "landscape.png"
        case .market: "market.png"
        case .pattern: "pattern.png"
        // Retired with 0.0.12: no longer shipped.
        case .portrait: "portrait-skin-tones.png"
        case .foliageSky: "foliage-sky.png"
        case .lowKey: "low-key.png"
        case .blackAndWhite: "black-and-white.png"
        }
    }

    /// `Contents/Resources/TestPhotos` in the app; in a build from the sources (`swift run`,
    /// tests) the `Packaging/TestPhotos` folder of the repository.
    static var folder: URL? {
        if let bundled = Bundle.main.resourceURL?.appendingPathComponent("TestPhotos", isDirectory: true),
           FileManager.default.fileExists(atPath: bundled.appendingPathComponent(fileName(for: .pattern)).path) {
            return bundled
        }
        let sources = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Packaging/TestPhotos", isDirectory: true)
        return FileManager.default.fileExists(atPath: sources.appendingPathComponent(fileName(for: .pattern)).path) ? sources : nil
    }

    static func url(for role: PhotoRole) -> URL? {
        folder.map { $0.appendingPathComponent(fileName(for: role)) }
    }

    static var available: Bool { PhotoRole.allCases.allSatisfy { role in url(for: role).map { FileManager.default.fileExists(atPath: $0.path) } ?? false } }
}
