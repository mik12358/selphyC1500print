import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// A small tool that watches what a SELPHY CP1500 says about itself, and sends it the known messages.
/// It also keeps the history of the downloads of SELPHY CP1500 Print.
@main
struct StatoSELPHYApp: App {
    @NSApplicationDelegateAdaptor private var delegate: Delegate

    var body: some Scene {
        Window("Stato SELPHY", id: "main") { MainView(monitor: delegate.monitor) }
            .defaultSize(width: 960, height: 600)
    }
}

/// Keeps the app open until a session is closed: one left open can block the printer.
@MainActor
final class Delegate: NSObject, NSApplicationDelegate {
    let monitor = Monitor()

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard monitor.isInSession else { return .terminateNow }
        monitor.interrupt()
        Task {
            while monitor.isInSession { try? await Task.sleep(for: .milliseconds(100)) }
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
}

struct MainView: View {
    let monitor: Monitor
    @AppStorage("tab") private var tab = "printer"
    @State private var downloads = Downloads()

    var body: some View {
        TabView(selection: $tab) {
            Tab("Stampante", systemImage: "printer", value: "printer") { ContentView(monitor: monitor) }
            Tab("Download", systemImage: "arrow.down.circle", value: "downloads") { DownloadsView(downloads: downloads) }
        }
        .frame(minWidth: 860, minHeight: 420)
        // Here and not in its tab, so that a reading is kept whichever tab is open.
        .task { await downloads.keepReading() }
        .task { await automaticTest() }
    }

    /// Only for the CI: -downloadsCSV reads and writes the history there without asking.
    private func automaticTest() async {
        guard let path = UserDefaults.standard.string(forKey: "downloadsCSV") else { return }
        try? await Task.sleep(for: .seconds(3))
        await downloads.read()
        try? downloads.writeCSV(to: URL(filePath: path))
    }
}

struct ContentView: View {
    @AppStorage("address") private var address = ""
    let monitor: Monitor
    @State private var isChoosingPhoto = false
    @State private var photo: URL?
    @State private var finish = CPNPSession.Finish.satin
    @State private var imageOptimize = false

    private var host: String { address.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                TextField("Indirizzo IP della stampante", text: $address, prompt: Text("192.168.1.50"))
                    .labelsHidden()
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 200)
                    .disabled(monitor.isRunning)
                    .onSubmit(start)
                Button("Cerca") { Task { if let found = await monitor.search() { address = found } } }
                    .disabled(monitor.isRunning || monitor.isSearching)
                    .help("Cerca la SELPHY sulla rete")
                if monitor.isRunning {
                    Button("Ferma", systemImage: "stop.fill") { monitor.stop() }
                        .disabled(monitor.isSending)
                } else {
                    Button("Avvia", systemImage: "record.circle", action: start)
                        .keyboardShortcut(.defaultAction)
                        .disabled(host.isEmpty)
                }
                if monitor.isRunning || monitor.isSearching { ProgressView().controlSize(.small) }
                Spacer()
            }
            HStack {
                Menu("Chiedi alla stampante") {
                    ForEach(Monitor.Request.allCases) { request in
                        Button(request.rawValue) { monitor.send(request, to: host) }
                    }
                }
                .fixedSize()
                .disabled(monitor.isSending)
                Button("Prova una sessione") { monitor.trySession(host) }
                    .help("Apre e chiude una sessione CPNP senza stampare")
                    .disabled(monitor.isSending)
                Button("Stampa di prova…") { isChoosingPhoto = true }
                    .help("Stampa una foto via CPNP: usa un foglio")
                    .disabled(monitor.isSending)
                if monitor.isInSession { Button("Interrompi") { monitor.interrupt() } }
            }
            .disabled(host.isEmpty || (monitor.isSending && !monitor.isInSession))
            Text(monitor.message).font(.callout).foregroundStyle(.secondary)

            ScrollViewReader { proxy in
                List(monitor.lines) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Text(line.time).foregroundStyle(.secondary)
                        Text(line.source.rawValue).bold().foregroundStyle(line.source.colour)
                            .frame(width: 54, alignment: .leading)
                        Text(line.text).textSelection(.enabled)
                    }
                    .font(.system(.body, design: .monospaced))
                    .id(line.id)
                }
                .onChange(of: monitor.lines.last?.id) { _, last in
                    if let last { proxy.scrollTo(last, anchor: .bottom) }
                }
            }

            HStack {
                Text("CPNP e IPP: cosa dice la stampante. MAC: la coda di stampa. INVIO e RISP.: i tuoi messaggi.")
                    .font(.caption).foregroundStyle(.secondary)
                Spacer()
                Button("Copia tutto") { monitor.copyAll() }
                Button("Mostra il registro nel Finder") { monitor.showLog() }
            }
            .disabled(monitor.lines.isEmpty)
        }
        .padding()
        .fileImporter(isPresented: $isChoosingPhoto, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result { photo = url }
        }
        .sheet(item: $photo) { photo in printSheet(photo) }
        .task { await automaticTest() }
    }

    private func printSheet(_ photo: URL) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Stampa di prova via CPNP").font(.headline)
            Text("\(photo.lastPathComponent), Postcard senza bordi. Usa un foglio e l'inchiostro per un foglio.")
            Picker("Finitura", selection: $finish) {
                ForEach(CPNPSession.Finish.allCases, id: \.self) { Text($0.name) }
            }
            .pickerStyle(.segmented)
            Toggle("Image Optimize", isOn: $imageOptimize)
            Text("La foto riempie il foglio e può essere tagliata ai bordi. I colori non vengono corretti.")
                .font(.caption).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Annulla", role: .cancel) { self.photo = nil }.keyboardShortcut(.cancelAction)
                Button("Stampa un foglio") {
                    self.photo = nil
                    monitor.print(photo, finish: finish, imageOptimize: imageOptimize, on: host)
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 440)
    }

    /// Only for the CI: -autostart YES watches; -testPhoto also sends every message and prints that photo.
    private func automaticTest() async {
        let defaults = UserDefaults.standard
        guard defaults.bool(forKey: "autostart") else { return }
        start()
        guard let path = defaults.string(forKey: "testPhoto"), host == "127.0.0.1" else { return }
        try? await Task.sleep(for: .seconds(13))
        func finished() async { while monitor.isSending { try? await Task.sleep(for: .milliseconds(100)) } }
        for request in Monitor.Request.allCases { monitor.send(request, to: host); await finished() }
        monitor.trySession(host)
        await finished()
        monitor.print(URL(filePath: path), finish: .satin, imageOptimize: false, on: host)
        await finished()
    }

    private func start() {
        if !host.isEmpty, !monitor.isRunning { monitor.start(host) }
    }
}

private extension Line.Source {
    var colour: Color {
        switch self {
        case .cpnp: .blue
        case .ipp: .green
        case .mac: .orange
        case .bytes: .secondary
        case .sent: .purple
        case .reply: .pink
        }
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}
