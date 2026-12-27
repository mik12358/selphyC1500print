import SwiftUI

/// The check of a print as a PDF to keep (A4): the sheet with its numbered areas, the result, the
/// colours expected and printed, and the settings of the print and of the scan.
@MainActor
struct ScanReport {
    let record: PrintRecord
    let check: ScanCheck
    let measurement: ScanCheck.Measurement
    var compared: ScanCheckModel.Earlier?
    var change: ScanCheck.Change?

    static let page = CGSize(width: 595, height: 842)
    static let margin: CGFloat = 40
    /// The rows of one of the two columns of a page of colours.
    static let rows = 18

    var fileName: String {
        let title = record.title.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        return tr("Print check") + " " + title + " " + measurement.date.formatted(.iso8601.year().month().day()) + ".pdf"
    }

    /// What goes on each page after the first: the areas from ... to ...
    var tables: [Range<Int>] {
        stride(from: 0, to: check.areas.count, by: Self.rows * 2).map { $0..<min(check.areas.count, $0 + Self.rows * 2) }
    }
    /// The first page, the colours, and the notes.
    var pageCount: Int { tables.count + 2 }

    func pdf(sheet: CGImage) throws -> Data {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: Self.page)
        let info = [kCGPDFContextTitle: tr("Check of a print with the scanner"), kCGPDFContextCreator: "SELPHY CP1500 Print"] as CFDictionary
        guard let consumer = CGDataConsumer(data: data as CFMutableData), let context = CGContext(consumer: consumer, mediaBox: &box, info) else {
            throw ColorCorrectionService.CorrectionError.bitmapContext
        }
        func add(_ page: some View, _ number: Int) {
            let framed = ScanReportPage(number: number, count: pageCount, title: record.title) { page }
            ImageRenderer(content: framed).render { _, draw in
                context.beginPDFPage(nil)
                draw(context)
                context.endPDFPage()
            }
        }
        add(ScanReportSummary(report: self, sheet: sheet), 1)
        for (index, range) in tables.enumerated() { add(ScanReportTable(report: self, range: range), index + 2) }
        add(ScanReportNotes(report: self), pageCount)
        context.closePDF()
        return data as Data
    }

    // MARK: Words

    static func number(_ value: Double) -> String {
        // No "-0.0".
        ((value * 10).rounded() / 10 + 0).formatted(.number.precision(.fractionLength(1)).locale(Localizer.shared.language.locale))
    }

    static func day(_ date: Date, time: Bool = true) -> String {
        date.formatted(Date.FormatStyle(date: .abbreviated, time: time ? .shortened : .omitted, locale: Localizer.shared.language.locale))
    }

    struct Fact { var name: String, value: String }

    /// The settings of the print and of the scan.
    var facts: [Fact] {
        let facts: [Fact] = [
            Fact(name: tr("Printed"), value: Self.day(record.date)),
            Fact(name: tr("Printer"), value: record.printer),
            Fact(name: tr("Paper"), value: PrinterSetup.paperTitle(record.paper)),
            Fact(name: tr("Settings"), value: record.settingsSummary),
            Fact(name: tr("Printer profile"), value: record.profile),
            Fact(name: tr("Measured"), value: Self.day(measurement.date)),
            Fact(name: tr("Scan"), value: measurement.scan),
            Fact(name: tr("Resolution"), value: trf("%d pixels per inch", Int(measurement.resolution))),
            Fact(name: tr("Scanner profile"), value: measurement.profile.isEmpty ? tr("embedded profile") : measurement.profile),
            Fact(name: tr("Paper white"), value: measurement.whiteMeasured ? tr("measured on the print") : tr("from the printer's profile")),
            Fact(name: tr("Corners"), value: measurement.byHand ? tr("marked by hand") : "")
        ]
        return facts.filter { !$0.value.isEmpty }
    }
}

/// The frame of a page: black on white, whatever the theme of the app.
private struct ScanReportPage<Content: View>: View {
    let number: Int
    let count: Int
    let title: String
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if number > 1 { Text(title).font(.system(size: 9)).foregroundStyle(Color(white: 0.4)).lineLimit(1) }
            content
            Spacer(minLength: 0)
            HStack {
                Text(verbatim: "SELPHY CP1500 Print")
                Spacer()
                Text(trf("Page %d of %d", number, count))
            }
            .font(.system(size: 8))
            .foregroundStyle(Color(white: 0.4))
        }
        .font(.system(size: 10))
        .foregroundStyle(.black)
        .padding(ScanReport.margin)
        .frame(width: ScanReport.page.width, height: ScanReport.page.height, alignment: .topLeading)
        .background(.white)
        .environment(\.colorScheme, .light)
    }
}

private struct ScanReportSummary: View {
    let report: ScanReport
    let sheet: CGImage

    var body: some View {
        let check = report.check
        let mean = check.mean(check.differences(report.measurement))
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(tr("Check of a print with the scanner")).font(.system(size: 18, weight: .semibold))
                Text(report.record.title).font(.system(size: 12)).foregroundStyle(Color(white: 0.35)).lineLimit(2)
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(trf("Mean difference: %@ ΔE00.", ScanReport.number(mean))).font(.system(size: 13, weight: .semibold))
                Text(ScanVerdict(mean: mean).text)
                if let compared = report.compared, let change = report.change {
                    Text(trf("Compared with the scan of %@, printed on %@:", ScanReport.day(compared.measurement.date, time: false),
                             ScanReport.day(compared.record.date, time: false)) + " "
                         + (change.isNoticeable
                            ? trf("The prints differ: %@ ΔE00 on average, %@ in the area that changed most.", ScanReport.number(change.mean), ScanReport.number(change.largest))
                            : trf("No difference worth noting: %@ ΔE00 on average.", ScanReport.number(change.mean))))
                    if compared.measurement.profile != report.measurement.profile {
                        Text(tr("The two scans were read with different scanner profiles: part of the difference comes from there."))
                    }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack(alignment: .top, spacing: 20) {
                NumberedSheet(image: sheet, areas: check.areas).frame(width: 290)
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(report.facts, id: \.name) { fact in
                        VStack(alignment: .leading, spacing: 1) {
                            Text(fact.name).font(.system(size: 8)).foregroundStyle(Color(white: 0.4))
                            Text(fact.value).lineLimit(3)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// The sheet with the areas drawn on it, each with its number (the patches of an SG are read by name).
private struct NumberedSheet: View {
    let image: CGImage
    let areas: [ScanCheck.Area]

    var body: some View {
        let width: CGFloat = 290, scale = width / CGFloat(image.width)
        ZStack(alignment: .topLeading) {
            Image(decorative: image, scale: 1).resizable().frame(width: width, height: CGFloat(image.height) * scale)
            ForEach(areas.indices, id: \.self) { index in
                let area = areas[index], side = CGFloat(area.size) * scale
                ZStack(alignment: .topLeading) {
                    Rectangle().stroke(.black, lineWidth: 1.6)
                    Rectangle().stroke(.white, lineWidth: 0.8)
                    if areas.count <= 32 {
                        Text(verbatim: "\(index + 1)")
                            .font(.system(size: 7, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 2)
                            .background(.black, in: Capsule())
                            .fixedSize()
                            .offset(x: -5, y: -6)
                    }
                }
                .frame(width: side, height: side)
                .offset(x: CGFloat(area.x) * scale, y: CGFloat(area.y) * scale)
            }
        }
        .frame(width: width, height: CGFloat(image.height) * scale, alignment: .topLeading)
        .overlay(Rectangle().stroke(Color(white: 0.6), lineWidth: 0.5))
    }
}

private struct ScanReportTable: View {
    let report: ScanReport
    let range: Range<Int>

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(tr("Printed and expected colours")).font(.system(size: 13, weight: .semibold))
            Text(tr("Left: the colour expected. Right: the colour printed.") + " " + tr("The L* a* b* values are relative to the white of the paper."))
                .font(.system(size: 8.5)).foregroundStyle(Color(white: 0.35))
            HStack(alignment: .top, spacing: 19) {
                column(range.lowerBound..<min(range.upperBound, range.lowerBound + ScanReport.rows))
                column(min(range.upperBound, range.lowerBound + ScanReport.rows)..<range.upperBound)
            }
        }
    }

    private func column(_ rows: Range<Int>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(rows, id: \.self) { index in row(index).frame(height: 32, alignment: .top) }
        }
        .frame(width: 248, alignment: .topLeading)
    }

    private func row(_ index: Int) -> some View {
        let area = report.check.areas[index]
        let printed = report.measurement.printed.indices.contains(index) ? report.measurement.printed[index] : nil
        let change = report.change.flatMap { $0.differences.indices.contains(index) ? $0.differences[index] : nil }
        return HStack(alignment: .top, spacing: 7) {
            Text(verbatim: "\(index + 1)").monospacedDigit().frame(width: 20, alignment: .trailing)
            HStack(spacing: 0) {
                Rectangle().fill(LabColour.color(area.expected))
                Rectangle().fill(printed.map(LabColour.color) ?? .white)
            }
            .frame(width: 52, height: 24)
            .overlay(Rectangle().stroke(Color(white: 0.6), lineWidth: 0.4))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 4) {
                    if let printed { Text(verbatim: "ΔE00 " + ScanReport.number(LabMath.deltaE00(area.expected, printed))).fontWeight(.semibold) }
                    if let name = area.name { Text(name).foregroundStyle(Color(white: 0.3)) }
                    Text(marks(area)).foregroundStyle(Color(white: 0.3))
                }
                .lineLimit(1)
                Group {
                    Text(verbatim: values(area.expected) + (printed.map { "  →  " + values($0) } ?? ""))
                    if let change { Text(trf("%@ ΔE00 from the earlier scan", ScanReport.number(change))) }
                }
                .font(.system(size: 7.5))
                .foregroundStyle(Color(white: 0.35))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)   // shrinks for the width only
            }
            Spacer(minLength: 0)
        }
    }

    private func values(_ lab: [Double]) -> String { lab.map(ScanReport.number).joined(separator: "; ") }

    /// * very dark, † even a perfect print is not that colour: explained on the last page.
    private func marks(_ area: ScanCheck.Area) -> String { (area.isDark ? "*" : "") + (area.beyondThePrinter != nil ? "†" : "") }
}

private struct ScanReportNotes: View {
    let report: ScanReport

    var body: some View {
        let areas = report.check.areas
        VStack(alignment: .leading, spacing: 12) {
            Text(tr("Notes")).font(.system(size: 13, weight: .semibold))
            if areas.contains(where: \.isDark) {
                Text(verbatim: "* " + tr("Very dark: the scanner hardly tells such tones apart, so it is left out of the mean."))
            }
            if areas.contains(where: { $0.beyondThePrinter != nil }) {
                Text(verbatim: "† " + (report.check.chart == nil
                     ? tr("Even a perfect print differs from the photo here, by 3 ΔE00 or more: the printer cannot reach the colour, or the rendering intent moves it.")
                     : tr("The SELPHY cannot reach this colour of the ColorChecker, by 3 ΔE00 or more: the nearest one it can print is expected.")))
            }
            if !report.measurement.whiteMeasured {
                Text(tr("There is no bare paper on this sheet to measure its white: that of the printer's profile was used, so the differences are rougher."))
            }
            Text(tr("The colour expected is what the printer's profile predicts for the print, not the colour of the photo on screen."))
            Text(ScanCheckView.limits)
            if let notes = report.measurement.notes {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tr("Your scanner settings for this profile")).fontWeight(.semibold)
                    Text(notes).lineLimit(30)
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}
