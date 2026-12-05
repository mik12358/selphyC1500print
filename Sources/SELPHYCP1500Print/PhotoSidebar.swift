import SwiftUI

/// The column with the photos (the sidebar of the main window): choosing one shows it in the
/// preview; each row tells whether its corrected copy is ready or must be made again.
struct PhotoSidebar: View {
    /// The corrected copy of a photo.
    enum CopyState: Equatable {
        case none, ready, outdated
    }

    let photos: [URL]
    let selection: URL?
    let states: [URL: CopyState]
    let select: (URL) -> Void
    let remove: (URL) -> Void
    let clear: () -> Void
    let add: () -> Void
    let drop: ([URL]) -> Bool

    @State private var isTargeted = false
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            if photos.isEmpty {
                emptyState
            } else {
                List(selection: Binding(get: { selection }, set: { if let url = $0 { select(url) } })) {
                    Section {
                        ForEach(photos, id: \.self) { url in
                            row(for: url).tag(url)
                        }
                    } header: {
                        Text(trn(photos.count, one: "1 photo", other: "%d photos"))
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(palette.paintsBackgrounds ? .hidden : .automatic)
                .contextMenu(forSelectionType: URL.self) { urls in
                    Button(tr("Remove from list")) { urls.forEach(remove) }
                }
                .onDeleteCommand { if let selection { remove(selection) } }
            }
            footer
        }
        .background(palette.paintsBackgrounds ? palette.panelBackground : Color.clear)
        .overlay {
            if isTargeted {
                RoundedRectangle(cornerRadius: Design.corner)
                    .strokeBorder(palette.highlight, lineWidth: 2)
                    .padding(Design.xs)
                    .allowsHitTesting(false)
            }
        }
        .dropDestination(for: URL.self) { urls, _ in drop(urls) } isTargeted: { isTargeted = $0 }
    }

    private var emptyState: some View {
        VStack(spacing: Design.s) {
            Image(systemName: "square.and.arrow.down.on.square")
                .accessibilityHidden(true)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
            Text(tr("Drop photos here"))
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            Text(tr("Originals are only read. Conversion creates new temporary images."))
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, Design.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// Add and clear, at the foot of the column as in the Finder's and Mail's sidebars.
    private var footer: some View {
        HStack(spacing: Design.s) {
            Button(action: add) {
                Label(tr("Add images…"), systemImage: "plus")
            }
            .help(tr("Add photos (Command-O)"))
            Spacer()
            Button(tr("Clear"), role: .destructive, action: clear)
                .disabled(photos.isEmpty)
                .help(tr("Remove every photo from the list (the files are not touched)"))
        }
        .buttonStyle(.borderless)
        .controlSize(.regular)
        .padding(.horizontal, Design.m)
        .padding(.vertical, Design.s)
        .overlay(alignment: .top) { Divider() }
    }

    private func row(for url: URL) -> some View {
        let state = states[url] ?? .none
        return HStack(spacing: Design.s) {
            ThumbnailView(url: url, side: Design.thumbnail)
            VStack(alignment: .leading, spacing: Design.xxs) {
                Text(url.lastPathComponent)
                    .lineLimit(1)
                    .truncationMode(.middle)
                switch state {
                case .ready:
                    Label(tr("Corrected copy ready"), systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                case .outdated:
                    Label(tr("Settings changed"), systemImage: "arrow.triangle.2.circlepath")
                        .foregroundStyle(.orange)
                case .none:
                    EmptyView()
                }
            }
            .font(.callout)
            .labelStyle(SmallStatusLabelStyle())
            Spacer(minLength: 0)
        }
        .padding(.vertical, Design.xxs)
        .help(url.path)
        .accessibilityElement(children: .combine)
        .accessibilityAction(named: tr("Remove from list")) { remove(url) }
    }
}

/// A status under a file name: small symbol and caption.
private struct SmallStatusLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Design.xs) {
            configuration.icon.font(.caption2)
            configuration.title.font(.caption).foregroundStyle(.secondary)
        }
    }
}
