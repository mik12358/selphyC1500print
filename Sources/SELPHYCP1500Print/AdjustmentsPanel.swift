import AppKit
import SwiftUI

/// The adjustments of the photo on screen (2.3), at the top of the inspector, and the window that makes its test sheet. The
/// window and what is said of the sheet stay when another photo comes on screen meanwhile (one received with AirDrop, say).
struct AdjustmentsPanel: View {
    let photo: URL
    let photos: [URL]
    let analysis: PreviewAnalysis

    @Environment(AppSettings.self) private var settings
    /// Prints the test sheets; absent where the panel is shown on its own, in the tests.
    @Environment(PrintQueueModel.self) private var queue: PrintQueueModel?
    @State private var testSheet: Request?
    @State private var report: Report?

    /// The photo a test sheet is made of, as it was adjusted then.
    private struct Request: Identifiable {
        let id = UUID()
        var photo: URL
        var adjustments: PhotoAdjustments
    }

    struct Report {
        var photo: URL
        var message: PrintReport.Message

        /// What to say of it next to `shown`: a sheet that went well only by its own photo, a problem always, as long as its
        /// photo is in the list.
        func text(nextTo shown: URL, in photos: [URL]) -> String? {
            if photo == shown { return message.text }
            guard photos.contains(photo) else { return nil }
            return message.kind == .warning || message.kind == .error ? photo.lastPathComponent + ": " + message.text : nil
        }
    }

    private var message: PrintReport.Message? {
        guard let report, let text = report.text(nextTo: photo, in: photos) else { return nil }
        return PrintReport.Message(text: text, kind: report.message.kind)
    }

    private var makeTestSheet: (() -> Void)? {
        guard queue != nil else { return nil }
        return { testSheet = Request(photo: photo, adjustments: PhotoEdits.shared.adjustments(of: photo)) }
    }

    var body: some View {
        PhotoAdjustmentsControls(photo: photo, photos: photos, analysis: analysis, message: message, makeTestSheet: makeTestSheet)
            // Another photo: what was being typed is not for it.
            .id(photo)
            .sheet(item: $testSheet) { request in
                if let queue {
                    TestSheetView(photo: request.photo, adjustments: request.adjustments, queue: queue) { message in
                        report = message.map { Report(photo: request.photo, message: $0) }
                    }
                    .environment(settings)
                }
            }
    }
}

/// A view of its own: while a slider moves only this and the preview draw again. The sliders are plain grey: coloured tracks
/// next to the photo would mislead the eye that is judging its colours.
private struct PhotoAdjustmentsControls: View {
    let photo: URL
    let photos: [URL]
    let analysis: PreviewAnalysis
    /// How the last test sheet went.
    let message: PrintReport.Message?
    let makeTestSheet: (() -> Void)?

    @AppStorage("adjustmentsOpen") private var isOpen = true
    @Environment(AppSettings.self) private var settings
    @State private var asksToReplace = false
    @GestureState private var holding = false

    private var edits: PhotoEdits { .shared }
    private var adjustments: PhotoAdjustments { edits.adjustments(of: photo) }

    var body: some View {
        VStack(alignment: .leading, spacing: Design.s) {
            HStack(spacing: Design.s) {
                Button { isOpen.toggle() } label: {
                    HStack(spacing: Design.xs) {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                            .rotationEffect(.degrees(isOpen ? 90 : 0))
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        SectionTitle(text: tr("Adjustments"))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityValue(isOpen ? tr("Shown") : tr("Hidden"))
                Spacer(minLength: 0)
                if !isOpen, !adjustments.isNone {
                    Image(systemName: "slider.horizontal.3")
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(tr("Adjusted"))
                }
                if isOpen { commands }
            }
            if isOpen {
                caption(tr("Only for this photo, before the conversion for the printer. The file is not changed."))
                group(tr("Tones"), PhotoAdjustments.Control.tones)
                group(tr("Colour"), PhotoAdjustments.Control.colours)
                // One under the other where the words of the language are too long for one line.
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 0) {
                        withoutButton
                        Spacer(minLength: Design.s)
                        resetButton
                    }
                    VStack(alignment: .leading, spacing: Design.s) {
                        withoutButton
                        resetButton
                    }
                }
                .controlSize(.small)
                testSheet
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .alert(tr("Replace the adjustments of the other photos?"), isPresented: $asksToReplace) {
            Button(tr("Replace")) { edits.apply(from: photo, to: photos) }
            Button(tr("Cancel"), role: .cancel) {}
        } message: {
            Text(trn(edits.replaced(applying: photo, to: photos),
                     one: "1 other photo has adjustments of its own: they would be lost.",
                     other: "%d other photos have adjustments of their own: they would be lost."))
        }
        .onChange(of: holding) { _, holding in analysis.showsUnadjusted = holding }
        // Released where the window cannot see it: the photo must not stay without its adjustments.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in analysis.showsUnadjusted = false }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { _ in analysis.showsUnadjusted = false }
        .onDisappear { analysis.showsUnadjusted = false }
    }

    /// Makes a sheet with four versions of the photo and, once there is one, takes the number chosen on paper.
    @ViewBuilder
    private var testSheet: some View {
        if let test = edits.testSheet(of: photo) {
            VStack(alignment: .leading, spacing: Design.xs) {
                Text(trf("Test sheet of %@", test.made.localized(date: .abbreviated, time: .shortened)))
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                Picker(tr("The best number"), selection: Binding(get: { test.versions.firstIndex(of: adjustments) }, set: { index in
                    if let index { edits.set(test.versions[index], for: photo) }
                })) {
                    ForEach(test.versions.indices, id: \.self) { Text("\($0 + 1)").tag(Int?.some($0)) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .help(test.versions.indices.map { "\($0 + 1): \(test.label($0))" }.joined(separator: "\n"))
                caption(tr("The number you choose replaces all the adjustments of this photo."))
                if !test.isMade(intent: settings.renderingIntent, blackPointCompensation: settings.blackPointCompensation, profile: settings.activeProfileName) {
                    caption(tr("The rendering intent, the black point compensation or the printer profile has changed since: the photo will not print as on the test sheet."))
                }
            }
        }
        if let makeTestSheet {
            Button(tr("Test sheet…"), action: makeTestSheet)
                .controlSize(.small)
                .disabled(!settings.hasProfile)
                .help(tr("Prints four versions of this photo on one Postcard, to choose the adjustments on paper"))
        }
        if let message { StatusLine(text: message.text, kind: message.kind).font(.caption) }
    }

    private var commands: some View {
        Menu {
            Button(tr("Copy the adjustments")) { edits.copy(from: photo) }
                .disabled(adjustments.isNone)
            Button(tr("Paste the adjustments")) { if let copied = edits.copied { edits.set(copied, for: photo) } }
                .disabled(edits.copied == nil)
            Divider()
            Button(tr("Apply to all the photos")) {
                if edits.replaced(applying: photo, to: photos) > 0 { asksToReplace = true } else { edits.apply(from: photo, to: photos) }
            }
            .disabled(photos.count < 2)
        } label: {
            Label(tr("More"), systemImage: "ellipsis.circle").labelStyle(.iconOnly)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(tr("Copy, paste or apply these adjustments to the other photos"))
    }

    private var resetButton: some View {
        Button(tr("Reset all")) { edits.set(.none, for: photo) }
            .disabled(adjustments.isNone)
    }

    /// Shows the photo without its adjustments for as long as it is pressed.
    private var withoutButton: some View {
        Label(tr("Hold: without"), systemImage: "eye")
            .fixedSize()
            .padding(.horizontal, Design.s)
            .padding(.vertical, Design.xxs)
            .background(RoundedRectangle(cornerRadius: Design.corner / 2).fill(Color.secondary.opacity(analysis.showsUnadjusted ? 0.4 : 0.18)))
            .foregroundStyle(adjustments.isNone ? .tertiary : .primary)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).updating($holding) { _, holding, _ in holding = true }, including: adjustments.isNone ? .none : .all)
            .help(tr("Keep it pressed to see the photo without its adjustments"))
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { analysis.showsUnadjusted.toggle() }
    }

    private func group(_ title: String, _ controls: [PhotoAdjustments.Control]) -> some View {
        VStack(alignment: .leading, spacing: Design.s) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(controls) { AdjustmentRow(control: $0, photo: photo) }
        }
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

/// One control: its name, its value (to read or to type), and the slider over the whole width.
private struct AdjustmentRow: View {
    let control: PhotoAdjustments.Control
    let photo: URL

    /// What is being typed; nil: the value as it is.
    @State private var typed: String?
    /// The value before typing began, for a text that is not a number.
    @State private var before = 0
    /// The value is a field only once it is clicked: a field always there would take the keyboard when the window opens.
    @State private var isField = false
    @FocusState private var isTyping: Bool

    private var value: Int { PhotoEdits.shared.adjustments(of: photo)[control] }
    private var shown: String {
        control.text(value, decimalSeparator: Localizer.shared.language.locale.decimalSeparator ?? ".")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Design.xs) {
                Text(control.title)
                    .font(.callout)
                    .onTapGesture(count: 2, perform: reset)
                Spacer(minLength: Design.xs)
                Button(action: reset) { Image(systemName: "arrow.uturn.backward").font(.caption) }
                    .buttonStyle(.borderless)
                    .opacity(value == 0 ? 0 : 1)
                    .disabled(value == 0)
                    .help(tr("Back to 0 (or double-click the name)"))
                    .accessibilityLabel(trf("Reset: %@", control.title))
                if isField {
                    TextField(control.title, text: Binding(get: { typed ?? shown }, set: enter))
                        .labelsHidden()
                        .textFieldStyle(.plain)
                        .font(.callout.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                        .frame(width: 44)
                        .focused($isTyping)
                        .onAppear { isTyping = true }
                        .onSubmit { commit(); isField = false }
                        .onChange(of: isTyping) { _, typing in if !typing { commit(); isField = false } }
                } else {
                    Button { isField = true } label: {
                        Text(shown).font(.callout.monospacedDigit()).frame(width: 44, alignment: .trailing).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(control.title)
                    .accessibilityValue(shown)
                }
                if control == .exposure { Text(verbatim: "EV").font(.callout).foregroundStyle(.secondary) }
            }
            Slider(value: Binding(get: { Double(value) }, set: { set(Int($0.rounded())) }),
                   in: Double(-control.limit)...Double(control.limit)) { Text(control.title) }
                .labelsHidden()
                .controlSize(.small)
                .tint(.gray)
                .accessibilityLabel(control.title)
                .accessibilityValue(control == .exposure ? shown + " EV" : shown)
        }
        .help(control.explanation)
        // *Reset all*, *Paste* or the number of a test sheet chosen while a value is being typed: what was typed no longer holds.
        .onChange(of: value) { _, value in
            if let typed, !control.isTyped(typed, value: value, before: before) { self.typed = nil }
        }
    }

    private func set(_ value: Int) {
        typed = nil
        PhotoEdits.shared.set(value, of: control, for: photo)
    }

    private func reset() { set(0) }

    /// What is typed is the value at once: *Print* clicked, or chosen from the menu, does not end the typing first, and would
    /// print without it. Anything that is not a number leaves the value there was.
    private func enter(_ text: String) {
        if typed == nil {
            // The field also writes its own text back, untouched.
            guard text != shown else { return }
            before = value
        }
        typed = text
        PhotoEdits.shared.set(control.value(from: text) ?? before, of: control, for: photo)
    }

    /// From here on the field shows the value as it was understood.
    private func commit() { typed = nil }
}

extension PhotoAdjustments {
    /// The controls moved, in words: "Exposure +0.3 EV, Contrast \u{2212}25".
    var summary: String {
        let separator = Localizer.shared.language.locale.decimalSeparator ?? "."
        return Control.allCases.filter { self[$0] != 0 }
            .map { "\($0.title) \($0.text(self[$0], decimalSeparator: separator))" + ($0 == .exposure ? " EV" : "") }
            .joined(separator: ", ")
    }
}

extension PhotoAdjustments.Control {
    var title: String {
        switch self {
        case .exposure: tr("Exposure")
        case .contrast: tr("Contrast")
        case .highlights: tr("Highlights")
        case .midtones: tr("Midtones")
        case .shadows: tr("Shadows")
        case .temperature: tr("Temperature")
        case .tint: tr("Tint")
        case .vibrance: tr("Vibrance")
        }
    }

    var explanation: String {
        switch self {
        case .exposure: tr("More or less light on the whole photo, in EV (stops). When it goes up, white stays white.")
        case .contrast: tr("Lights and darks further apart or closer, around the photo's own mean lightness.")
        case .highlights: tr("Only the light tones: to the left it brings back detail in skies and light clothes.")
        case .midtones: tr("The brightness of the middle tones; white and black stay where they are.")
        case .shadows: tr("Only the dark tones: to the right it opens them up.")
        case .temperature: tr("To the right warmer (yellower), to the left colder (bluer). White stays the white of the paper.")
        case .tint: tr("To the right towards magenta, to the left towards green: for a colour cast.")
        case .vibrance: tr("Livelier or duller colours: dull ones change most, skin and greys least.")
        }
    }
}
