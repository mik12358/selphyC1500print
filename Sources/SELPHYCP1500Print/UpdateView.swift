import AppKit
import SwiftUI

/// The "Software Update" window: the result of a check, the release notes of every newer
/// release, and a button that downloads the new version's zip (nothing is installed by itself).
struct UpdateView: View {
    static let windowID = "software-update"

    @Environment(AppSettings.self) private var settings
    @Environment(UpdateChecker.self) private var updates
    @Environment(\.dismissWindow) private var dismissWindow

    var body: some View {
        VStack(alignment: .leading, spacing: Design.l) {
            HStack(alignment: .top, spacing: Design.l) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: Design.xs) {
                    Text(title)
                        .font(.title2.weight(.semibold))
                    if let subtitle {
                        Text(subtitle)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 0)
            }
            switch updates.status {
            case .idle, .checking:
                HStack(spacing: Design.s) {
                    ProgressView().controlSize(.small)
                    Text(tr("Checking for updates…"))
                }
                HStack {
                    Spacer()
                    Button(tr("Close")) { close() }
                        .keyboardShortcut(.cancelAction)
                }
            case .upToDate:
                HStack {
                    Spacer()
                    Button(tr("OK")) { close() }
                        .keyboardShortcut(.defaultAction)
                }
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button(tr("Close")) { close() }
                        .keyboardShortcut(.cancelAction)
                    Button(tr("Try Again")) { Task { await updates.checkNow() } }
                        .keyboardShortcut(.defaultAction)
                }
            case .available:
                if let offer = updates.offer {
                    notes(offer)
                    downloadArea(offer)
                }
            }
        }
        .padding(Design.xl)
        .frame(width: 600)
        .fixedSize(horizontal: false, vertical: true)
        .background(settings.theme.palette.paintsBackgrounds ? settings.theme.palette.windowBackground : Color.clear)
        .themed(settings.theme)
    }

    private var title: String {
        switch updates.status {
        case .idle, .checking: tr("Software Update")
        case .upToDate: tr("SELPHY CP1500 Print is up to date")
        case .failed: tr("The check for updates did not succeed")
        case .available: tr("A new version of SELPHY CP1500 Print is available")
        }
    }

    private var subtitle: String? {
        let current = updates.currentVersion?.description ?? "—"
        switch updates.status {
        case .idle, .checking, .failed: return nil
        case .upToDate: return trf("Version %@ is the newest one published.", current)
        case .available:
            guard let offer = updates.offer else { return nil }
            return trf("Version %@ is out; you have version %@. What changed:", offer.latestVersion.description, current)
        }
    }

    private func notes(_ offer: UpdateOffer) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Design.m) {
                ForEach(offer.releases) { release in
                    VStack(alignment: .leading, spacing: Design.xs) {
                        HStack(alignment: .firstTextBaseline) {
                            Text(trf("Version %@", release.version?.description ?? release.tagName))
                                .font(.headline)
                            if let date = release.publishedAt {
                                Text(date.formatted(date: .long, time: .omitted))
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Link(tr("On GitHub"), destination: release.htmlURL)
                                .font(.caption)
                        }
                        ForEach(Array(ReleaseNotes.blocks(release.body ?? "").enumerated()), id: \.offset) { _, block in
                            switch block {
                            case .heading(let text):
                                Text(ReleaseNotes.attributed(text))
                                    .font(.subheadline.weight(.semibold))
                                    .padding(.top, Design.xs)
                            case .bullet(let text):
                                HStack(alignment: .firstTextBaseline, spacing: Design.s) {
                                    Text(verbatim: "•")
                                    Text(ReleaseNotes.attributed(text))
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            case .paragraph(let text):
                                Text(ReleaseNotes.attributed(text))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    .textSelection(.enabled)
                }
            }
            .padding(Design.m)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: 260)
        .background(RoundedRectangle(cornerRadius: Design.corner).fill(.background.opacity(0.5)))
        .overlay(RoundedRectangle(cornerRadius: Design.corner).stroke(.separator))
    }

    @ViewBuilder
    private func downloadArea(_ offer: UpdateOffer) -> some View {
        switch updates.download {
        case .none:
            Text(tr("Nothing is installed by itself: the button downloads the new version's zip to your Downloads folder."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Button(tr("Skip This Version")) {
                    updates.skipOffer()
                    close()
                }
                Spacer()
                Button(tr("Later")) { close() }
                    .keyboardShortcut(.cancelAction)
                Button(trf("Download %@", offer.latestVersion.description)) { Task { await updates.downloadOffer() } }
                    .keyboardShortcut(.defaultAction)
            }
        case .running(let fraction):
            ProgressView(value: fraction) {
                Text(trf("Downloading %@…", offer.latest.appZip?.name ?? offer.latest.tagName))
            }
        case .finished(let url):
            Label(trf("Downloaded to %@: %@", url.deletingLastPathComponent().lastPathComponent, url.lastPathComponent),
                  systemImage: "checkmark.circle")
                .foregroundStyle(.green)
            Text(tr("To update, quit SELPHY CP1500 Print, open the zip and move the new app to the Applications folder, replacing the old one. Your settings are kept. The first time, right-click the new app and choose Open."))
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button(tr("Close")) { close() }
                    .keyboardShortcut(.cancelAction)
                Button(tr("Show in Finder")) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                    .keyboardShortcut(.defaultAction)
            }
        case .failed(let message):
            Label(trf("The download did not succeed: %@", message), systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                Link(tr("Open the release page"), destination: offer.latest.htmlURL)
                Spacer()
                Button(tr("Close")) { close() }
                    .keyboardShortcut(.cancelAction)
                Button(tr("Try Again")) { Task { await updates.downloadOffer() } }
                    .keyboardShortcut(.defaultAction)
            }
        }
    }

    private func close() {
        dismissWindow(id: Self.windowID)
    }
}

/// The automatic check at launch: opens the Software Update window when there is a new release.
struct AutomaticUpdateCheck: ViewModifier {
    let updates: UpdateChecker
    @Environment(\.openWindow) private var openWindow

    func body(content: Content) -> some View {
        content.task {
            if UpdateCheck.isAvailable, await updates.checkIfDue() { openWindow(id: UpdateView.windowID) }
        }
    }
}

/// SELPHY CP1500 Print > Check for Updates…
struct UpdateCommands: Commands {
    let updates: UpdateChecker
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(after: .appInfo) {
            if UpdateCheck.isAvailable {
                Button(tr("Check for Updates…")) {
                    openWindow(id: UpdateView.windowID)
                    Task { await updates.checkNow() }
                }
            }
        }
    }
}
