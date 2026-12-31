import SwiftUI

/// The column with the photos (the sidebar of the main window): choosing one shows it in the
/// preview; each row tells whether its corrected copy is ready or must be made again.
struct PhotoSidebar: View {
    /// The corrected copy of a photo.
    enum CopyState: Equatable {
        /// `adjusted`: the photo's adjustments changed after its copy was made; `outdated`: the settings did.
        case none, ready, outdated, adjusted
    }

    let photos: [URL]
    let selection: URL?
    let states: [URL: CopyState]
    /// Each photo's pixels per inch on the sheet, when known (PrintResolution).
    var resolutions: [URL: Double] = [:]
    /// The photos that stay in the list but are not printed for now.
    var leftOut: Set<URL> = []
    /// The photos with adjustments of their own.
    var adjusted: Set<URL> = []
    /// Prints these photos again, or leaves them out.
    var setPrinted: ([URL], Bool) -> Void = { _, _ in }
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
                List {
                    Section {
                        ForEach(photos, id: \.self) { url in
                            row(for: url)
                                .listRowInsets(EdgeInsets(top: Design.xxs, leading: Design.xs, bottom: Design.xxs, trailing: Design.xs))
                                .listRowBackground(Color.clear)
                                .listRowSeparator(.hidden)
                        }
                    } header: {
                        Text(header)
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(palette.paintsBackgrounds ? .hidden : .automatic)
                // The arrow keys move through the photos, Delete removes one.
                .onMoveCommand(perform: move)
                .onDeleteCommand { if let selection { remove(selection) } }
            }
            footer
        }
        .background(palette.paintsBackgrounds ? palette.panelBackground : Color.clear, ignoresSafeAreaEdges: [])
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

    /// How many photos, and how many of them do not print: always in sight.
    private var header: String {
        let count = trn(photos.count, one: "1 photo", other: "%d photos")
        return leftOut.isEmpty ? count : count + " · " + trn(leftOut.count, one: "1 not printed", other: "%d not printed")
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
            Menu {
                Button(tr("Print all the photos")) { setPrinted(photos, true) }
                    .disabled(leftOut.isEmpty)
                Button(tr("Print none")) { setPrinted(photos, false) }
                    .disabled(leftOut.count == photos.count)
            } label: {
                Label(tr("Photos to print"), systemImage: "checklist")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(photos.isEmpty)
            .help(tr("Choose which photos of the list to print"))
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
        HStack(spacing: Design.xs) {
            Toggle(trf("Print %@ with the others", url.lastPathComponent),
                   isOn: Binding(get: { !leftOut.contains(url) }, set: { setPrinted([url], $0) }))
                .toggleStyle(.checkbox)
                .labelsHidden()
                .help(tr("Turned off, the photo stays in the list with its caption, frame and crop, but is not converted, saved or printed."))
            photo(url)
        }
    }

    private func photo(_ url: URL) -> some View {
        let state = states[url] ?? .none
        let isSelected = url == selection
        let isLeftOut = leftOut.contains(url)
        return HStack(spacing: Design.s) {
            ThumbnailView(url: url, side: Design.thumbnail)
                .opacity(isLeftOut ? 0.4 : 1)
            VStack(alignment: .leading, spacing: Design.xxs) {
                HStack(spacing: Design.xs) {
                    Text(url.lastPathComponent)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .foregroundStyle(isLeftOut ? .secondary : .primary)
                    if adjusted.contains(url) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help(tr("This photo has adjustments"))
                            .accessibilityLabel(tr("Adjusted"))
                    }
                }
                if isLeftOut { Text(tr("Left out of the print")).font(.caption).foregroundStyle(.secondary) }
                switch state {
                case .ready:
                    status(tr("Copy ready"), symbol: "checkmark", color: .green)
                case .outdated:
                    status(tr("Settings changed"), symbol: "arrow.triangle.2.circlepath", color: .orange)
                case .adjusted:
                    status(tr("Copy to update"), symbol: "slider.horizontal.3", color: .orange)
                        .help(tr("The adjustments changed after the copy was made: Print and Save make it again first."))
                case .none:
                    EmptyView()
                }
                if !isLeftOut, let ppi = resolutions[url], PrintResolution.isLow(ppi) {
                    status(trf("Low resolution: %d ppi", Int(ppi.rounded())), symbol: "exclamationmark", color: .orange)
                        .help(tr("The photo has fewer pixels than its place on the sheet: it is enlarged and prints softer."))
                }
            }
            .font(.callout)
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
            Button(isLeftOut ? tr("Print this photo") : tr("Do not print this photo")) { setPrinted([url], isLeftOut) }
            Divider()
            Button(tr("Remove from list")) { remove(url) }
        }
        .help(url.path)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        .accessibilityAction { select(url) }
        .accessibilityAction(named: tr("Remove from list")) { remove(url) }
    }

    /// A status under a file name: the symbol in colour, the words in the secondary text colour
    /// (coloured words were hard to read on the grey theme).
    private func status(_ text: String, symbol: String, color: Color) -> some View {
        HStack(spacing: Design.xs) {
            // A coloured disc drawn as a shape: the sidebar list draws row symbols in a colour
            // of its own.
            Circle()
                .fill(color)
                .frame(width: 11, height: 11)
                .overlay(Image(systemName: symbol).font(.system(size: 6, weight: .heavy)).foregroundStyle(.white))
                .accessibilityHidden(true)
            Text(text).font(.caption).foregroundStyle(Color.secondary)
        }
    }
}
