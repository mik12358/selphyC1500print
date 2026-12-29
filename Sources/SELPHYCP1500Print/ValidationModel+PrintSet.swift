import AppKit
import Foundation
import Observation

/// The files of the print session: the chart variants, one sheet per photograph (PairSheet), the
/// print order, the read-me and the sealed key.
extension ValidationModel {
    nonisolated static func writePrintSet(plan: [PlanItem], photos: [PhotoSlot], folder: URL, profileURL: URL) throws -> URL {
        let fm = FileManager.default
        let stamp = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        let target = uniqueFolder(in: folder, name: "SELPHY validation \(stamp)")
        try fm.createDirectory(at: target, withIntermediateDirectories: true)
        do {
            try writeSheets(plan: plan, photos: photos, target: target, profileURL: profileURL)
        } catch {
            // Not a folder with some of the sheets, which would look ready to print.
            try? fm.removeItem(at: target)
            throw error
        }
        return target
    }

    nonisolated private static func writeSheets(plan: [PlanItem], photos: [PhotoSlot], target: URL, profileURL: URL) throws {
        let fm = FileManager.default
        /// The file of a photograph of the plan: a sheet that cannot be made is an error, or the printing would stop there.
        func photo(_ role: PhotoRole) throws -> URL {
            let slot = photos.first { $0.role == role }
            guard let url = slot?.url else { throw ValidationProblem.photoMissing(slot?.name ?? role.title) }
            return url
        }
        let work = fm.temporaryDirectory.appendingPathComponent("selphy-validation-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let profileAccess = profileURL.startAccessingSecurityScopedResource()
        defer { if profileAccess { profileURL.stopAccessingSecurityScopedResource() } }

        // The chart: original, and corrected copies made by the same code as any photo.
        let chartURL = work.appendingPathComponent("selphy_chart_v\(ValidationChart.version).png")
        try ValidationChart.standard.writePNG(to: chartURL)
        func corrected(_ source: URL, intent: RenderingIntent) throws -> URL {
            let result = try ColorCorrectionService.prepareCopies(
                from: [source], printerProfileURL: profileURL, intent: intent, blackPointCompensation: false)
            guard let file = result.files.first else { throw ColorCorrectionService.CorrectionError.imageEncoding(source) }
            return file
        }
        var chartFiles: [ChartVariant: URL] = [.v0: chartURL]
        let variants = Set(plan.compactMap(\.chartVariant))
        if variants.contains(.v1) || variants.contains(.v3) { chartFiles[.v1] = try corrected(chartURL, intent: .perceptual) }
        if variants.contains(.v2) { chartFiles[.v2] = try corrected(chartURL, intent: .relativeColorimetric) }

        for item in plan {
            let source: URL
            switch item.content {
            case .chart(let variant):
                source = chartFiles[variant.modelVariant]!
            case .photoPair(let role, let correctedFirst):
                let url = try photo(role)
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let correctedCopy = try corrected(url, intent: .perceptual)
                let sheet = work.appendingPathComponent("\(item.code)-pair.png")
                try PairSheet.write(original: PairSheet.originalAsSRGB(url), corrected: PairSheet.image(at: correctedCopy),
                                    correctedFirst: correctedFirst, to: sheet)
                source = sheet
            case .photo(let role, let isCorrected):
                let url = try photo(role)
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                if isCorrected {
                    source = try corrected(url, intent: .perceptual)
                } else {
                    let copy = work.appendingPathComponent("\(item.code)-original").appendingPathExtension(url.pathExtension)
                    try fm.copyItem(at: url, to: copy)
                    source = copy
                }
            }
            let destination = target.appendingPathComponent(item.code).appendingPathExtension(source.pathExtension.lowercased())
            if item.chartVariant != nil {
                // Every chart carries its sheet code in the margin, so that scans can be told apart.
                try ValidationChart.writeWithCode(source, code: item.code, to: destination)
            } else {
                try fm.copyItem(at: source, to: destination)
            }
        }
        try ValidationPlan.printOrderCSV(plan).write(to: target.appendingPathComponent("print-order.csv"), atomically: true, encoding: .utf8)
        let keyFolder = target.appendingPathComponent("KEY - open only after scanning", isDirectory: true)
        try fm.createDirectory(at: keyFolder, withIntermediateDirectories: true)
        try ValidationPlan.keyCSV(plan).write(to: keyFolder.appendingPathComponent("run-plan.csv"), atomically: true, encoding: .utf8)
        try readme(plan: plan).write(to: target.appendingPathComponent("READ ME.txt"), atomically: true, encoding: .utf8)
    }

    nonisolated static func readme(plan: [PlanItem]) -> String {
        var lines = [
            "SELPHY CP1500 print validation – files to print",
            "",
            "Print the files in code order (P01, P02, ...) from the assistant (step Print session > Print the sheets):",
            "it prints them on the borderless Postcard (100 x 148 mm), dot for dot, through the same path as the app's",
            "Print button, and asks for the printer's Image Optimize setting before each sheet.",
            "Write only the code on the back of each print (the charts also carry it, small, in the bottom margin).",
            "A photograph sheet holds two versions of the same picture: judge them on the measuring day.",
            "Before every sheet check on the printer: Setup > Print settings > Image Optimize (it resets at power-off).",
            "",
            "Code  Image Optimize",
        ]
        lines += plan.map { "\($0.code)   \($0.imageOptimizeOn ? "ON" : "OFF")" }
        lines += ["", "Do not open the KEY folder before the scans are done.", ""]
        return lines.joined(separator: "\n")
    }
}
