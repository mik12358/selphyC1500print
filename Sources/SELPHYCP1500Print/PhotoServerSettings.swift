import SwiftUI
import PhotoServerClient

/// The Settings tab of a photo server (PhotoPrism or Immich): its switch and, when it is on, the
/// address and the app password or API key, tested before they are saved.
struct PhotoServerSettings: View {
    let service: PhotoService
    /// Absent where the window is shown on its own (tests).
    let library: PhotoServerLibrary?
    @Environment(AppSettings.self) private var settings
    @State private var address = ""
    @State private var secret = ""
    @State private var result: (text: String, ok: Bool)?
    @State private var testing = false

    private var saved: Bool { library?.hasAppPassword == true }

    var body: some View {
        Section {
            Toggle(service.use, isOn: Binding(get: { settings.uses(service) }, set: { on in
                settings.setUses(service, on)
                if !on {
                    library?.turnOff()
                    secret = ""
                    result = nil
                }
            }))
            note(service.about)
        }
        .onAppear { address = settings.address(of: service) }
        if settings.uses(service) { server }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
    }

    @ViewBuilder
    private var server: some View {
        Section(service.section) {
            TextField(tr("Address"), text: $address, prompt: Text(verbatim: service.addressExample))
                .autocorrectionDisabled()
            SecureField(service.secretName, text: $secret, prompt: Text(saved ? tr("Saved in the Keychain") : service.secretExample))
            HStack {
                if testing { ProgressView().controlSize(.small) }
                if let result {
                    Label(result.text, systemImage: result.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(result.ok ? Color.green : Color.orange)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                if saved {
                    Button(tr("Forget")) { forget() }
                        .help(service.forgetHelp)
                        .disabled(testing)
                }
                Button(tr("Test and Save")) { Task { await test() } }
                    .disabled(testing || address.isEmpty || (secret.isEmpty && !saved))
                    .keyboardShortcut(.defaultAction)
            }
            note(service.secretHelp)
            note(service.downloadHelp)
        }
    }

    private func test() async {
        guard let library, settings.uses(service) else { return }
        // A password pasted with a space or a line break around it is the same password.
        let typed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
        let password = typed.isEmpty ? (library.appPassword ?? "") : typed
        // What is saved is what was tested, not what is typed while the server answers.
        let address = address
        testing = true
        result = nil
        let outcome = await PhotoServerLibrary.test(service, address: address, password: password)
        testing = false
        // Turned off while the server was answering: nothing is saved.
        guard settings.uses(service) else { return }
        switch outcome {
        case .connected(let version, let albums):
            do {
                try library.setAppPassword(password)
            } catch {
                result = (service.notSaved(error.localizedDescription), false)
                return
            }
            let saved = PhotoServerAddress.normalized(address)?.absoluteString ?? address
            self.address = saved
            settings.setAddress(saved, of: service)
            secret = ""
            result = (service.connected(version: version, albums: albums), true)
            library.connect()
        case .failed(let message):
            result = (message, false)
        }
    }

    private func forget() {
        try? library?.setAppPassword(nil)
        settings.setAddress("", of: service)
        address = ""
        secret = ""
        result = nil
        library?.connect()
    }
}
