import SwiftUI

/// "On the printer", in the inspector under the paper: what the SELPHY's own menu is set to. Image
/// Optimize stands out when it is on, because it changes the corrected colours.
struct PrinterSettingsBox: View {
    let reader: PrinterSettingsReader

    var body: some View {
        VStack(alignment: .leading, spacing: Design.xs) {
            Text(tr("On the printer")).font(.callout)
            VStack(alignment: .leading, spacing: Design.xs) {
                content
            }
            .padding(Design.s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: Design.corner))
        }
        .help(tr("Set in the printer's own menu: the app reads these settings over the network and cannot change them."))
        .task { await reader.follow() }
        // Back from the printer's menu: the new setting shows at once.
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            Task { await reader.read() }
        }
    }

    @ViewBuilder private var content: some View {
        switch reader.state {
        case .checking:
            caption(tr("Reading…"))
        case .read(let menu, _):
            row("Image Optimize", menu.imageOptimize.map { $0 ? tr("On") : tr("Off") }, stands: menu.imageOptimize == true)
            if menu.imageOptimize == true {
                caption(tr("It changes the corrected colours: switch it off on the printer (Setup > Print settings)."))
            }
            row(tr("Print Finish"), menu.finish?.title)
            if let finish = menu.finish, finish != .glossy {
                caption(tr("Not verified yet: whether this finish also applies to prints from the Mac."))
            }
        case .unavailable(let reason):
            Text(tr("Not available")).font(.callout).foregroundStyle(.secondary)
            caption(reason.explanation)
        }
    }

    private func row(_ name: String, _ value: String?, stands: Bool = false) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Design.s) {
            Text(verbatim: name)
            Spacer(minLength: Design.s)
            if stands {
                Image(systemName: MessageKind.warning.symbol)
                    .foregroundStyle(MessageKind.warning.color)
                    .accessibilityHidden(true)
            }
            Text(value ?? tr("Unknown"))
                .fontWeight(stands ? .semibold : .regular)
                .foregroundStyle(stands ? MessageKind.warning.color : .secondary)
        }
        .font(.callout)
        .accessibilityElement(children: .combine)
    }

    private func caption(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }
}

extension CPNP.Finish {
    var title: String {
        switch self {
        case .glossy: tr("Glossy")
        case .semiGloss: tr("Semi-gloss")
        case .satin: tr("Satin")
        }
    }
}

extension PrinterSettingsReader.Reason {
    var explanation: String {
        switch self {
        case .noPrinter: tr("No SELPHY among the printers of this Mac.")
        case .usb: tr("These settings can be read over Wi-Fi, not over USB. Printing works as usual.")
        case .noAnswer:
            // The permission for the local network came with macOS 15: before it there is no such page in System Settings.
            if #available(macOS 15, *) {
                tr("The printer does not answer: it may be off or asleep, or the app may not use the local network (System Settings > Privacy & Security > Local Network). Printing works as usual.")
            } else {
                tr("The printer does not answer: it may be off or asleep. Printing works as usual.")
            }
        }
    }
}

/// Before a sheet of the validation assistant: whether the printer is set as that sheet needs.
struct SheetSettingCheck: View {
    let reader: PrinterSettingsReader
    /// The Image Optimize setting the sheet needs.
    let needed: Bool

    var body: some View {
        let message = Self.message(for: reader.state, needed: needed)
        Label(message.text, systemImage: message.kind.symbol)
            .foregroundStyle(message.kind.color)
            .font(.callout.weight(message.kind == .warning ? .medium : .regular))
            .fixedSize(horizontal: false, vertical: true)
            // Read often: the user is at the printer, changing it.
            .task { await reader.follow(every: .seconds(2)) }
    }

    static func message(for state: PrinterSettingsReader.State, needed: Bool) -> (text: String, kind: MessageKind) {
        switch state {
        case .checking:
            (tr("Reading the printer's setting…"), .progress)
        case .read(let menu, _):
            switch menu.imageOptimize {
            case needed?: (tr("Checked: the printer is set like this."), .success)
            case true?: (tr("On the printer it is still ON: switch it off before printing."), .warning)
            case false?: (tr("On the printer it is still OFF: switch it on before printing."), .warning)
            case nil: (tr("The printer's setting cannot be read from here: check it on its screen."), .info)
            }
        case .unavailable:
            (tr("The printer's setting cannot be read from here: check it on its screen."), .info)
        }
    }
}
