import Foundation

/// Which of the two apps made from this code is running: the normal one, or the one for an older macOS
/// (`macos14-26`). They are separate apps, each with its own name, identifier, settings, Keychain items
/// and updates. `scripts/make-app.sh` writes the edition in Info.plist, the only place that says it.
struct AppEdition: Sendable, Equatable {
    /// The Info.plist key with the edition's tag; the normal app does not have it.
    static let infoKey = "SELPHYEdition"

    static let normal = AppEdition(tag: nil, appName: "SELPHY CP1500 Print", identifier: "it.spinolo.selphycp1500print")
    static let current = AppEdition(info: Bundle.main.infoDictionary ?? [:])

    /// "macos14-26", as at the end of its releases' tags and file names; nil for the normal app.
    let tag: String?
    let appName: String
    let identifier: String

    private init(tag: String?, appName: String, identifier: String) {
        (self.tag, self.appName, self.identifier) = (tag, appName, identifier)
    }

    /// The normal app unless the property list names an edition (the tests run in another bundle).
    init(info: [String: Any]) {
        guard let tag = info[Self.infoKey] as? String, !tag.isEmpty,
              let name = info["CFBundleName"] as? String, let identifier = info["CFBundleIdentifier"] as? String else {
            self = .normal
            return
        }
        self.init(tag: tag, appName: name, identifier: identifier)
    }
}
