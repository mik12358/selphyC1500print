import AppKit
import SwiftUI

/// Makes the test sheet of the photo on screen, from the panel of its adjustments.
struct TestSheetView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    let photo: URL
    let adjustments: PhotoAdjustments
    let queue: PrintQueueModel
    /// What to say once the sheet is on its way.
    let report: (PrintReport.Message?) -> Void

    @State private var kind: TestSheet.Kind
    @State private var made: Made?
    @State private var problem: String?
    @State private var isAdding = false

    /// A sheet ready to print, and what it was made of.
    private struct Made {
        var test: TestSheet
        var sheet: PrintRaster.Bitmap
        var picture: CGImage
        var blackPointCompensation: Bool
    }

    init(photo: URL, adjustments: PhotoAdjustments, queue: PrintQueueModel, kind: TestSheet.Kind = .light,
         report: @escaping (PrintReport.Message?) -> Void) {
        self.photo = photo
        self.adjustments = adjustments
        self.queue = queue
        self.report = report
        _kind = State(initialValue: kind)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.m) {
            Text(tr("Test sheet")).font(.title3.weight(.semibold))
            Text(tr("Four versions of this photo on one Postcard, to choose on paper. When it is printed, look at it in good light and choose the best number in Adjustments."))
                .fixedSize(horizontal: false, vertical: true)
            Picker(tr("What changes"), selection: $kind) {
                ForEach(TestSheet.Kind.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            ZStack {
                Rectangle().fill(ThemePalette.middleGrey)
                if let made {
                    Image(decorative: made.picture, scale: 1).resizable().interpolation(.high).aspectRatio(contentMode: .fit)
                        .padding(Design.m)
                        .accessibilityElement()
                        .accessibilityLabel(made.test.versions.indices.map { "\($0 + 1): \(made.test.label($0))" }.joined(separator: ", "))
                } else if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle").padding(Design.l)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
            .frame(height: 360)
            HStack {
                Button(tr("Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Add to Print Queue")) { add(printing: false) }
                    .disabled(made == nil || isAdding)
                Button(tr("Print…")) { add(printing: true) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(made == nil || isAdding || queue.isPrinting)
            }
        }
        .padding(Design.xl)
        .frame(width: 580)
        .themed(settings.theme)
        .task(id: kind) { await make() }
    }

    private func make() async {
        made = nil
        problem = nil
        let kind = kind, photo = photo, versions = TestSheet.versions(kind, around: adjustments)
        let intent = settings.renderingIntent, compensation = settings.blackPointCompensation
        let labels = versions.map { TestSheet.label($0, kind) }
        let test = TestSheet(kind: kind, versions: versions, made: Date(), intent: intent.rawValue, profile: settings.activeProfileName,
                             blackPointCompensation: compensation)
        let display = PreviewService.Display.current()
        do {
            guard let icc = try settings.readProfile() else { throw ScanCheckAnalysis.Problem.noPrinterProfile }
            let result = await Background.run(priority: .userInitiated) { stop -> Result<(PrintRaster.Bitmap, CGImage), any Error> in
                Result {
                    let (sheet, across) = try TestSheet.make(photo: photo, versions: versions, labels: labels, printerICC: icc, intent: intent,
                                                   blackPointCompensation: compensation, stop: stop)
                    return (sheet, try TestSheet.preview(sheet, across: across, printerICC: icc, display: display))
                }
            }
            guard !Task.isCancelled else { return }
            let (sheet, picture) = try result.get()
            made = Made(test: test, sheet: sheet, picture: picture, blackPointCompensation: compensation)
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription }
        }
    }

    private func add(printing: Bool) {
        guard let made, !isAdding else { return }
        isAdding = true
        let window = PaperReloadPopUp.windowInUse?.sheetParent ?? PaperReloadPopUp.windowInUse
        dismiss()
        Task {
            report(await queue.addTestSheet(of: photo, made.test, sheet: made.sheet, blackPointCompensation: made.blackPointCompensation,
                                            printing: printing, settings: settings, in: window))
        }
    }
}
