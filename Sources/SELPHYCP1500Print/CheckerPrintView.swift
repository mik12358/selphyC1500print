import AppKit
import SwiftUI

/// Prints a ColorChecker, from the window *Check a Print with the Scanner*.
struct CheckerPrintView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(\.dismiss) private var dismiss
    let model: ScanCheckModel
    let queue: PrintQueueModel

    var body: some View {
        @Bindable var settings = settings
        let chosen = CheckerSheet.offered(id: settings.checkerEdition)
        VStack(alignment: .leading, spacing: Design.m) {
            Text(tr("Print a ColorChecker")).font(.title3.weight(.semibold))
            Text(tr("One Postcard with the published colours of a ColorChecker, each as near as the SELPHY gets to it. Its even patches are read more reliably than a photo: it checks the printer by itself, and shows whether it changes over time. Let it rest at least 24 hours, then scan it like any other print to check."))
            Picker(tr("Edition"), selection: Binding(get: { chosen.id }, set: { settings.checkerEdition = $0 })) {
                ForEach(ColourTargetModel.allCases) { target in
                    Section(target.title) {
                        ForEach(CheckerSheet.offered.filter { $0.model == target }) { Text(CheckerSheet.title($0)).tag($0.id) }
                    }
                }
            }
            Group {
                Text(chosen.model == .classic24
                     ? tr("The Classic has large patches: the most reliable reading, and a result that is easy to take in.")
                     : tr("The SG covers many more colours, in smaller patches; the SELPHY cannot reach some of them, and those are marked."))
                Text(tr("The edition matters only if you put the print beside a real ColorChecker: choose the one you own. The app compares the scan with the edition it printed, which is written on the sheet."))
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            HStack {
                Button(tr("Cancel"), role: .cancel) { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(tr("Add to Print Queue")) { make(chosen, printing: false) }
                Button(tr("Print…")) { make(chosen, printing: true) }
                    .keyboardShortcut(.defaultAction)
                    .disabled(queue.isPrinting)
            }
            .disabled(model.isWorking)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(Design.xl)
        .frame(width: 540)
        .themed(settings.theme)
    }

    private func make(_ reference: ReferenceSet, printing: Bool) {
        let window = PaperReloadPopUp.windowInUse?.sheetParent ?? PaperReloadPopUp.windowInUse
        dismiss()
        Task { await model.addChecker(reference, printing: printing, with: queue, settings: settings, in: window) }
    }
}
