import CoreGraphics
import Foundation

/// *Image placement* for one photo per sheet: whole, filling the paper, or whole with a white margin
/// all around (owner's choice, 2026-12-27).
enum PhotoPlacement: String, CaseIterable, Identifiable, Sendable {
    case fit, fill, margin

    var id: String { rawValue }

    var title: String {
        switch self {
        case .fit: PrintFit.fit.title
        case .fill: PrintFit.fill.title
        case .margin: tr("White margin around the photo")
        }
    }
}

/// The white margin of an exhibition print, in printer dots from the edge of the paper: the same on
/// every side, or taller below the photo as mounts have it.
///
/// It is the least white there is: the photo keeps its proportions and is printed whole, so where its
/// shape differs from the paper's two sides are wider. Below means below the photo as it is looked at:
/// a landscape photo, turned to lie on the sheet, has the taller margin on the sheet's right side.
struct PhotoMargin: Equatable, Sendable {
    var width: Int
    var extraBelow: Int

    static let widthRange: ClosedRange<Double> = 2...30
    static let extraRange: ClosedRange<Double> = 0...20
    static let standardWidth = 10.0

    init(width: Int, extraBelow: Int = 0) {
        self.width = width
        self.extraBelow = extraBelow
    }

    /// From millimetres, kept within the ranges, on whole dots.
    init(millimetres: Double, extraBelow: Double) {
        func dots(_ mm: Double, _ range: ClosedRange<Double>) -> Int {
            Int((min(max(mm, range.lowerBound), range.upperBound) * Double(PrintRaster.dpi) / 25.4).rounded())
        }
        self.init(width: dots(millimetres, Self.widthRange), extraBelow: dots(extraBelow, Self.extraRange))
    }

    /// The part of the printable `area` left to the photo, from the area's own corner. The white the
    /// printer leaves around the area counts as part of the margin.
    func window(in area: PrintRaster.PixelRect, turned: Bool) -> PrintRaster.PixelRect {
        let border = SheetPaper.border(around: area)
        let left = max(0, width - border.x), top = max(0, width - border.y)
        let right = max(0, width + (turned ? extraBelow : 0) - border.x)
        let bottom = max(0, width + (turned ? 0 : extraBelow) - border.y)
        return PrintRaster.PixelRect(x: left, y: top, width: max(1, area.width - left - right), height: max(1, area.height - top - bottom))
    }

    /// The photo's size on the paper and the white around it, in millimetres, as the photo is looked at.
    struct Result: Equatable {
        var width: Double, height: Double
        var sides: Double, above: Double, below: Double
    }

    func result(photo: CGSize, on area: PrintRaster.PixelRect) -> Result {
        let placed = PrintRaster.placement(width: max(1, Int(photo.width.rounded())), height: max(1, Int(photo.height.rounded())),
                                           area: area, fit: .fit, margin: self)
        let border = SheetPaper.border(around: area), rect = placed.rect
        let left = rect.x + border.x, right = area.width - rect.x - rect.width + border.x
        let top = rect.y + border.y, bottom = area.height - rect.y - rect.height + border.y
        func mm(_ dots: Int) -> Double { Double(dots) * 25.4 / Double(PrintRaster.dpi) }
        // Turned: the top of the photo is at the sheet's left, its bottom at the right.
        return placed.turned
            ? Result(width: mm(rect.height), height: mm(rect.width), sides: mm(top + bottom) / 2, above: mm(left), below: mm(right))
            : Result(width: mm(rect.width), height: mm(rect.height), sides: mm(left + right) / 2, above: mm(top), below: mm(bottom))
    }
}
