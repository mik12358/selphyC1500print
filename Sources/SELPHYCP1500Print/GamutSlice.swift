import CoreGraphics
import Foundation
import SELPHYColorCore
import SwiftUI

/// Lab points on the surface of a gamut — the faces of the RGB cube through a profile — from which
/// the a*-b* outline and the lightness-chroma slices are drawn.
struct GamutSurface: Sendable {
    /// L*, a*, b* per point (D50).
    let labs: [Float]
    var count: Int { labs.count / 3 }

    init(labs: [Float]) { self.labs = labs }

    /// Points per edge of the cube faces: about 10 000 points, enough for a slice every few degrees.
    static let steps = 41

    /// The faces of the cube, and its twelve edges much more densely: the most saturated colours
    /// lie on the edges, where a small step of RGB moves the hue by several degrees.
    static func samples() -> [UInt16] {
        GamutOutline.cubeSurface(steps: steps) + GamutOutline.cubeEdges(steps: 513)
    }

    /// The sRGB gamut (D50, relative colorimetric).
    static let sRGB: GamutSurface = {
        var rgb = samples()
        var lab = [Double](repeating: 0, count: rgb.count)
        _ = selphy_source_to_lab(nil, 0, &rgb, &lab, rgb.count / 3)
        return GamutSurface(labs: lab.map { Float($0) })
    }()

    /// The printer's gamut from the profile's A2B model (paper-relative).
    static func printer(icc: Data) -> GamutSurface? {
        var rgb = samples()
        var lab = [Double](repeating: 0, count: rgb.count)
        let status = icc.withUnsafeBytes {
            selphy_printer_predict_lab($0.bindMemory(to: UInt8.self).baseAddress, icc.count, SELPHY_INTENT_RELATIVE_COLORIMETRIC,
                                       &rgb, &lab, rgb.count / 3)
        }
        guard status == SELPHY_OK else { return nil }
        return GamutSurface(labs: lab.map { Float($0) })
    }

    var outline: GamutOutline {
        GamutOutline(labs: stride(from: 0, to: labs.count, by: 3).map { [Double(labs[$0]), Double(labs[$0 + 1]), Double(labs[$0 + 2])] })
    }
}

/// Distance between two hue angles, in degrees (0 ... 180).
func hueDistance(_ a: Double, _ b: Double) -> Double {
    abs((a - b + 540).truncatingRemainder(dividingBy: 360) - 180)
}

/// A point of the lightness-chroma plane.
struct LightnessChroma: Equatable, Sendable {
    var l: Double
    var c: Double
}

/// The boundary of a gamut in the lightness-chroma plane at one hue: for each band of lightness,
/// the most saturated surface point of that hue; chroma 0 at the darkest and lightest points.
struct HueSlice: Equatable, Sendable {
    let hue: Double
    /// From the darkest to the lightest point.
    let boundary: [LightnessChroma]

    static let lightnessStep = 2.5

    init(boundary: [LightnessChroma], hue: Double) {
        self.boundary = boundary
        self.hue = hue
    }

    /// `window`: half-width, in degrees of hue, of the surface points used.
    init(surface: GamutSurface, hue: Double, window: Double = 3) {
        let bins = Int(100 / Self.lightnessStep)
        var best = [LightnessChroma?](repeating: nil, count: bins)
        var darkest = Double.infinity, lightest = -Double.infinity
        let labs = surface.labs
        for i in 0..<surface.count {
            let l = Double(labs[3 * i]), a = Double(labs[3 * i + 1]), b = Double(labs[3 * i + 2])
            darkest = min(darkest, l)
            lightest = max(lightest, l)
            let c = (a * a + b * b).squareRoot()
            guard c > 1 else { continue }
            var h = atan2(b, a) * 180 / .pi
            if h < 0 { h += 360 }
            guard hueDistance(h, hue) <= window else { continue }
            let bin = max(0, min(bins - 1, Int(l / Self.lightnessStep)))
            if c > best[bin]?.c ?? -1 { best[bin] = LightnessChroma(l: l, c: c) }
        }
        guard darkest <= lightest else {
            self.init(boundary: [], hue: hue)
            return
        }
        self.init(boundary: [LightnessChroma(l: darkest, c: 0)] + best.compactMap { $0 } + [LightnessChroma(l: lightest, c: 0)], hue: hue)
    }

    var maximumChroma: Double { boundary.map(\.c).max() ?? 0 }

    /// The boundary's chroma at a lightness (linear between its points); nil outside its lightness range.
    func chroma(atLightness l: Double) -> Double? {
        guard let first = boundary.first, let last = boundary.last, l >= first.l, l <= last.l else { return nil }
        for (p, q) in zip(boundary, boundary.dropFirst()) where l >= p.l && l <= q.l {
            let t = q.l > p.l ? (l - p.l) / (q.l - p.l) : 0
            return p.c + t * (q.c - p.c)
        }
        return last.c
    }

    /// A colour of this hue lies outside: more saturated than the boundary at its lightness, or
    /// lighter or darker than any colour of the gamut.
    func isOutside(_ point: LightnessChroma, tolerance: Double = 1) -> Bool {
        guard let limit = chroma(atLightness: point.l) else { return true }
        return point.c > limit + tolerance
    }
}

/// What is selected in the gamut plots: a hue sector and, optionally, a region of lightness and
/// chroma inside it. Greys have no meaningful hue and are never selected.
struct GamutSelection: Equatable, Sendable {
    struct Region: Equatable, Sendable {
        var lightness: ClosedRange<Double>
        var chroma: ClosedRange<Double>
    }

    var hue: Double
    var halfWidth: Double = 6
    var region: Region?

    static let minimumChroma: Float = 4

    func contains(_ lab: Lab3) -> Bool {
        let c = lab.chroma
        guard c >= Self.minimumChroma, hueDistance(Double(lab.hue), hue) <= halfWidth else { return false }
        guard let region else { return true }
        return region.lightness.contains(Double(lab.l)) && region.chroma.contains(Double(c))
    }

    var summary: String {
        var text = trf("hue %.0f° ± %.0f°", hue, halfWidth)
        if let region {
            text += ", " + trf("lightness %.0f–%.0f, chroma %.0f–%.0f",
                               region.lightness.lowerBound, region.lightness.upperBound,
                               region.chroma.lowerBound, region.chroma.upperBound)
        }
        return text
    }
}

/// A colour of the photo in the slice, with where the print puts it.
struct SlicePoint: Equatable, Sendable {
    let intended: Lab3
    let corrected: Lab3
    let uncorrected: Lab3?
    let dull: Bool

    /// The colours of the selected hue sector (lightness and chroma region ignored), an even sample.
    static func sample(_ maps: PixelMaps, selection: GamutSelection, limit: Int = 2000) -> [SlicePoint] {
        var sector = GamutSelection(hue: selection.hue, halfWidth: selection.halfWidth)
        sector.region = nil
        var indices: [Int] = []
        for i in 0..<maps.count where sector.contains(maps.intended(at: i)) { indices.append(i) }
        let step = max(1, (indices.count + limit - 1) / limit)
        return stride(from: 0, to: indices.count, by: step).map { k in
            let i = indices[k]
            return SlicePoint(intended: maps.intended(at: i), corrected: maps.predicted(at: i), uncorrected: maps.uncorrected(at: i),
                              dull: maps.chromaLoss(at: i) > GamutPoint.dullLoss)
        }
    }
}

/// The selection shown on the photo: the pixels outside it are dimmed.
enum GamutSelectionMask {
    static let dimmed: Overlays.RGBA = (0, 0, 0, 175)

    static func make(_ maps: PixelMaps, selection: GamutSelection) -> (image: CGImage?, share: Double) {
        guard maps.count > 0 else { return (nil, 0) }
        var hits = 0
        let image = Overlays.image(width: maps.width, height: maps.height) { i in
            if selection.contains(maps.intended(at: i)) {
                hits += 1
                return (0, 0, 0, 0)
            }
            return dimmed
        }
        return (image, Double(hits) / Double(maps.count))
    }
}

/// The selection made in the Statistics window, shown on the main window's preview. Either window
/// can clear it.
@MainActor
@Observable
final class GamutHighlight {
    static let shared = GamutHighlight()

    struct Mask {
        let photo: URL
        let image: CGImage
        let share: Double
        let summary: String
    }

    var selection: GamutSelection?
    var mask: Mask?
    /// The Statistics window is on the screen, at its Gamut view. The main preview is dimmed only then: with nothing
    /// in sight to explain it, a dark photo looks like a fault.
    var isExplained = false

    /// The mask to draw on the main window's preview of `photo`, if any.
    func previewMask(for photo: URL?) -> Mask? {
        guard isExplained, let mask, mask.photo == photo else { return nil }
        return mask
    }

    func clear() {
        selection = nil
        mask = nil
    }
}

/// Where the arrows of the slice lead: the print with or without the correction.
enum PrintShift: String, CaseIterable, Identifiable {
    case off, corrected, uncorrected
    var id: String { rawValue }
    var title: String {
        switch self {
        case .off: tr("No arrows")
        case .corrected: tr("Print with correction")
        case .uncorrected: tr("Print without correction")
        }
    }
}

/// The lightness-chroma plane at the selected hue: the printer's and sRGB's boundaries, the photo's
/// colours of that hue and, optionally, an arrow from each sampled colour to where the print puts it.
/// Dragging selects a region of lightness and chroma; a click clears it.
struct HueSlicePlotView: View {
    let printer: HueSlice
    let sRGB: HueSlice
    let points: [SlicePoint]
    let shift: PrintShift
    let region: GamutSelection.Region?
    let onRegion: (GamutSelection.Region?) -> Void

    @State private var dragging: CGRect?

    static let arrowLimit = 120

    private var extent: Double {
        let largest = max(printer.maximumChroma, sRGB.maximumChroma, Double(points.map(\.intended.chroma).max() ?? 0))
        return max(50, (largest * 1.05 / 25).rounded(.up) * 25)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Canvas { context, size in draw(in: &context, size: size) }
                .aspectRatio(1, contentMode: .fit)
                .frame(maxWidth: 420)
                .background(Color(.sRGB, red: 0.5, green: 0.5, blue: 0.5, opacity: 1))
                .overlay {
                    GeometryReader { geometry in
                        Color.clear
                            .contentShape(Rectangle())
                            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                                dragging = CGRect(x: min(value.startLocation.x, value.location.x), y: min(value.startLocation.y, value.location.y),
                                                  width: abs(value.location.x - value.startLocation.x),
                                                  height: abs(value.location.y - value.startLocation.y))
                            }.onEnded { value in
                                defer { dragging = nil }
                                let moved = hypot(value.location.x - value.startLocation.x, value.location.y - value.startLocation.y)
                                guard moved > 4, let rect = dragging else { return onRegion(nil) }
                                onRegion(region(of: rect, in: geometry.size))
                            })
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .accessibilityElement()
                .accessibilityLabel(trf("Lightness and chroma at hue %.0f°", printer.hue))
            Text(trf("%.0f%% of the colours of this hue lie outside the printer's gamut at their own lightness.", outsideShare * 100))
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private var outsideShare: Double {
        guard !points.isEmpty else { return 0 }
        let outside = points.filter { printer.isOutside(LightnessChroma(l: Double($0.intended.l), c: Double($0.intended.chroma))) }
        return Double(outside.count) / Double(points.count)
    }

    private struct Frame {
        let size: CGSize
        let extent: Double
        let margin: CGFloat = 22
        var width: CGFloat { size.width - margin - 6 }
        var height: CGFloat { size.height - margin - 6 }
        func point(l: Double, c: Double) -> CGPoint {
            CGPoint(x: margin + CGFloat(c / extent) * width, y: 6 + CGFloat(1 - l / 100) * height)
        }
        func values(_ p: CGPoint) -> LightnessChroma {
            LightnessChroma(l: max(0, min(100, (1 - Double((p.y - 6) / height)) * 100)),
                            c: max(0, min(extent, Double((p.x - margin) / width) * extent)))
        }
    }

    private func region(of rect: CGRect, in size: CGSize) -> GamutSelection.Region {
        let frame = Frame(size: size, extent: extent)
        let a = frame.values(CGPoint(x: rect.minX, y: rect.maxY)), b = frame.values(CGPoint(x: rect.maxX, y: rect.minY))
        return GamutSelection.Region(lightness: min(a.l, b.l)...max(a.l, b.l), chroma: min(a.c, b.c)...max(a.c, b.c))
    }

    private static let labSpace = CGColorSpace(labWhitePoint: [0.9642, 1.0, 0.8249], blackPoint: [0, 0, 0], range: [-128, 127, -128, 127])

    private func draw(in context: inout GraphicsContext, size: CGSize) {
        let frame = Frame(size: size, extent: extent)
        // Grid every 25 of chroma and lightness, with their values.
        var grid = Path()
        for c in stride(from: 0.0, through: extent, by: 25) {
            grid.move(to: frame.point(l: 0, c: c)); grid.addLine(to: frame.point(l: 100, c: c))
            context.draw(Text(verbatim: "\(Int(c))").font(.system(size: 8)).foregroundColor(.white.opacity(0.7)),
                         at: CGPoint(x: frame.point(l: 0, c: c).x, y: size.height - 8))
        }
        for l in stride(from: 0.0, through: 100, by: 25) {
            grid.move(to: frame.point(l: l, c: 0)); grid.addLine(to: frame.point(l: l, c: extent))
            context.draw(Text(verbatim: "\(Int(l))").font(.system(size: 8)).foregroundColor(.white.opacity(0.7)),
                         at: CGPoint(x: 10, y: frame.point(l: l, c: 0).y))
        }
        context.stroke(grid, with: .color(.white.opacity(0.15)), lineWidth: 0.5)
        context.draw(Text(verbatim: "C*").font(.system(size: 9)).foregroundColor(.white.opacity(0.8)), at: CGPoint(x: size.width - 14, y: size.height - 18))
        context.draw(Text(verbatim: "L*").font(.system(size: 9)).foregroundColor(.white.opacity(0.8)), at: CGPoint(x: frame.margin + 10, y: 12))

        func outline(_ slice: HueSlice) -> Path {
            var path = Path()
            guard let first = slice.boundary.first else { return path }
            path.move(to: frame.point(l: first.l, c: 0))
            for p in slice.boundary { path.addLine(to: frame.point(l: p.l, c: min(p.c, extent))) }
            path.closeSubpath()
            return path
        }
        context.fill(outline(printer), with: .color(.white.opacity(0.07)))

        // The photo's colours, each in its own colour.
        for p in points {
            let q = frame.point(l: Double(p.intended.l), c: Double(p.intended.chroma))
            let rect = CGRect(x: q.x - 2, y: q.y - 2, width: 4, height: 4)
            if let space = Self.labSpace,
               let colour = CGColor(colorSpace: space, components: [CGFloat(p.intended.l), CGFloat(p.intended.a), CGFloat(p.intended.b), 1]) {
                context.fill(Path(ellipseIn: rect), with: .color(Color(cgColor: colour)))
            }
            if p.dull { context.stroke(Path(ellipseIn: rect.insetBy(dx: -1, dy: -1)), with: .color(.white), lineWidth: 1) }
        }

        // Where the print puts a sample of them (lightness and chroma; a small change of hue is not shown).
        if shift != .off, !points.isEmpty {
            let step = max(1, (points.count + Self.arrowLimit - 1) / Self.arrowLimit)
            for p in stride(from: 0, to: points.count, by: step).map({ points[$0] }) {
                guard let target = shift == .corrected ? p.corrected : p.uncorrected else { continue }
                let from = frame.point(l: Double(p.intended.l), c: Double(p.intended.chroma))
                let to = frame.point(l: Double(target.l), c: Double(min(Double(target.chroma), extent)))
                let length = hypot(to.x - from.x, to.y - from.y)
                guard length > 1.5 else { continue }
                var line = Path()
                line.move(to: from); line.addLine(to: to)
                let angle = atan2(to.y - from.y, to.x - from.x)
                let head: CGFloat = min(5, length / 2)
                line.move(to: to)
                line.addLine(to: CGPoint(x: to.x - head * cos(angle - 0.45), y: to.y - head * sin(angle - 0.45)))
                line.move(to: to)
                line.addLine(to: CGPoint(x: to.x - head * cos(angle + 0.45), y: to.y - head * sin(angle + 0.45)))
                context.stroke(line, with: .color(.black.opacity(0.55)), lineWidth: 2)
                context.stroke(line, with: .color(.white.opacity(0.9)), lineWidth: 0.8)
            }
        }

        context.stroke(outline(sRGB), with: .color(.white.opacity(0.9)), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        context.stroke(outline(printer), with: .color(.black), lineWidth: 2.5)
        context.stroke(outline(printer), with: .color(.white), lineWidth: 1)

        // The region selected (or being dragged).
        let selected: CGRect? = dragging ?? region.map { r in
            let a = frame.point(l: r.lightness.upperBound, c: r.chroma.lowerBound)
            let b = frame.point(l: r.lightness.lowerBound, c: r.chroma.upperBound)
            return CGRect(x: a.x, y: a.y, width: b.x - a.x, height: b.y - a.y)
        }
        if let selected {
            context.fill(Path(selected), with: .color(.white.opacity(0.12)))
            context.stroke(Path(selected), with: .color(.black.opacity(0.8)), lineWidth: 2)
            context.stroke(Path(selected), with: .color(.white), lineWidth: 1)
        }
    }
}

/// The selection made in the Statistics window over the preview: the rest of the photo dimmed.
struct GamutMaskOverlay: View {
    let photo: URL?
    let aspect: CGFloat
    /// On the main window's preview, rather than in the Statistics window itself.
    var onPreview = false
    private let highlight = GamutHighlight.shared

    private var mask: GamutHighlight.Mask? {
        onPreview ? highlight.previewMask(for: photo) : highlight.mask.flatMap { $0.photo == photo ? $0 : nil }
    }

    var body: some View {
        Color.clear
            .aspectRatio(aspect, contentMode: .fit)
            .overlay {
                if let mask {
                    Image(decorative: mask.image, scale: 1)
                        .resizable()
                        .interpolation(.medium)
                }
            }
            .allowsHitTesting(false)
    }
}

/// Over the preview while a gamut selection is shown: what is highlighted, and a button to clear it.
struct GamutSelectionBadge: View {
    let photo: URL?
    private let highlight = GamutHighlight.shared

    var body: some View {
        if let mask = highlight.previewMask(for: photo) {
            HStack(spacing: 6) {
                Image(systemName: "scope").accessibilityHidden(true)
                Text(trf("Dimmed by the Statistics window to show %@: %.0f%% of the photo", mask.summary, mask.share * 100))
                    .font(.caption)
                    .lineLimit(1)
                Button {
                    highlight.clear()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tr("Clear the gamut selection"))
                .help(tr("Clear the gamut selection"))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .foregroundStyle(.white)
            .background(Capsule().fill(Color.black.opacity(0.7)))
            .padding(8)
        }
    }
}
