import Foundation
import Observation
import PhotoServerClient

/// The photo servers the app browses: the user's own PhotoPrism (1.3) and Immich, each behind its
/// own switch in Settings. What is different between them is here (names, texts, settings); the
/// rest is shared (`PhotoServerLibrary` and its views).
enum PhotoService: String, CaseIterable, Identifiable, Sendable {
    case photoPrism, immich

    var id: String { rawValue }

    /// The program's name, the same in every language.
    var name: String {
        switch self {
        case .photoPrism: "PhotoPrism"
        case .immich: "Immich"
        }
    }

    /// The client for a server of this kind.
    func server(root: URL, secret: String, session: URLSession) -> any PhotoServer {
        switch self {
        case .photoPrism: PhotoPrismServer(root: root, appPassword: secret, session: session)
        case .immich: ImmichClient(root: root, apiKey: secret, session: session)
        }
    }

    // MARK: Texts

    var connectTitle: String {
        switch self {
        case .photoPrism: tr("Connect your PhotoPrism")
        case .immich: tr("Connect your Immich")
        }
    }

    var connectHint: String {
        switch self {
        case .photoPrism: tr("Enter its address on your local network and an app password in Settings: the albums appear here.")
        case .immich: tr("Enter its address on your local network and an API key in Settings: the albums appear here.")
        }
    }

    var settingsTitle: String {
        switch self {
        case .photoPrism: tr("PhotoPrism Settings…")
        case .immich: tr("Immich Settings…")
        }
    }

    var use: String {
        switch self {
        case .photoPrism: tr("Use PhotoPrism")
        case .immich: tr("Use Immich (experimental)")
        }
    }

    var about: String {
        switch self {
        case .photoPrism: tr("PhotoPrism is a photo library on a server of your own. Turn this on to browse its albums in the sidebar and add its photos to the print list.")
        case .immich: tr("Immich is a photo library on a server of your own. Turn this on to browse its albums in the sidebar and add its photos to the print list. Experimental: tested only with a small test library, not yet with a real one.")
        }
    }

    var section: String {
        switch self {
        case .photoPrism: tr("PhotoPrism on your local network")
        case .immich: tr("Immich on your local network")
        }
    }

    var addressExample: String {
        switch self {
        case .photoPrism: "http://192.168.1.110:2342"
        case .immich: "http://192.168.1.110:2283"
        }
    }

    var secretName: String {
        switch self {
        case .photoPrism: tr("App password")
        case .immich: tr("API key")
        }
    }

    var secretExample: String {
        switch self {
        case .photoPrism: "xxxxxx-xxxxxx-xxxxxx-xxxxxx"
        case .immich: ""
        }
    }

    var secretHelp: String {
        switch self {
        case .photoPrism: tr("In PhotoPrism, open Settings > Account > Apps and Devices and create an app password with full access (a WebDAV-only one cannot list the albums). It is kept in the macOS Keychain. The app only reads: it never changes anything on the server, and it connects only to addresses on your local network, over plain HTTP or HTTPS.")
        case .immich: trf("In Immich (version 3 or later), open Account Settings > API Keys and create a key with only these permissions: %@. It is kept in the macOS Keychain. The app only reads: it never changes anything on the server, and it connects only to addresses on your local network, over plain HTTP or HTTPS.",
                          ImmichClient.permissions.joined(separator: ", "))
        }
    }

    var downloadHelp: String {
        switch self {
        case .photoPrism: tr("The photos marked are downloaded as originals (a RAW original as PhotoPrism's JPEG of it) into the app's own folder, emptied at every launch of the photos no longer in the list.")
        case .immich: tr("The photos marked are downloaded as originals (a RAW original, or a photo edited in Immich, as Immich's JPEG of it) into the app's own folder, emptied at every launch of the photos no longer in the list.")
        }
    }

    var forgetHelp: String {
        switch self {
        case .photoPrism: tr("Removes the address and the app password from this Mac")
        case .immich: tr("Removes the address and the API key from this Mac")
        }
    }

    func notSaved(_ reason: String) -> String {
        switch self {
        case .photoPrism: trf("The app password could not be saved in the Keychain: %@", reason)
        case .immich: trf("The API key could not be saved in the Keychain: %@", reason)
        }
    }

    func connected(version: String, albums: Int) -> String {
        switch self {
        case .photoPrism: trf("Connected to PhotoPrism %@: %d albums. Saved.", version, albums)
        case .immich: trf("Connected to Immich %@: %d albums. Saved.", version, albums)
        }
    }

    var notReady: String {
        switch self {
        case .photoPrism: tr("The server answered, but it is not a PhotoPrism ready to use.")
        case .immich: tr("The server answered, but it is not an Immich ready to use.")
        }
    }

    var alreadyListed: String {
        switch self {
        case .photoPrism: tr("The photos from PhotoPrism are already in the list.")
        case .immich: tr("The photos from Immich are already in the list.")
        }
    }

    func added(_ count: Int) -> String {
        switch self {
        case .photoPrism: trn(count, one: "1 photo from PhotoPrism was added to the list.", other: "%d photos from PhotoPrism were added to the list.")
        case .immich: trn(count, one: "1 photo from Immich was added to the list.", other: "%d photos from Immich were added to the list.")
        }
    }

    /// The photos marked that could not be added, and why (nil: none).
    static func leftOut(skipped: Int, gone: Int) -> String? {
        var parts: [String] = []
        if skipped > 0 {
            parts.append(trn(skipped, one: "1 photo has no file the app can read and was left out.",
                             other: "%d photos have no file the app can read and were left out."))
        }
        if gone > 0 {
            parts.append(trn(gone, one: "1 photo is no longer on the server and was left out.",
                             other: "%d photos are no longer on the server and were left out."))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }

    var rawHelp: String {
        switch self {
        case .photoPrism: tr("The original is a RAW file: PhotoPrism's JPEG of it is printed.")
        case .immich: tr("The original is not a format the app reads (a RAW file, for example): Immich's JPEG of it is printed.")
        }
    }

    /// What prints, in the larger view.
    func prints(_ file: ServerFile) -> String {
        if file.isOriginal { return trf("Prints the original, %d × %d pixels.", file.width, file.height) }
        switch self {
        case .photoPrism: return trf("Prints PhotoPrism's JPEG of the RAW original, %d × %d pixels.", file.width, file.height)
        case .immich:
            return file.isEdited ? trf("Prints the photo as edited in Immich, %d × %d pixels.", file.width, file.height)
                : tr("Prints Immich's JPEG of the original.")
        }
    }

    /// A sentence for the user.
    func describe(_ error: Error) -> String {
        guard let error = error as? PhotoServerError else { return error.localizedDescription }
        switch (error, self) {
        case (.badAddress, .photoPrism): return tr("The address cannot be read: write it as in the browser, e.g. http://192.168.1.110:2342.")
        case (.badAddress, .immich): return tr("The address cannot be read: write it as in the browser, e.g. http://192.168.1.110:2283.")
        case (.notLocal, .photoPrism): return tr("Only a PhotoPrism on your local network can be used (an address such as 192.168.x.x, 10.x.x.x or a .local name).")
        case (.notLocal, .immich): return tr("Only an Immich on your local network can be used (an address such as 192.168.x.x, 10.x.x.x or a .local name).")
        case (.noPassword, .photoPrism): return tr("Enter the app password created in PhotoPrism.")
        case (.noPassword, .immich): return tr("Enter the API key created in Immich.")
        case (.unreachable(let reason), _): return trf("The server cannot be reached: %@", reason)
        case (.timedOut, _): return tr("The server did not answer in time.")
        case (.unauthorized, .photoPrism): return tr("PhotoPrism refused the app password (401): it may be wrong, expired or revoked.")
        case (.unauthorized, .immich): return tr("Immich refused the API key (401): it may be wrong or deleted.")
        case (.forbidden, .photoPrism): return tr("PhotoPrism refused access (403): create the app password with full access, not WebDAV only.")
        case (.forbidden, .immich): return trf("Immich refused access (403): the API key needs the permissions %@.", ImmichClient.permissions.joined(separator: ", "))
        case (.gone, _): return Self.leftOut(skipped: 0, gone: 1) ?? ""
        case (.http(let status), .photoPrism): return trf("PhotoPrism answered with an error (HTTP %d).", status)
        case (.http(let status), .immich): return trf("Immich answered with an error (HTTP %d).", status)
        case (.invalidResponse, .photoPrism): return tr("The answer is not one of PhotoPrism: check the address and the port.")
        case (.invalidResponse, .immich): return tr("The answer is not one of Immich: check the address and the port.")
        case (.tooOld(let version), _): return trf("This server is Immich %@: version 3 or later is needed.", version)
        }
    }
}

extension AppSettings {
    /// Whether the user turned the service on (Settings).
    func uses(_ service: PhotoService) -> Bool {
        switch service {
        case .photoPrism: usePhotoPrism
        case .immich: useImmich
        }
    }

    func setUses(_ service: PhotoService, _ on: Bool) {
        switch service {
        case .photoPrism: usePhotoPrism = on
        case .immich: useImmich = on
        }
    }

    func address(of service: PhotoService) -> String {
        switch service {
        case .photoPrism: photoPrismAddress
        case .immich: immichAddress
        }
    }

    func setAddress(_ address: String, of service: PhotoService) {
        switch service {
        case .photoPrism: photoPrismAddress = address
        case .immich: immichAddress = address
        }
    }

    func albumOrder(of service: PhotoService) -> PhotoServerAlbumOrder {
        switch service {
        case .photoPrism: photoPrismAlbumOrder
        case .immich: immichAlbumOrder
        }
    }

    func setAlbumOrder(_ order: PhotoServerAlbumOrder, of service: PhotoService) {
        switch service {
        case .photoPrism: photoPrismAlbumOrder = order
        case .immich: immichAlbumOrder = order
        }
    }

    func newestFirst(of service: PhotoService) -> Bool {
        switch service {
        case .photoPrism: photoPrismNewestFirst
        case .immich: immichNewestFirst
        }
    }

    func setNewestFirst(_ newest: Bool, of service: PhotoService) {
        switch service {
        case .photoPrism: photoPrismNewestFirst = newest
        case .immich: immichNewestFirst = newest
        }
    }
}

/// The libraries of the photo servers, for the windows.
@MainActor
@Observable
final class PhotoServers {
    let photoPrism: PhotoServerLibrary
    let immich: PhotoServerLibrary

    init(settings: AppSettings) {
        photoPrism = PhotoServerLibrary(service: .photoPrism, settings: settings)
        immich = PhotoServerLibrary(service: .immich, settings: settings)
    }

    /// One of the two given (tests); the other never set up.
    init(settings: AppSettings, _ library: PhotoServerLibrary) {
        let other = PhotoServerLibrary(service: library.service == .immich ? .photoPrism : .immich, settings: settings, secrets: MemorySecrets(),
                                       cacheFolder: library.cacheFolder.appendingPathComponent("Other", isDirectory: true))
        photoPrism = library.service == .photoPrism ? library : other
        immich = library.service == .immich ? library : other
    }

    subscript(service: PhotoService) -> PhotoServerLibrary {
        switch service {
        case .photoPrism: photoPrism
        case .immich: immich
        }
    }
}
