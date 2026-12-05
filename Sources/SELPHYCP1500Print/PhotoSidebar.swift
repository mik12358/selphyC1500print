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
                // A List without its own selection: the rows draw the selection in the theme's
                // colour (a neutral grey in the grey theme, never the blue accent next to a photo),
                // the List keeps the sidebar's margins and scrolling.
                ScrollViewReader { scroller in
                    List {
                        Section {
                            ForEach(photos, id: \.self) { url in
                                row(for: url)
                                    .id(url)
                                    .listRowInsets(EdgeInsets(top: Design.xxs, leading: Design.xs, bottom: Design.xxs, trailing: Design.xs))
                                    .listRowBackground(Color.clear)
                                    .listRowSeparator(.hidden)
                            }
                        } header: {
                            Text(trn(photos.count, one: "1 photo", other: "%d photos"))
                        }
                    }
                    .listStyle(.sidebar)
                    .scrollContentBackground(palette.paintsBackgrounds ? .hidden : .automatic)
                    .onChange(of: selection) { if let selection { scroller.scrollTo(selection) } }
                }
                .focusable()
                .focusEffectDisabled()
                .onMoveCommand(perform: move)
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
        // Icons only, as at the foot of the Finder's and Mail's sidebars: the column stays
        // narrow in every language; the names are in the help and for VoiceOver.
        HStack(spacing: Design.m) {
            Button(action: add) {
                Label(tr("Add images…"), systemImage: "plus")
            }
            .help(tr("Add photos (Command-O)"))
            Button(role: .destructive, action: clear) {
                Label(tr("Clear"), systemImage: "trash")
            }
            .disabled(photos.isEmpty)
            .help(tr("Remove every photo from the list (the files are not touched)"))
            Spacer()
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.borderless)
        .controlSize(.regular)
        .padding(.horizontal, Design.m)
        .padding(.vertical, Design.s)
        .overlay(alignment: .top) { Divider() }
    }

    /// The arrow keys move the selection through the list.
    private func move(_ direction: MoveCommandDirection) {
        guard let current = selection.flatMap(photos.firstIndex(of:)) else {
            if let first = photos.first { select(first) }
            return
        }
        switch direction {
        case .up where current > 0: select(photos[current - 1])
        case .down where current < photos.count - 1: select(photos[current + 1])
        default: break
        }
    }

    private func row(for url: URL) -> some View {
        let state = states[url] ?? .none
        let isSelected = url == selection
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
        .padding(Design.xs + 2)
        .background(
            RoundedRectangle(cornerRadius: Design.corner)
                .fill(isSelected ? palette.selection : Color.clear)
        )
        .contentShape(Rectangle())
        .onTapGesture { select(url) }
        .contextMenu {
            Button(tr("Remove from list")) { remove(url) }
        }
        .help(url.path)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { select(url) }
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
