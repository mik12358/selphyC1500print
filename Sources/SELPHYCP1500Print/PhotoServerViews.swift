import SwiftUI
import PhotoServerClient

/// What the main window's sidebar lists: the photos to print or the library of a photo server.
enum SidebarSource: String, CaseIterable, Identifiable {
    case print, photoPrism, immich

    var id: String { rawValue }

    var title: String {
        switch self {
        case .print: tr("To print")
        case .photoPrism, .immich: service?.name ?? ""
        }
    }

    /// The server it lists (nil: the photos to print).
    var service: PhotoService? {
        switch self {
        case .print: nil
        case .photoPrism: .photoPrism
        case .immich: .immich
        }
    }
}

/// Opens Settings on a given tab (a photo server's, from the sidebar).
@MainActor
@Observable
final class SettingsNavigation {
    static let shared = SettingsNavigation()
    /// The tab to show when Settings opens (or is already open); taken by SettingsView.
    var requested: SettingsView.Tab?
}

// MARK: Sidebar

/// A photo server's albums in the sidebar: every photo, the photos marked, then the albums with
/// their cover, date and number of photos, searched by name and sorted by date or name.
struct PhotoServerSidebar: View {
    @Bindable var library: PhotoServerLibrary
    let openSettings: () -> Void
    @Environment(AppSettings.self) private var settings
    @Environment(\.palette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            if library.connection == .notSet {
                notSet
            } else {
                // Searched and sorted once per drawing (the list and its header).
                let albums = library.listedAlbums
                searchBar
                List {
                    Section {
                        row(.all, title: tr("All photos"), symbol: "photo.on.rectangle", detail: nil)
                        row(.marked, title: tr("Marked photos"), symbol: "checkmark.circle",
                            detail: library.marked.isEmpty ? nil : String(library.marked.count))
                    }
                    Section {
                        ForEach(albums) { album in
                            albumRow(album)
                        }
                    } header: {
                        Text(library.albumSearch.isEmpty
                             ? trn(library.catalogue.albums.count, one: "1 album", other: "%d albums")
                             : trf("%d of %d albums", albums.count, library.catalogue.albums.count))
                    }
                }
                .listStyle(.sidebar)
                .scrollContentBackground(palette.paintsBackgrounds ? .hidden : .automatic)
                footer
            }
        }
        .background(palette.paintsBackgrounds ? palette.panelBackground : Color.clear, ignoresSafeAreaEdges: [])
    }

    private var notSet: some View {
        VStack(spacing: Design.s) {
            Image(systemName: "photo.stack")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(library.service.connectTitle)
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
            Text(library.service.connectHint)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
            Button(library.service.settingsTitle, action: openSettings)
        }
        .padding(.horizontal, Design.l)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var searchBar: some View {
        HStack(spacing: Design.xs) {
            HStack(spacing: Design.xs) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                TextField(tr("Search albums"), text: $library.albumSearch)
                    .textFieldStyle(.plain)
                if !library.albumSearch.isEmpty {
                    Button { library.albumSearch = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.borderless)
                        .foregroundStyle(.secondary)
                        .help(tr("Clear the search"))
                }
            }
            .padding(.horizontal, Design.s)
            .padding(.vertical, Design.xs + 1)
            .background(RoundedRectangle(cornerRadius: 6).fill(Color.primary.opacity(0.06)))
            Menu {
                Picker(tr("Sort albums"), selection: Binding(get: { settings.albumOrder(of: library.service) },
                                                             set: { settings.setAlbumOrder($0, of: library.service) })) {
                    Text(tr("By date, newest first")).tag(PhotoServerAlbumOrder.date)
                    Text(tr("By name")).tag(PhotoServerAlbumOrder.name)
                }
                .pickerStyle(.inline)
            } label: {
                Image(systemName: "arrow.up.arrow.down")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help(tr("Sort albums"))
        }
        .padding(.horizontal, Design.m)
        .padding(.vertical, Design.s)
    }

    private func row(_ browse: PhotoServerLibrary.Browse, title: String, symbol: String, detail: String?) -> some View {
        let selected = library.browse == browse
        return HStack(spacing: Design.s) {
            Image(systemName: symbol)
                .frame(width: 22)
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Text(title)
            Spacer(minLength: 0)
            if let detail {
                Text(detail).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, Design.xs)
        .padding(.horizontal, Design.xs + 2)
        .background(RoundedRectangle(cornerRadius: Design.corner).fill(selected ? palette.selection : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { library.browse = browse }
        .listRowInsets(EdgeInsets(top: 1, leading: Design.xs, bottom: 1, trailing: Design.xs))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private func albumRow(_ album: ServerAlbum) -> some View {
        let selected = library.browse == .album(album.uid)
        let date = library.date(of: album)
        return HStack(spacing: Design.s) {
            PhotoServerCover(library: library, hash: album.thumb, side: Design.thumbnail)
            VStack(alignment: .leading, spacing: Design.xxs) {
                Text(album.title).lineLimit(2)
                Text([date.map { PhotoServerFormat.day($0, style: .abbreviated) }, trn(album.photoCount, one: "1 photo", other: "%d photos")]
                    .compactMap { $0 }.joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .font(.callout)
            Spacer(minLength: 0)
        }
        .padding(Design.xs + 2)
        .background(RoundedRectangle(cornerRadius: Design.corner).fill(selected ? palette.selection : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture { library.browse = .album(album.uid) }
        .listRowInsets(EdgeInsets(top: Design.xxs, leading: Design.xs, bottom: Design.xxs, trailing: Design.xs))
        .listRowBackground(Color.clear)
        .listRowSeparator(.hidden)
        .help(album.title)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isButton, .isSelected] : .isButton)
    }

    private var footer: some View {
        HStack(spacing: Design.s) {
            switch library.connection {
            case .connecting:
                ProgressView().controlSize(.small)
                Text(tr("Connecting…")).font(.caption).foregroundStyle(.secondary)
            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                Text(message).font(.caption).foregroundStyle(.secondary).lineLimit(3).help(message)
            case .connected:
                if let read = library.datesRead {
                    ProgressView(value: Double(read.done), total: Double(max(1, read.total))).frame(width: 50)
                    Text(trf("Reading album dates: %d of %d", read.done, read.total)).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(trn(library.marked.count, one: "1 photo marked", other: "%d photos marked"))
                        .font(.caption).foregroundStyle(.secondary)
                }
            case .notSet:
                EmptyView()
            }
            Spacer(minLength: 0)
            Button { library.refresh() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .help(tr("Read the albums again"))
                .disabled(library.connection == .connecting)
            Button(action: openSettings) { Image(systemName: "gearshape") }
                .buttonStyle(.borderless)
                .help(library.service.settingsTitle)
        }
        .padding(.horizontal, Design.m)
        .padding(.vertical, Design.s)
        .overlay(alignment: .top) { Divider() }
    }
}

/// Dates as the photo servers' views show them: the camera's local time, never moved to another zone.
enum PhotoServerFormat {
    static func day(_ date: Date, style: Date.FormatStyle.DateStyle) -> String {
        var format = Date.FormatStyle(date: style, time: .omitted)
        format.timeZone = TimeZone(identifier: "UTC")!
        format.locale = Localizer.shared.language.locale
        return date.formatted(format)
    }

    static func dayHeader(_ date: Date) -> String {
        var format = Date.FormatStyle().weekday(.wide).day().month(.wide).year()
        format.timeZone = TimeZone(identifier: "UTC")!
        format.locale = Localizer.shared.language.locale
        return date.formatted(format)
    }

    static func time(_ date: Date) -> String {
        var format = Date.FormatStyle(date: .omitted, time: .shortened)
        format.timeZone = TimeZone(identifier: "UTC")!
        format.locale = Localizer.shared.language.locale
        return date.formatted(format)
    }

    /// When a sheet was printed: a moment, shown in this Mac's time zone.
    static func printed(_ date: Date) -> String {
        trf("Printed on %@", date.formatted(Date.FormatStyle(date: .abbreviated, time: .omitted).locale(Localizer.shared.language.locale)))
    }
}

/// An album cover (a square tile).
struct PhotoServerCover: View {
    let library: PhotoServerLibrary
    let hash: String
    let side: CGFloat

    var body: some View {
        PhotoServerImage(library: library, hash: hash, size: .cover, contentMode: .fill)
            .frame(width: side, height: side)
            .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

/// A thumbnail of the server (from the cache when there).
struct PhotoServerImage: View {
    let library: PhotoServerLibrary
    let hash: String
    let size: ThumbnailSize
    var contentMode: ContentMode = .fit
    /// The picture loaded, with its key: in the larger view the arrows change the photo, and the
    /// one before must not stay on screen while the next one is read.
    @State private var loaded: (key: String, image: CGImage)?

    private var key: String { PhotoServerThumbnails.key(hash, size) }

    /// Loads again when the connection comes (or changes).
    private struct Load: Equatable {
        var key: String
        var revision: Int
    }

    var body: some View {
        ZStack {
            Rectangle().fill(Color.gray.opacity(0.18))
            if let image = loaded.flatMap({ $0.key == key ? $0.image : nil }) ?? library.thumbnails.cached(key) {
                Image(decorative: image, scale: 1)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: contentMode)
            } else if hash.isEmpty {
                Image(systemName: "photo").foregroundStyle(.tertiary).accessibilityHidden(true)
            }
        }
        .task(id: Load(key: key, revision: library.thumbnailRevision)) {
            guard !hash.isEmpty, let server = library.server else { return }
            let key = key
            let image = await library.thumbnails.image(hash, size: size, server: server)
            if !Task.isCancelled { loaded = image.map { (key, $0) } }
        }
    }
}

// MARK: Browser

/// The photos of the album chosen (or all, or the marked ones), by the day they were taken: a
/// click marks a photo for printing (a temporary tag, for this session), *Add to print* downloads
/// the originals of the photos marked and adds them to the list.
struct PhotoServerBrowser: View {
    @Bindable var library: PhotoServerLibrary
    /// Adds the downloaded files to the list of photos to print, with how many photos had no file
    /// the app can read.
    let addToPrint: (_ files: [URL], _ skipped: Int) -> Void
    @Environment(AppSettings.self) private var settings
    @Environment(PrintRecordStore.self) private var records: PrintRecordStore?
    @Environment(\.palette) private var palette
    @AppStorage("photoPrismTileSize") private var tileSize = 150.0
    @State private var previewed: ServerPhoto?
    @State private var message: (text: String, kind: MessageKind)?

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
            Divider()
            footer
        }
        .background(palette.paintsBackgrounds ? palette.windowBackground : Color.clear)
        .sheet(item: $previewed) { photo in
            PhotoServerPhotoPreview(library: library, photos: shownPhotos, photo: photo, printed: printed, ppi: ppi(of:)) { previewed = nil }
                .environment(settings)
        }
    }

    private var title: String {
        switch library.browse {
        case .album(let uid): library.album(uid)?.title ?? ""
        case .marked: tr("Marked photos")
        case .all, nil: tr("All photos")
        }
    }

    private var shownPhotos: [ServerPhoto] { library.groups.flatMap(\.photos) }

    private var header: some View {
        HStack(spacing: Design.m) {
            VStack(alignment: .leading, spacing: Design.xxs) {
                Text(title).font(.title3.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                HStack(spacing: Design.xs) {
                    Text(trn(library.shownCount, one: "1 photo", other: "%d photos"))
                    if library.isLoadingPhotos && !library.photos.isEmpty {
                        ProgressView().controlSize(.mini)
                        Text(tr("reading…"))
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Spacer(minLength: Design.m)
            Picker(tr("Order"), selection: Binding(get: { settings.newestFirst(of: library.service) },
                                                   set: { settings.setNewestFirst($0, of: library.service); library.orderChanged() })) {
                Text(tr("Newest first")).tag(true)
                Text(tr("Oldest first")).tag(false)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            .help(tr("The order of the photos, by the date they were taken"))
            if library.browse != .marked {
                Toggle(trf("Only marked (%d)", markedHere), isOn: $library.showMarkedOnly)
                    .toggleStyle(.button)
                    .disabled(markedHere == 0 && !library.showMarkedOnly)
                    .help(tr("Show only the photos marked among these"))
            }
            Slider(value: $tileSize, in: 100...280)
                .frame(width: 90)
                .help(tr("Size of the pictures"))
                .accessibilityLabel(tr("Size of the pictures"))
        }
        .padding(.horizontal, Design.l)
        .padding(.vertical, Design.m)
    }

    private var markedHere: Int { library.photos.filter(library.isMarked).count }

    @ViewBuilder
    private var content: some View {
        if case .connected = library.connection {
            if library.isLoadingPhotos && library.photos.isEmpty {
                placeholder(ProgressView(), tr("Reading the photos…"))
            } else if let error = library.photosError {
                VStack(spacing: Design.m) {
                    placeholder(Image(systemName: "exclamationmark.triangle").font(.largeTitle).foregroundStyle(.orange), error)
                        .frame(maxHeight: 160)
                    Button(tr("Try Again")) { library.loadPhotos() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if library.groups.isEmpty {
                placeholder(Image(systemName: "photo").font(.largeTitle).foregroundStyle(.tertiary),
                            library.browse == .marked ? tr("No photo marked: click the photos of an album to mark them for printing.")
                                                      : tr("No photo here."))
            } else {
                grid
            }
        } else {
            placeholder(Image(systemName: "photo.stack").font(.largeTitle).foregroundStyle(.tertiary),
                        library.connection == .connecting ? tr("Connecting…") : tr("Choose an album in the sidebar."))
        }
    }

    private func placeholder(_ symbol: some View, _ text: String) -> some View {
        VStack(spacing: Design.m) {
            symbol
            Text(text).foregroundStyle(.secondary).multilineTextAlignment(.center).frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The server's photos already sent to the printer (the print history), with when.
    private var printed: [String: Date] { records?.prints(from: library.service) ?? [:] }

    private var grid: some View {
        let printed = printed
        return ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: tileSize, maximum: tileSize * 1.5), spacing: Design.s)],
                      alignment: .leading, spacing: Design.s, pinnedViews: [.sectionHeaders]) {
                ForEach(library.groups) { group in
                    Section {
                        ForEach(group.photos) { photo in
                            tile(photo, printed: printed[photo.uid])
                        }
                    } header: {
                        dayHeader(group)
                    }
                }
            }
            .padding(.horizontal, Design.l)
            .padding(.bottom, Design.l)
        }
    }

    private func dayHeader(_ group: ServerDayGroup) -> some View {
        let all = group.photos.allSatisfy(library.isMarked)
        return HStack {
            Text(group.day.map(PhotoServerFormat.dayHeader) ?? tr("Without a date"))
                .font(.headline)
            Text(trn(group.photos.count, one: "1 photo", other: "%d photos")).font(.caption).foregroundStyle(.secondary)
            Spacer()
            Button(all ? tr("Unmark the day") : tr("Mark the day")) { library.toggleMarks(group.photos) }
                .buttonStyle(.link)
                .font(.caption)
        }
        .padding(.vertical, Design.s)
        .padding(.horizontal, Design.xs)
        .background(palette.paintsBackgrounds ? palette.windowBackground : Color(nsColor: .windowBackgroundColor))
    }

    private func tile(_ photo: ServerPhoto, printed: Date?) -> some View {
        let isMarked = library.isMarked(photo)
        let ppi = ppi(of: photo)
        let file = photo.printFile(readable: PhotoServerLibrary.readable)
        return PhotoServerImage(library: library, hash: photo.hash, size: .grid)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .overlay {
                if isMarked {
                    RoundedRectangle(cornerRadius: 4).strokeBorder(Color.accentColor, lineWidth: 3)
                }
            }
            .overlay(alignment: .topTrailing) {
                Image(systemName: isMarked ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .semibold))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(Color.white, isMarked ? Color.accentColor : Color.black.opacity(0.35))
                    .shadow(radius: 1)
                    .padding(6)
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 3) {
                    if let ppi, PrintResolution.isLow(ppi) {
                        badge(trf("%d ppi", Int(ppi.rounded())), color: .orange)
                            .help(tr("The photo has fewer pixels than its place on the sheet: it is enlarged and prints softer."))
                    }
                    if let file, file.isEdited {
                        badge(tr("Edited"), color: .gray).help(tr("Edited in Immich: the photo is printed as edited there."))
                    } else if let file, !file.isOriginal {
                        badge("RAW", color: .gray).help(library.service.rawHelp)
                    }
                    if file == nil {
                        badge(tr("Cannot print"), color: .red).help(tr("No file of this photo is one the app can read."))
                    }
                    if photo.isPrivate {
                        Image(systemName: "lock.fill").font(.caption2).foregroundStyle(.white).padding(3)
                            .background(Circle().fill(Color.black.opacity(0.5)))
                            .help(tr("Private in PhotoPrism"))
                    }
                }
                .padding(5)
            }
            .overlay(alignment: .bottomTrailing) {
                if let printed {
                    Image(systemName: "printer.fill").font(.caption2).foregroundStyle(.white).padding(4)
                        .background(Circle().fill(Color.green.opacity(0.85)))
                        .padding(5)
                        .help(PhotoServerFormat.printed(printed))
                }
            }
            .contentShape(Rectangle())
            .onTapGesture { library.toggleMark(photo) }
            .contextMenu {
                Button(isMarked ? tr("Unmark") : tr("Mark for printing")) { library.toggleMark(photo) }
                Button(tr("Show larger")) { previewed = photo }
            }
            .help(tileHelp(photo, printed: printed))
            .accessibilityElement()
            .accessibilityLabel(tileHelp(photo, printed: printed))
            .accessibilityAddTraits(isMarked ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { library.toggleMark(photo) }
            .accessibilityAction(named: tr("Show larger")) { previewed = photo }
    }

    private func tileHelp(_ photo: ServerPhoto, printed: Date?) -> String {
        var parts = [photo.fileName.isEmpty ? photo.title : (photo.fileName as NSString).lastPathComponent]
        if let date = photo.takenDate { parts.append(PhotoServerFormat.day(date, style: .abbreviated) + " " + PhotoServerFormat.time(date)) }
        if photo.width > 0 { parts.append("\(photo.width) × \(photo.height)") }
        if let printed { parts.append(PhotoServerFormat.printed(printed)) }
        return parts.joined(separator: " · ")
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .padding(.vertical, 1)
            .background(Capsule().fill(color))
    }

    /// The photo's pixels per inch on the sheet with the settings of the moment (the file printed).
    private func ppi(of photo: ServerPhoto) -> Double? {
        let file = photo.printFile(readable: PhotoServerLibrary.readable)
        // Immich's JPEG of a RAW: its size is known only once it is downloaded.
        if let file, !file.isOriginal, file.width == 0 { return nil }
        let width = file.map(\.width).flatMap { $0 > 0 ? $0 : nil } ?? photo.width
        let height = file.map(\.height).flatMap { $0 > 0 ? $0 : nil } ?? photo.height
        guard width > 0, height > 0 else { return nil }
        let style = settings.sheetStyle
        return PrintResolution.ppi(photo: CGSize(width: width, height: height), layout: settings.photosPerSheet,
                                   fit: settings.printFit, style: style, spacing: settings.sheetSpacing)
    }

    private var footer: some View {
        HStack(spacing: Design.m) {
            if let progress = library.downloadProgress {
                ProgressView(value: Double(progress.done), total: Double(max(1, progress.total))).frame(width: 120)
                Text(trf("Downloading the originals: %d of %d", progress.done, progress.total)).font(.callout).foregroundStyle(.secondary)
                Button(tr("Stop")) { library.downloadTask?.cancel() }
            } else if let message {
                StatusLine(text: message.text, kind: message.kind)
            } else {
                Text(library.marked.isEmpty
                     ? tr("Click the photos to mark them for printing.")
                     : trn(library.marked.count, one: "1 photo marked", other: "%d photos marked"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(tr("Unmark all")) { library.clearMarks() }
                .disabled(library.marked.isEmpty || library.downloadProgress != nil)
            Button(trf("Add to print (%d)", library.marked.count)) { addMarked() }
                .buttonStyle(.borderedProminent)
                .disabled(library.marked.isEmpty || library.downloadProgress != nil)
        }
        .padding(.horizontal, Design.l)
        .padding(.vertical, Design.m)
    }

    private func addMarked() {
        let photos = library.marked
        let library = library, addToPrint = addToPrint
        message = nil
        library.downloadTask = Task {
            defer { library.downloadTask = nil }
            do {
                let result = try await library.download(photos)
                library.unmark(photos)
                if result.files.isEmpty {
                    // Nothing to add: the window stays here and says why.
                    message = (trn(result.skipped, one: "1 photo has no file the app can read and was left out.",
                                   other: "%d photos have no file the app can read and were left out."), .warning)
                } else {
                    // The list says how many were added and how many were left out.
                    addToPrint(result.files, result.skipped)
                }
            } catch is CancellationError {
                message = (tr("Download stopped: nothing was added."), .info)
            } catch {
                message = (trf("The originals could not be downloaded: %@", library.service.describe(error)), .error)
            }
        }
    }
}

/// One photo larger, with the file that will print and its resolution on the sheet; the arrows
/// go through the photos shown.
struct PhotoServerPhotoPreview: View {
    let library: PhotoServerLibrary
    let photos: [ServerPhoto]
    @State var photo: ServerPhoto
    /// The photos already printed, with when.
    let printed: [String: Date]
    let ppi: @MainActor (ServerPhoto) -> Double?
    let close: () -> Void

    var body: some View {
        // By identifier: the photo may have been read again meanwhile, changed on the server.
        let index = photos.firstIndex { $0.uid == self.photo.uid }
        let shown = index.map { photos[$0] } ?? self.photo
        let file = shown.printFile(readable: PhotoServerLibrary.readable)
        VStack(spacing: Design.m) {
            PhotoServerImage(library: library, hash: shown.hash, size: .large)
                .frame(minWidth: 640, idealWidth: 900, minHeight: 440, idealHeight: 620)
            HStack(alignment: .top, spacing: Design.l) {
                VStack(alignment: .leading, spacing: Design.xxs) {
                    Text(file?.fileName ?? shown.fileName).font(.headline)
                    if let date = shown.takenDate {
                        Text(PhotoServerFormat.dayHeader(date) + ", " + PhotoServerFormat.time(date)).foregroundStyle(.secondary)
                    }
                    if let file {
                        Text(library.service.prints(file))
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    if let ppi = ppi(shown) {
                        Text(trf("This photo on the sheet: %d pixels per inch", Int(ppi.rounded())))
                            .font(.caption)
                            .foregroundStyle(PrintResolution.isLow(ppi) ? Color.orange : Color.secondary)
                    }
                    if let date = printed[shown.uid] {
                        Label(PhotoServerFormat.printed(date), systemImage: "printer.fill")
                            .font(.caption)
                            .foregroundStyle(.green)
                    }
                }
                Spacer()
                Button { if let index, index > 0 { self.photo = photos[index - 1] } } label: { Image(systemName: "chevron.left") }
                    .keyboardShortcut(.leftArrow, modifiers: [])
                    .disabled((index ?? 0) == 0)
                    .help(tr("Previous photo"))
                Button { if let index, index + 1 < photos.count { self.photo = photos[index + 1] } } label: { Image(systemName: "chevron.right") }
                    .keyboardShortcut(.rightArrow, modifiers: [])
                    .disabled(index.map { $0 + 1 >= photos.count } ?? true)
                    .help(tr("Next photo"))
                Toggle(tr("Marked"), isOn: Binding(get: { library.isMarked(shown) }, set: { _ in library.toggleMark(shown) }))
                    .toggleStyle(.checkbox)
                    .keyboardShortcut(.space, modifiers: [])
                Button(tr("Close"), action: close).keyboardShortcut(.cancelAction)
            }
        }
        .padding(Design.l)
    }
}
