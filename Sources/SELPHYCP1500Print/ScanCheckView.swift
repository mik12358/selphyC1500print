import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Advanced > Check a Print with the Scanner: a photo printed by the app, scanned at least a day later
/// and measured in the even areas chosen on its sheet (ScanCheck).
struct ScanCheckView: View {
    static let windowID = "scan-check"

    @Environment(AppSettings.self) private var settings
    @Environment(\.openSettings) private var openSettings
    let model: ScanCheckModel
    /// Prints the ColorChecker; nil where the window is shown on its own (tests).
    var queue: PrintQueueModel?
    @State private var choosesChecker = false
    /// The sheet whose check is about to be forgotten.
    @State private var forgetting: PrintRecord?
    /// The area under the pointer in the list, marked on the sheet.
    @State private var pointed: Int?
    @State private var corners: [[Double]] = []
    /// The earlier measurement compared with; nil: the newest one.
    @State private var comparedWith: UUID?

    var body: some View {
        VStack(spacing: 0) {
            if let record = model.current, let check = record.scanCheck {
                header(record)
                Divider()
                HStack(spacing: 0) {
                    picture(record, check)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    Divider()
                    ScrollView {
                        details(record, check).padding(Design.l)
                    }
                    .frame(width: 430)
                }
            } else {
                ScrollView { introduction.padding(Design.xl) }
            }
            Divider()
            StatusLine(text: status.text, kind: status.kind)
                .padding(.horizontal, Design.l)
                .padding(.vertical, Design.s)
        }
        .frame(minWidth: 940, minHeight: 560)
        .background(settings.theme.palette.windowBackground)
        .themed(settings.theme)
        .sheet(isPresented: $choosesChecker) {
            if let queue { CheckerPrintView(model: model, queue: queue).environment(settings) }
        }
        .confirmationDialog(tr("Forget this check?"), isPresented: Binding(get: { forgetting != nil }, set: { if !$0 { forgetting = nil } }),
                            presenting: forgetting) { record in
            Button(tr("Forget this check"), role: .destructive) { model.forget(record) }
        } message: { _ in
            Text(tr("The areas and all their measurements are deleted. The sheet stays listed in the history, but an old one may no longer be kept for printing again."))
        }
        .onChange(of: model.current?.id) { corners = []; comparedWith = nil }
    }

    private var status: (text: String, kind: MessageKind) {
        if let message = model.message { return (message.text, message.kind) }
        if model.speaksForQueue, let queue, let text = queue.status { return (text, queue.statusKind) }
        return (tr("The scan and the photos are only read, never changed."), .info)
    }

    @ViewBuilder private var checkerButton: some View {
        if let queue {
            Button(tr("Print a ColorChecker…")) { choosesChecker = true }
                .disabled(model.isWorking || queue.isPrinting)
        }
    }

    // MARK: Nothing to check yet

    private var introduction: some View {
        VStack(alignment: .leading, spacing: Design.m) {
            Text(tr("Check a Print with the Scanner")).font(.title2.weight(.semibold))
            Text(tr("Before printing, turn on “I will check it with the scanner” in the panel on the right of the main window. The app picks even areas on the photo and keeps them with the sheet in the history. At least 24 hours after printing, scan the print and open the scan here: the app finds the sheet in it and compares the colours printed with those expected."))
            Text(tr("You can also print a ColorChecker and check that: even patches of known colours, to follow the printer over time."))
            Text(Self.limits).foregroundStyle(.secondary)
            HStack(spacing: Design.m) {
                checkerButton
                anotherSheet
            }
        }
        .frame(maxWidth: 620, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// What the numbers can and cannot tell; also in the validation assistant and in the user guide.
    static var limits: String {
        tr("The scan is of a dye-sublimation print, so the colours read may not be exact: a scanner profile is made on a target with other colorants, and the scanner can read the two differently even where the eye sees the same colour. The check is most useful to compare prints over time, for example after changing the ink cassette, always with the same scanner and settings.")
    }

    @ViewBuilder private var anotherSheet: some View {
        if !model.others.isEmpty {
            Menu(tr("Check another sheet of the history")) {
                ForEach(model.others.prefix(30)) { record in
                    Button(title(record)) { Task { await model.add(record, settings: settings) } }
                }
            }
            .fixedSize()
            .disabled(model.isWorking)
        }
    }

    // MARK: The sheet

    private func title(_ record: PrintRecord) -> String {
        record.title + " · " + record.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: settings.language.locale))
    }

    private func header(_ record: PrintRecord) -> some View {
        HStack(spacing: Design.m) {
            Picker(tr("Print"), selection: Binding(get: { record.id }, set: { model.chosen = $0 })) {
                ForEach(model.sheets) { Text(title($0)).tag($0.id) }
            }
            .frame(maxWidth: 340)
            anotherSheet
            checkerButton
            Spacer()
            Button(tr("Forget this check…")) { forgetting = record }
        }
        .disabled(model.isWorking)
        .padding(.horizontal, Design.l)
        .padding(.vertical, Design.m)
    }

    @ViewBuilder private func picture(_ record: PrintRecord, _ check: ScanCheck) -> some View {
        if let scan = model.unaligned {
            VStack(spacing: Design.s) {
                HStack(spacing: Design.m) {
                    CheckedSheet(record: record, areas: [], pointed: nil, model: model).frame(width: 130)
                    CornerMarks(image: scan.picture, size: scan.size, corners: $corners)
                }
                HStack {
                    Text(trf("Corners marked: %d of 4", corners.count)).foregroundStyle(.secondary)
                    Spacer()
                    Button(tr("Start again")) { corners = [] }.disabled(corners.isEmpty)
                    Button(tr("Cancel")) { corners = []; model.forgetScan() }
                    Button(tr("Measure")) {
                        let marked = corners.map { CGPoint(x: $0[0], y: $0[1]) }
                        Task { await model.measure(record, corners: marked, settings: settings) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(corners.count < 4)
                }
                .disabled(model.isWorking)
            }
            .padding(Design.m)
        } else {
            CheckedSheet(record: record, areas: check.areas, pointed: pointed, model: model)
                .padding(Design.m)
        }
    }

    // MARK: The measurements

    @ViewBuilder private func details(_ record: PrintRecord, _ check: ScanCheck) -> some View {
        let measurements = model.measurements(of: record)
        VStack(alignment: .leading, spacing: Design.l) {
            scanning(record, first: measurements.isEmpty)
            if let latest = measurements.first {
                let earlier = model.earlier(than: latest, of: record)
                let compared = earlier.first { $0.id == comparedWith } ?? earlier.first
                let change = compared.map { check.change(from: $0.measurement, to: latest) }
                result(check, latest)
                if let compared, let change { comparison(earlier, compared, change, profile: latest.profile) }
                Button {
                    saveReport(ScanReport(record: record, check: check, measurement: latest, compared: compared, change: change))
                } label: {
                    Label(tr("Save as PDF…"), systemImage: "doc.richtext")
                }
                .disabled(model.isWorking)
                .help(tr("The sheet with its areas, the colours expected and printed, and the settings of the print and of the scan."))
                table(check, latest, change: change)
            } else {
                table(check, nil, change: nil)
            }
            caption(Self.limits)
        }
    }

    private func scanning(_ record: PrintRecord, first: Bool) -> some View {
        VStack(alignment: .leading, spacing: Design.s) {
            SectionTitle(text: tr("Scan"))
            if let sent = record.sent, sent.addingTimeInterval(24 * 3600) > Date() {
                Label(trf("Printed less than 24 hours ago: the colours are still settling. Better to scan it after %@.",
                          sent.addingTimeInterval(24 * 3600).formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: settings.language.locale))),
                      systemImage: "clock")
                    .font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if first {
                caption(tr("Scan the whole print at 300 dpi, saved as TIFF or PNG with 16 bits per channel, with every automatic correction of the scanning software off. It may lie turned or a little crooked."))
            }
            VStack(alignment: .leading, spacing: Design.xs) {
                Text(settings.scannerProfileName.isEmpty ? tr("Scanner profile: the one embedded in the scan") : trf("Scanner profile: %@", settings.scannerProfileName))
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Button(tr("Change in Settings…")) { openSettings() }.buttonStyle(.link)
            }
            ScannerNotes(profile: settings.scannerProfileName)
            Button {
                chooseScan(for: record)
            } label: {
                Label(first ? tr("Choose the scan…") : tr("Choose a new scan…"), systemImage: "scanner")
            }
            .disabled(model.isWorking || !record.hasSheet)
        }
    }

    private func chooseScan(for record: PrintRecord) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = ValidationAssistantView.scanTypes
        guard panel.runModal() == .OK, let url = panel.url else { return }
        corners = []
        comparedWith = nil
        Task { await model.measure(record, scan: url, settings: settings) }
    }

    private func saveReport(_ report: ScanReport) {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = report.fileName
        panel.allowedContentTypes = [.pdf]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { await model.save(report, to: url) }
    }

    private func result(_ check: ScanCheck, _ measurement: ScanCheck.Measurement) -> some View {
        let mean = check.mean(check.differences(measurement)), verdict = ScanVerdict(mean: mean)
        return VStack(alignment: .leading, spacing: Design.s) {
            SectionTitle(text: tr("Printed and expected colours"))
            Label {
                Text(trf("Mean difference: %@ ΔE00.", number(mean)) + " " + verdict.text).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: verdict.kind.symbol).foregroundStyle(verdict.kind.color)
            }
            if !measurement.whiteMeasured {
                caption(tr("There is no bare paper on this sheet to measure its white: that of the printer's profile was used, so the differences are rougher."))
            }
            caption(trf("%@ · %@ · scanner profile: %@", measurement.scan,
                        measurement.date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: settings.language.locale)),
                        measurement.profile.isEmpty ? tr("embedded profile") : measurement.profile))
        }
    }

    private func comparison(_ earlier: [ScanCheckModel.Earlier], _ compared: ScanCheckModel.Earlier, _ change: ScanCheck.Change, profile: String) -> some View {
        VStack(alignment: .leading, spacing: Design.s) {
            SectionTitle(text: tr("Compared with an earlier scan"))
            Picker(tr("Compared with an earlier scan"), selection: Binding(get: { compared.id }, set: { comparedWith = $0 })) {
                ForEach(earlier) { item in
                    Text(trf("Scan of %@, printed on %@",
                             item.measurement.date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: settings.language.locale)),
                             item.record.date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted, locale: settings.language.locale)))).tag(item.id)
                }
            }
            .labelsHidden()
            Label {
                Text(change.isNoticeable
                     ? trf("The prints differ: %@ ΔE00 on average, %@ in the area that changed most.", number(change.mean), number(change.largest))
                     : trf("No difference worth noting: %@ ΔE00 on average.", number(change.mean)))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                let kind: MessageKind = change.isNoticeable ? .warning : .success
                Image(systemName: kind.symbol).foregroundStyle(kind.color)
            }
            if compared.measurement.profile != profile {
                caption(tr("The two scans were read with different scanner profiles: part of the difference comes from there."))
            }
        }
    }

    private func table(_ check: ScanCheck, _ measurement: ScanCheck.Measurement?, change: ScanCheck.Change?) -> some View {
        let differences = measurement.map(check.differences)
        return LazyVStack(alignment: .leading, spacing: Design.s) {
            SectionTitle(text: check.chart == nil ? trn(check.areas.count, one: "1 area", other: "%d areas") : trf("%d patches", check.areas.count))
            if check.chart == nil, let few = ScanCheckModel.suitability(check.areas.count) {
                Label(few, systemImage: "exclamationmark.triangle").font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            ForEach(check.areas.indices, id: \.self) { index in
                AreaRow(number: index + 1, area: check.areas[index],
                        printed: measurement.flatMap { $0.printed.indices.contains(index) ? $0.printed[index] : nil },
                        difference: differences.flatMap { $0.indices.contains(index) ? number($0[index]) : nil },
                        change: change.flatMap { $0.differences.indices.contains(index) ? number($0.differences[index]) : nil },
                        fromPhoto: check.areas[index].beyondThePrinter.map(number), isPatch: check.chart != nil)
                    .background(pointed == index ? Color.accentColor.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 4))
                    .onHover { inside in
                        if inside { pointed = index } else if pointed == index { pointed = nil }
                    }
            }
        }
    }

    private func number(_ value: Double) -> String {
        value.formatted(.number.precision(.fractionLength(1)).locale(settings.language.locale))
    }

    private func caption(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// One area: its number, the expected and the printed colour side by side, and what is to be known of it.
private struct AreaRow: View {
    let number: Int
    let area: ScanCheck.Area
    let printed: [Double]?
    let difference: String?
    let change: String?
    let fromPhoto: String?
    /// A patch of a printed ColorChecker rather than an area of a photo.
    let isPatch: Bool

    var body: some View {
        HStack(alignment: .center, spacing: Design.m) {
            Text("\(number)").monospacedDigit().frame(width: 22, alignment: .trailing)
            HStack(spacing: 0) {
                Rectangle().fill(LabColour.color(area.expected))
                Rectangle().fill(printed.map(LabColour.color) ?? .clear)
            }
            .frame(width: 88, height: 30)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay(RoundedRectangle(cornerRadius: 4).strokeBorder(Color.secondary.opacity(0.5), lineWidth: 0.5))
            .help(tr("Left: the colour expected. Right: the colour printed."))
            .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Design.xxs) {
                if let name = area.name { Text(name).fontWeight(.medium) }
                if let difference {
                    Text(trf("%@ ΔE00 from the expected colour", difference)).monospacedDigit()
                } else {
                    Text(tr("Not measured yet")).foregroundStyle(.secondary)
                }
                if let change { note(trf("%@ ΔE00 from the earlier scan", change)) }
                if area.isDark { note(tr("Very dark: the scanner hardly tells such tones apart, so it is left out of the mean.")) }
                if let fromPhoto { note(isPatch ? trf("The SELPHY cannot reach this colour of the ColorChecker (%@ ΔE00 away): the nearest one is expected.", fromPhoto)
                                         : trf("Even a perfect print differs from the photo here (%@ ΔE00 expected).", fromPhoto)) }
            }
            .font(.callout)
            Spacer(minLength: 0)
        }
        .padding(Design.xs)
        .accessibilityElement(children: .combine)
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }
}

/// The sheet on its paper with the numbered areas.
private struct CheckedSheet: View {
    let record: PrintRecord
    let areas: [ScanCheck.Area]
    let pointed: Int?
    let model: ScanCheckModel
    @State private var image: CGImage?
    @State private var isMissing = false

    var body: some View {
        ZStack {
            if let image {
                GeometryReader { geometry in
                    let scale = min(geometry.size.width / CGFloat(image.width), geometry.size.height / CGFloat(image.height))
                    let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
                    ZStack(alignment: .topLeading) {
                        Image(decorative: image, scale: 1).resizable()
                        ForEach(areas.indices, id: \.self) { index in
                            let area = areas[index], side = CGFloat(area.size) * scale
                            Rectangle()
                                .strokeBorder(pointed == index ? Color.accentColor : .white, lineWidth: pointed == index ? 3 : 1.5)
                                .background(Rectangle().strokeBorder(.black.opacity(0.6), lineWidth: 0.5).padding(-0.5))
                                .frame(width: side, height: side)
                                .overlay(alignment: .topLeading) {
                                    // The 140 patches of an SG are too close for their numbers.
                                    if areas.count <= 32 || pointed == index { Text("\(index + 1)")
                                        .font(.caption2.bold())
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 3)
                                        .background(pointed == index ? Color.accentColor : .black.opacity(0.65), in: Capsule())
                                        .fixedSize()
                                        .offset(x: -6, y: -8) }
                                }
                                .offset(x: CGFloat(area.x) * scale, y: CGFloat(area.y) * scale)
                        }
                    }
                    .frame(width: size.width, height: size.height)
                    .overlay(Rectangle().stroke(Color.secondary, lineWidth: 1))
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                }
                .accessibilityElement()
                .accessibilityLabel(trf("The sheet “%@”", record.title))
            } else if isMissing {
                Text(trf("The sheet “%@” is no longer kept.", record.title)).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }
        }
        .task(id: record.id) {
            image = nil
            isMissing = false
            let sheet = await model.sheet(of: record)
            guard !Task.isCancelled else { return }
            image = sheet.flatMap { try? PrintRaster.image(from: $0) }
            isMissing = image == nil
        }
    }
}

/// The scan, with the four corners of the sheet marked by clicks.
private struct CornerMarks: View {
    let image: CGImage
    let size: CGSize
    @Binding var corners: [[Double]]

    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / size.width, geometry.size.height / size.height)
            let origin = CGPoint(x: (geometry.size.width - size.width * scale) / 2, y: (geometry.size.height - size.height * scale) / 2)
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .frame(width: size.width * scale, height: size.height * scale)
                    .offset(x: origin.x, y: origin.y)
                Canvas { context, _ in
                    let points = corners.map { CGPoint(x: origin.x + $0[0] * scale, y: origin.y + $0[1] * scale) }
                    var outline = Path()
                    outline.addLines(points)
                    if points.count == 4 { outline.closeSubpath() }
                    context.stroke(outline, with: .color(.red), lineWidth: 1.5)
                    for (index, p) in points.enumerated() {
                        context.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(.red))
                        context.draw(Text("\(index + 1)").font(.caption.bold()).foregroundColor(.red), at: CGPoint(x: p.x + 12, y: p.y - 10))
                    }
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                let x = (location.x - origin.x) / scale, y = (location.y - origin.y) / scale
                guard corners.count < 4, x >= 0, y >= 0, x < size.width, y < size.height else { return }
                corners.append([Double(x), Double(y)])
            }
        }
        .accessibilityLabel(tr("The scan: click the four corners of the sheet"))
    }
}
