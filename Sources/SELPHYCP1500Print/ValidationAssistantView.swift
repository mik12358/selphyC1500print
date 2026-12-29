import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// The steps of the print validation assistant (Documentation/PHYSICAL_VALIDATION.md), in the
/// order of the sessions: the scanner first, then the printing, then the measuring 24 hours later.
enum ValidationStep: String, CaseIterable, Identifiable {
    case intro, reference, scannerCheck, files, printing, scannerAgain, scans, visual, report

    var id: String { rawValue }

    var title: String {
        switch self {
        case .intro: tr("Introduction")
        case .reference: tr("Reference chart")
        case .files: tr("Files to print")
        case .printing: tr("Print session")
        case .scannerCheck: tr("Scanner check")
        case .scannerAgain: tr("ColorChecker again")
        case .scans: tr("Chart scans")
        case .visual: tr("Photographs")
        case .report: tr("Report")
        }
    }

    var systemImage: String {
        switch self {
        case .intro: "info.circle"
        case .reference: "square.grid.3x2"
        case .files: "doc.on.doc"
        case .printing: "printer"
        case .scannerCheck: "scanner"
        case .scannerAgain: "arrow.triangle.2.circlepath"
        case .scans: "doc.viewfinder"
        case .visual: "eye"
        case .report: "doc.text"
        }
    }

    func isVisible(in mode: ValidationMode) -> Bool {
        switch self {
        case .reference, .scannerCheck, .scannerAgain, .scans: mode == .scanner
        default: true
        }
    }

    var session: ValidationSessionPart {
        switch self {
        case .intro: .start
        case .reference, .scannerCheck: .scanner
        case .files, .printing: .printing
        case .scannerAgain, .scans, .visual, .report: .measuring
        }
    }
}

/// The sessions of the validation: each can be done on another day.
enum ValidationSessionPart: Int, CaseIterable, Identifiable {
    case start, scanner, printing, measuring
    var id: Int { rawValue }

    func title(in mode: ValidationMode) -> String {
        switch self {
        case .start: ""
        case .scanner: tr("Scanner, any day")
        case .printing: tr("Printing")
        case .measuring: mode == .scanner ? tr("Measuring, 24 h after printing")
                                          : tr("Comparing, 24 h after printing")
        }
    }
}

struct ValidationAssistantView: View {
    static let windowID = "validation"

    @Environment(AppSettings.self) var settings
    @Bindable var model: ValidationModel
    @State var step: ValidationStep? = .intro
    @State var colorCheckerScan: ScanImage?
    @State var colorCheckerThumbnail: CGImage?
    @State var againScan: ScanImage?
    @State var againThumbnail: CGImage?
    @State var confirmingReset = false
    @State var showingScannerHelp = false

    /// The model belongs to the app (one session, read from disk once at launch).
    init(model: ValidationModel, initialStep: ValidationStep = .intro) {
        self.model = model
        _step = State(initialValue: initialStep)
    }

    var steps: [ValidationStep] { ValidationStep.allCases.filter { $0.isVisible(in: model.data.mode) } }

    var body: some View {
        NavigationSplitView {
            List(selection: $step) {
                ForEach(sessions) { part in
                    let items = steps.filter { $0.session == part }
                    if part == .start {
                        ForEach(items) { stepRow($0) }
                    } else {
                        Section {
                            ForEach(items) { stepRow($0) }
                        } header: {
                            Text(trf("Session %d · %@", sessionNumber(part), part.title(in: model.data.mode)))
                                .lineLimit(1)
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 260)
            .scrollContentBackground(settings.theme.palette.paintsBackgrounds ? .hidden : .automatic)
            .background(settings.theme.palette.paintsBackgrounds ? settings.theme.palette.panelBackground : Color.clear)
        } detail: {
            VStack(spacing: 0) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        content(step ?? .intro)
                        navigation
                    }
                    .padding(24)
                    .frame(maxWidth: 820, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                statusBar
            }
            .background(settings.theme.palette.windowBackground)
        }
        .themed(settings.theme)
        .frame(minWidth: 860, minHeight: 600)
        .navigationTitle(tr("Print validation assistant"))
        .confirmationDialog(tr("Start a new validation session?"), isPresented: $confirmingReset) {
            Button(tr("Start again"), role: .destructive) {
                guard !model.isOccupied else { return }
                model.reset()
                colorCheckerScan = nil
                colorCheckerThumbnail = nil
                againScan = nil
                againThumbnail = nil
                step = .intro
            }
        } message: {
            Text(tr("The choices, results and notes of the current session are discarded. Exported files are not touched."))
        }
        .task { await model.updateReport() }
        .sheet(item: Binding(get: { model.sheetPrompt }, set: { if $0 == nil { model.answerSheetPrompt(print: false) } })) { prompt in
            SheetPromptView(prompt: prompt,
                            print: { model.answerSheetPrompt(print: true) },
                            stop: { model.answerSheetPrompt(print: false) })
                .themed(settings.theme)
        }
    }

    var sessions: [ValidationSessionPart] {
        ValidationSessionPart.allCases.filter { part in steps.contains { $0.session == part } }
    }

    func sessionNumber(_ part: ValidationSessionPart) -> Int {
        (sessions.filter { $0 != .start }.firstIndex(of: part) ?? 0) + 1
    }

    func stepRow(_ item: ValidationStep) -> some View {
        HStack {
            Label("\((steps.firstIndex(of: item) ?? 0) + 1). \(item.title)", systemImage: item.systemImage)
            Spacer()
            if isDone(item) {
                // Without a label VoiceOver reads the symbol as "Selected".
                // A green disc with a white tick drawn as shapes: the sidebar draws its row
                // symbols in one colour of its own, whatever colour they are given.
                Circle()
                    .fill(Color.green)
                    .frame(width: 15, height: 15)
                    .overlay(Image(systemName: "checkmark").font(.system(size: 8, weight: .heavy)).foregroundStyle(.white))
                    .accessibilityElement()
                    .accessibilityAddTraits(.isImage)
                    .accessibilityLabel(tr("Completed"))
            }
        }
        .tag(item)
    }

    func isDone(_ item: ValidationStep) -> Bool {
        model.isDone(item, profileChosen: settings.hasProfile)
    }

    // MARK: Layout helpers

    @ViewBuilder
    func content(_ step: ValidationStep) -> some View {
        Text(step.title).font(.title2.bold())
        switch step {
        case .intro: intro
        case .reference: reference
        case .files: files
        case .printing: printing
        case .scannerCheck: scannerCheck
        case .scannerAgain: scannerAgain
        case .scans: scans
        case .visual: visual
        case .report: reportView
        }
    }

    var navigation: some View {
        HStack {
            if let index = steps.firstIndex(of: step ?? .intro), index > 0 {
                Button(tr("Back")) { self.step = steps[index - 1] }
            }
            Spacer()
            if let index = steps.firstIndex(of: step ?? .intro), index < steps.count - 1 {
                if let reason = nextBlockedReason {
                    Text(reason).font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                }
                Button(tr("Next")) { self.step = steps[index + 1] }
                    .keyboardShortcut(.defaultAction)
                    .disabled(nextBlockedReason != nil)
            }
        }
        .padding(.top, 8)
    }

    /// Session 3: how long the prints have still to rest (24 hours after the last sheet).
    @ViewBuilder
    var restNotice: some View {
        if let rest = model.restUntil {
            if rest > Date() {
                Label(trf("The last sheet was printed on %@: scan the prints from %@, 24 hours after, when their colours have settled.",
                          (model.lastPrinted ?? Date()).formatted(date: .abbreviated, time: .shortened),
                          rest.formatted(date: .abbreviated, time: .shortened)), systemImage: "clock")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Label(trf("The prints have rested for 24 hours (the last sheet was printed on %@): they can be scanned.",
                          (model.lastPrinted ?? Date()).formatted(date: .abbreviated, time: .shortened)), systemImage: "checkmark.circle")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// Why Next is not available yet on this step (nil: it is).
    var nextBlockedReason: String? {
        guard step == .files else { return nil }
        if model.data.plan.isEmpty { return tr("Make the print order first (step 2).") }
        if model.data.exportedAt == nil { return tr("Export the files first (step 3).") }
        return nil
    }

    @ViewBuilder
    var statusBar: some View {
        if let warning = model.storageWarning {
            HStack(spacing: 8) {
                Label(warning, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                Spacer()
            }
            .font(.callout)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
        }
        if model.busy != nil || model.message != nil || model.errorMessage != nil {
            HStack(spacing: 8) {
                if let busy = model.busy {
                    ProgressView().controlSize(.small)
                    Text(busy)
                } else if let error = model.errorMessage {
                    Label(error, systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                } else if let message = model.message {
                    Label(message, systemImage: "checkmark.circle").foregroundStyle(.secondary)
                }
                Spacer()
            }
            .font(.callout)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .background(.bar)
        }
    }

    func paragraph(_ text: String) -> some View {
        Text(text).fixedSize(horizontal: false, vertical: true)
    }

    func note(_ text: String) -> some View {
        Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    // MARK: Introduction

    var intro: some View {
        VStack(alignment: .leading, spacing: 12) {
            paragraph(tr("This assistant checks with real prints whether the pre-correction improves the printed colour, which rendering intent prints best, and whether the printer's own Image Optimize stays out of the way. It follows the procedure the project uses for its validation."))
            paragraph(model.data.mode == .scanner
                      ? tr("It takes three sessions: the scanner check, on any day before printing; printing (about an hour); and measuring, at least 24 hours after printing, when the prints have settled. The assistant remembers where you are, so you can close it in between.")
                      : tr("It takes two sessions: printing (about an hour), and comparing at least 24 hours later, when the prints have settled. The assistant remembers where you are, so you can close it in between."))
            Picker(tr("How will you judge the prints?"), selection: Binding(get: { model.data.mode }, set: { model.setMode($0) })) {
                ForEach(ValidationMode.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.radioGroup)
            .disabled(model.isOccupied)
            note(model.data.mode == .scanner
                 ? tr("With a flatbed scanner and its ICC profile the prints are measured: the result is an estimate of the printed colours (not a spectrophotometer), good at telling the variants apart. You also need a physical ColorChecker to check the scanner.")
                 : tr("Without a scanner the corrected and original prints of the same pictures are compared by eye, side by side under neutral light, without knowing which is which."))
            if !settings.hasProfile {
                Label(tr("Choose the printer ICC profile in Settings first."), systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
            } else {
                Label(trf("Printer profile: %@", settings.activeProfileName), systemImage: "checkmark.circle").foregroundStyle(.secondary)
            }
            Button(tr("Start a new session…")) { confirmingReset = true }
                .disabled(model.isOccupied)
        }
    }
}

/// The printing checklist (Documentation/PHYSICAL_VALIDATION.md, Print session).
/// The record of the print session (the conditions that can change the result).
enum PrintChecklist {
    static var recordTemplate: String {
        [tr("Date:"), tr("Room temperature:"), tr("Paper and ink pack:"), tr("Printer firmware:"), tr("macOS version:"),
         tr("Print dialog options:"), tr("Notes (jams, colour casts, banding):")].joined(separator: "\n")
    }
}

/// Shows the ColorChecker scan; clicks place the four corner patches (in scan pixels) and the
/// grid of sampled patch centres is drawn on top.
struct CornerPicker: View {
    let image: CGImage
    let scanSize: CGSize
    @Binding var corners: [[Double]]
    let model: ColourTargetModel

    var body: some View {
        GeometryReader { geometry in
            let scale = min(geometry.size.width / scanSize.width, geometry.size.height / scanSize.height)
            let shown = CGSize(width: scanSize.width * scale, height: scanSize.height * scale)
            let origin = CGPoint(x: (geometry.size.width - shown.width) / 2, y: (geometry.size.height - shown.height) / 2)
            ZStack(alignment: .topLeading) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .frame(width: shown.width, height: shown.height)
                    .offset(x: origin.x, y: origin.y)
                Canvas { context, _ in
                    func view(_ p: CGPoint) -> CGPoint { CGPoint(x: origin.x + p.x * scale, y: origin.y + p.y * scale) }
                    if corners.count == 4 {
                        let centres = ScannerCheck.patchCentres(corners: corners.map { CGPoint(x: $0[0], y: $0[1]) }, model: model)
                        for c in centres {
                            let p = view(c)
                            context.stroke(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(.white), lineWidth: 2)
                            context.stroke(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)), with: .color(.black), lineWidth: 1)
                        }
                    }
                    for (index, corner) in corners.enumerated() {
                        let p = view(CGPoint(x: corner[0], y: corner[1]))
                        context.fill(Path(ellipseIn: CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)), with: .color(.red))
                        context.draw(Text("\(index + 1)").font(.caption.bold()).foregroundColor(.white), at: CGPoint(x: p.x + 12, y: p.y - 10))
                    }
                }
                .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { location in
                guard corners.count < 4 else { return }
                let x = (location.x - origin.x) / scale, y = (location.y - origin.y) / scale
                guard x >= 0, y >= 0, x < scanSize.width, y < scanSize.height else { return }
                corners.append([Double(x), Double(y)])
            }
        }
        .background(Color.black.opacity(0.15))
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }
}
