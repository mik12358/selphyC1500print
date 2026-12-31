import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The printing steps of the assistant (session 2): the files to print and the print session.
extension ValidationAssistantView {
    // MARK: Files to print

    var chartVariants: [ChartVariant] { model.chartVariants }

    /// The photographs that will be printed (one sheet each).
    var photoSheetCount: Int { PhotoRole.allCases.filter { role in model.data.photos.contains { $0.role == role } }.count }

    var files: some View {
        VStack(alignment: .leading, spacing: 12) {
            paragraph(tr("Here you prepare the sheets of the test. Each sheet is printed under a code (P01, P02, …) in random order, so that while printing and scanning you do not know what it holds; the key is opened only at the end."))
            Text(trf("You will print %d sheets: %d with the test chart and %d with photographs.",
                     chartVariants.count + photoSheetCount, chartVariants.count, photoSheetCount))
                .font(.headline)
                .fixedSize(horizontal: false, vertical: true)
            chartSheetsBox
            photoSheetsBox
                .disabled(model.isOccupied)
            GroupBox(tr("What to do here")) {
                VStack(alignment: .leading, spacing: 10) {
                    filesStepRow(1, done: photoSheetCount > 0 || model.data.plan.isEmpty == false,
                                 title: tr("Check the photographs"),
                                 detail: model.data.photos.allSatisfy { $0.builtIn != true }
                                    ? tr("In the table above, choose the photographs to print: the test pictures of the app, or your own.")
                                    : tr("The test pictures of the app are already in place; replace them with yours, or leave some out, in the table above."))
                    filesStepRow(2, done: !model.data.plan.isEmpty, title: tr("Make the print order"),
                                 detail: tr("Draws the random order of the sheets and gives each one its code. Changing the photographs afterwards makes it again.")) {
                        Button(model.data.plan.isEmpty ? tr("Make the print order") : tr("Shuffle the print order again")) { model.makePlan() }
                            .disabled(model.isOccupied)
                    }
                    if !model.data.plan.isEmpty { printOrder.padding(.leading, 30) }
                    filesStepRow(3, done: model.data.exportedAt != nil, title: tr("Export the files to print"),
                                 detail: tr("Writes one file per sheet, named only by its code, into a folder you choose, with the key in a separate folder: open it only after scanning.")) {
                        Button(tr("Export the files to print…")) { exportPrintSet() }
                            .disabled(model.data.plan.isEmpty || !settings.hasProfile || model.isOccupied)
                    }
                    if let exported = model.data.exportedAt {
                        note(trf("Exported on %@ to %@. Go on with Next: the sheets are printed in the next step.",
                                 exported.localized(date: .abbreviated, time: .shortened), model.data.exportFolderName ?? ""))
                            .padding(.leading, 30)
                    }
                }
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func filesStepRow(_ number: Int, done: Bool, title: String, detail: String) -> some View {
        filesStepRow(number, done: done, title: title, detail: detail) { EmptyView() }
    }

    private func filesStepRow<Action: View>(_ number: Int, done: Bool, title: String, detail: String,
                                            @ViewBuilder action: () -> Action) -> some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                Circle().fill(done ? Color.green : Color.secondary.opacity(0.25)).frame(width: 22, height: 22)
                if done {
                    Image(systemName: "checkmark").font(.caption.weight(.bold)).foregroundStyle(.white)
                } else {
                    Text("\(number)").font(.caption.weight(.bold).monospacedDigit())
                }
            }
            .accessibilityLabel(done ? trf("Step %d, done", number) : trf("Step %d", number))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold))
                note(detail)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            action()
        }
    }

    private var chartSheetsBox: some View {
        GroupBox(model.data.mode == .scanner
                 ? trf("%d sheets with the test chart — measured from the scans", chartVariants.count)
                 : trf("%d sheets with the test chart — compared by eye", chartVariants.count)) {
            VStack(alignment: .leading, spacing: 8) {
                note(model.data.mode == .scanner
                     ? tr("The same chart of colour patches, printed in five ways. Scanned afterwards, the patches are measured and compared with the colours they should have.")
                     : tr("The same chart of colour patches, printed as it is and corrected, to compare side by side."))
                Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 8) {
                    GridRow {
                        Text(tr("Sheet")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(tr("What is printed")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(tr("Image Optimize")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(tr("What it is for")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    }
                    ForEach(chartVariants) { variant in
                        GridRow(alignment: .firstTextBaseline) {
                            Text(variant.rawValue).font(.body.monospacedDigit().weight(.semibold))
                            Text(variant.sheetContent).fixedSize(horizontal: false, vertical: true)
                                .frame(minWidth: 180, maxWidth: 280, alignment: .leading)
                            optimizeBadge(on: variant.imageOptimizeOn)
                            Text(variant.purpose).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
                note(trf("%@: the names used in the report. On the sheets you only see the codes P01, P02, …",
                         chartVariants.map(\.rawValue).joined(separator: ", ")))
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var photoSheetsBox: some View {
        GroupBox(trf("%d sheets with photographs — compared by eye", photoSheetCount)) {
            VStack(alignment: .leading, spacing: 8) {
                note(tr("One sheet per photograph: the same picture twice side by side, the original and the copy corrected with the Perceptual intent, with Image Optimize off. Which half is the corrected one is drawn at random and written only in the key, so that you judge them without knowing. Each photograph has a role: it tests different colours."))
                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 8) {
                    GridRow {
                        Text(tr("Role (what it tests)")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text(tr("Photograph printed")).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        Text("")
                    }
                    ForEach(PhotoRole.allCases) { role in
                        GridRow(alignment: .center) {
                            Text(role.title).fixedSize(horizontal: false, vertical: true).frame(width: 220, alignment: .leading)
                            if let slot = model.data.photos.first(where: { $0.role == role }) {
                                HStack(spacing: 6) {
                                    Text(slot.name).lineLimit(1).truncationMode(.middle)
                                    if slot.builtIn == true { Text(tr("test picture of the app")).font(.caption).foregroundStyle(.secondary) }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                HStack {
                                    Button(tr("Replace…")) { choosePhoto(role) }
                                        .help(tr("Print one of your photographs in this role instead."))
                                    Button(tr("Don't print")) { model.setPhoto(nil, for: role) }
                                        .help(tr("Leave this sheet out of the test."))
                                }
                            } else {
                                Text(tr("not printed")).foregroundStyle(.secondary)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                Button(tr("Choose…")) { choosePhoto(role) }
                                    .help(tr("Print one of your photographs in this role."))
                            }
                        }
                    }
                }
                if BuiltInTestPhotos.available {
                    HStack {
                        Button(tr("Use the built-in test pictures")) { model.useBuiltInPhotos() }
                        Spacer()
                    }
                    note(tr("Four free photographs (a portrait among leaves, a portrait with flowers, a Tuscan landscape, a market stall) and a pattern made for this test (hue ramps up to the most saturated colours, greys, shadow and highlight steps, the ColorChecker). Sources and licences are in TestPhotos/CREDITS.md inside the app. Your own photographs show the problems on the pictures you print."))
                }
                note(tr("The pattern settles how neutral greys and the most saturated colours print; the photographs show skin tones, foliage, sky and strong colours on real pictures."))
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    func optimizeBadge(on: Bool) -> some View {
        Text(on ? tr("ON") : tr("OFF"))
            .font(.caption.weight(.bold))
            .foregroundStyle(on ? Color.white : Color.secondary)
            .padding(.horizontal, Design.s)
            .padding(.vertical, Design.xxs)
            .background(on ? Color.orange : Color.secondary.opacity(0.2), in: Capsule())
            .help(on ? tr("Image Optimize ON") : tr("Image Optimize off"))
            .accessibilityLabel(on ? tr("Image Optimize ON") : tr("Image Optimize off"))
    }

    var printOrder: some View {
        GroupBox(tr("Print order")) {
            VStack(alignment: .leading, spacing: Design.s) {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), alignment: .leading)], alignment: .leading, spacing: Design.s) {
                    ForEach(model.data.plan) { item in
                        let printed = model.data.printed[item.code] != nil
                        HStack(spacing: Design.s) {
                            Image(systemName: printed ? "checkmark.circle.fill" : "circle")
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(printed ? Color.white : Color.secondary, printed ? Color.green : Color.secondary)
                                .help(printed ? tr("Printed") : tr("Not printed yet"))
                            Text(item.code).font(.body.monospacedDigit().weight(.semibold))
                            optimizeBadge(on: item.imageOptimizeOn)
                        }
                    }
                }
                Text(tr("ON and OFF: the printer's Image Optimize setting for each sheet."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, Design.xs)
        }
    }

    func choosePhoto(_ role: PhotoRole) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.jpeg, .png, .tiff, .heic, .heif, .webP, UTType(filenameExtension: "jxl") ?? .image,
                                     UTType(filenameExtension: "avif") ?? .image]
        if panel.runModal() == .OK, let url = panel.url { model.setPhoto(url, for: role) }
    }

    func chooseFolder(prompt: String) -> URL? {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = prompt
        return panel.runModal() == .OK ? panel.url : nil
    }

    func exportPrintSet() {
        guard let folder = chooseFolder(prompt: tr("Export here")) else { return }
        Task { await model.exportPrintSet(to: folder) }
    }

    // MARK: Print session

    var printing: some View {
        VStack(alignment: .leading, spacing: 12) {
            paragraph(tr("Print the sheets with the button below. The assistant prints them one at a time, in the order of their codes: P01 first, then P02, and so on. Before each sheet it tells you whether the printer's Image Optimize must be on or off, and it goes on only once the sheet has come out."))
            note(tr("Each sheet is prepared and sent exactly as the Print button of the main window prints a photo (same conversion, same 300 dpi raster), so the test measures what the app really prints. Print all the sheets in one go, in the same room and away from sunlight."))
            printSheetsBox
            GroupBox(tr("Session record")) {
                VStack(alignment: .leading, spacing: 6) {
                    note(tr("Write down what can change the result: it goes into the report."))
                    TextEditor(text: $model.data.record)
                        .font(.body.monospaced())
                        .scrollContentBackground(.hidden)
                        .padding(Design.xs)
                        .background(settings.theme.palette.cardBackground, in: RoundedRectangle(cornerRadius: Design.corner))
                        .overlay(RoundedRectangle(cornerRadius: Design.corner).strokeBorder(settings.theme.palette.separator, lineWidth: 0.5))
                        .frame(minHeight: 160)
                    if model.data.record.isEmpty {
                        Button(tr("Insert the record template")) { model.data.record = PrintChecklist.recordTemplate }
                    }
                }
                .padding(.vertical, 4)
            }
        }
    }

    var printSheetsBox: some View {
        GroupBox(tr("Print the sheets")) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if model.printingSheets {
                        ProgressView().controlSize(.small)
                        Text((model.printStatus ?? tr("Waiting for the print dialog…"))
                             + (model.stopsAfterSheet ? " " + tr("Printing stops after this sheet; press Stop again not to wait for it.") : ""))
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer()
                        Button(tr("Stop")) { model.stopPrintingSheets() }
                    } else if model.data.exportedAt == nil || model.data.plan.isEmpty {
                        Button(tr("Print the sheets…")) {}
                            .disabled(true)
                        Spacer()
                    } else if let next = model.nextSheetToPrint {
                        Button(model.data.printed.isEmpty ? tr("Print the sheets…") : trf("Continue from %@…", next.code)) {
                            model.startPrintingSheets()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.isOccupied)
                        Spacer()
                    } else {
                        Label(tr("All the sheets are printed."), systemImage: "checkmark.circle").foregroundStyle(.green)
                        Spacer()
                    }
                    if !model.data.printed.isEmpty && !model.printingSheets {
                        Button(tr("Mark all as not printed")) { model.clearPrinted() }
                    } else if model.data.printed.isEmpty && !model.printingSheets && model.data.exportedAt != nil && !model.data.plan.isEmpty {
                        Button(tr("Already printed another way")) { model.markAllPrintedElsewhere() }
                            .help(tr("For sheets printed from Preview with an earlier version: marks them all as printed."))
                    }
                }
                if model.data.exportedAt == nil || model.data.plan.isEmpty {
                    note(tr("Export the files to print first (step Files to print)."))
                } else if model.nextSheetToPrint != nil {
                    note(trf("The first sheet opens the print dialog: the app proposes the SELPHY and the paper “%@”. Keep them and press Print; the other sheets use the same choice without asking.",
                             PrinterSetup.paperTitle(model.sessionPaper)))
                }
                paperNotes
                if model.data.printed.values.contains(where: { $0.paper == ValidationModel.printedElsewhere }) {
                    note(tr("Some sheets are marked as printed another way: the paper they were printed on is not known."))
                }
                if !model.data.plan.isEmpty { printOrder }
                if !model.printingSheets && !model.data.printed.isEmpty { reprintPanel }
                if let rest = model.restUntil, rest > Date() {
                    Label(trf("Let the prints rest until %@ before scanning: the colours of a dye-sublimation print settle during the first day.",
                              rest.localized(date: .abbreviated, time: .shortened)), systemImage: "clock")
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    /// Which paper the sheets came out on: a note when they are all on another paper than the
    /// borderless Postcard, a warning when papers are mixed.
    @ViewBuilder
    var paperNotes: some View {
        let papers = model.papersUsed
        if papers.count > 1 {
            Label(trf("The sheets are on different papers (%@). Every sheet must be on the same paper: print the ones on the other paper again (selected below).",
                      papers.map { "\(PrinterSetup.paperTitle($0.paper)): \($0.codes.joined(separator: ", "))" }.joined(separator: "; ")),
                  systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
        } else if let only = papers.first, only.paper != PrinterSetup.borderlessPostcard {
            note(trf("The sheets are printed on “%@” instead of the borderless Postcard: the measurements are not affected as long as every sheet is on it, and the report says so.",
                     PrinterSetup.paperTitle(only.paper)))
        }
    }

    /// After printing: any sheet can be printed again (a streak, a jam, Image Optimize set wrong).
    var reprintPanel: some View {
        let printed = model.data.plan.filter { model.data.printed[$0.code] != nil }
        let all = printed.count == model.data.plan.count
        return VStack(alignment: .leading, spacing: Design.s) {
            Text(all ? tr("All the sheets are printed. Did one come out wrong?") : tr("Print a sheet again?"))
                .font(.headline)
            note(tr("If a sheet has a problem — streaks, a paper jam, Image Optimize set wrong, another paper — select it and print it again: it is printed with the same prompts, and replaces the earlier one in the session."))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 116), alignment: .leading)], alignment: .leading, spacing: Design.s) {
                ForEach(printed) { item in
                    Toggle(isOn: Binding(
                        get: { model.reprintSelection.contains(item.code) },
                        set: { if $0 { model.reprintSelection.insert(item.code) } else { model.reprintSelection.remove(item.code) } })) {
                        HStack(spacing: Design.s) {
                            Text(item.code).font(.body.monospacedDigit().weight(.semibold))
                            optimizeBadge(on: item.imageOptimizeOn)
                        }
                    }
                    .toggleStyle(.checkbox)
                }
            }
            HStack {
                Button(model.reprintSelection.count <= 1 ? tr("Print the selected sheet again")
                                                          : trf("Print the %d selected sheets again", model.reprintSelection.count)) {
                    model.printAgain(model.reprintSelection)
                }
                .disabled(model.reprintSelection.isEmpty || model.isOccupied)
                if !model.reprintSelection.isEmpty {
                    Button(tr("Clear the selection")) { model.reprintSelection = [] }
                }
            }
        }
        .padding(Design.m)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: Design.corner))
    }
}

/// Before each sheet: the Image Optimize setting the printer needs for it, large enough to be
/// checked against the printer's screen at a glance. A wrong setting costs a sheet.
struct SheetPromptView: View {
    /// Absent where the prompt is shown on its own, in the tests.
    @Environment(PrinterSettingsReader.self) private var printerSettings: PrinterSettingsReader?
    let prompt: SheetPrompt
    let print: () -> Void
    let stop: () -> Void

    var body: some View {
        VStack(spacing: Design.l) {
            if let done = prompt.justPrinted {
                Label(trf("Write %@ on the back of the sheet that has just come out, and nothing else.", done), systemImage: "pencil")
                    .font(.callout.weight(.medium))
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if prompt.firstOfSession {
                VStack(alignment: .leading, spacing: Design.xs) {
                    Text(tr("Before the first sheet")).font(.headline)
                    Label(tr("On the printer, Setup > Auto power off set to Off: Image Optimize returns to on when the printer switches off."),
                          systemImage: "power")
                        .fixedSize(horizontal: false, vertical: true)
                    Label(tr("One paper and ink pack for all the sheets: another pack can print slightly different colours."),
                          systemImage: "shippingbox")
                        .fixedSize(horizontal: false, vertical: true)
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(spacing: Design.xs) {
                Text(trf("Sheet %@", prompt.code))
                    .font(.title.weight(.semibold).monospacedDigit())
                Text(trf("%d of %d", prompt.position, prompt.count))
                    .font(.callout.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: Design.s) {
                Text(tr("Image Optimize on the printer"))
                    .font(.headline)
                Text(prompt.imageOptimizeOn ? tr("ON") : tr("OFF"))
                    .font(.system(size: 44, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(width: 160, height: 76)
                    .background(prompt.imageOptimizeOn ? Color.orange : Color.gray,
                                in: RoundedRectangle(cornerRadius: Design.largeCorner))
                    .accessibilityLabel(prompt.imageOptimizeOn ? tr("Image Optimize ON") : tr("Image Optimize off"))
                Text(tr("Setup > Print settings > Image Optimize"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                if let printerSettings {
                    SheetSettingCheck(reader: printerSettings, needed: prompt.imageOptimizeOn)
                }
                if prompt.changes {
                    Label(tr("It changes from the previous sheet."), systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                        .font(.callout.weight(.medium))
                }
            }
            .padding(Design.l)
            .frame(maxWidth: .infinity)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: Design.largeCorner))
            HStack {
                Button(tr("Stop"), role: .cancel, action: stop)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button(trf("Print %@", prompt.code), action: print)
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.borderedProminent)
            }
        }
        .padding(Design.xl)
        .frame(width: 380)
    }
}
