import AppKit
import XCTest
@testable import SELPHYCP1500Print

/// TEMPORARY: print edge cases tried on a real macOS print system with a stand-in for the SELPHY
/// (scripts/probe). It asserts nothing: it writes what happens.
@MainActor
final class ProbeTests: XCTestCase {
    private let selphy = "SELPHY_Bonjour"
    private var folder = URL(fileURLWithPath: "/")
    private var environment: [String: String] { ProcessInfo.processInfo.environment }

    private func say(_ text: String) {
        let line = "PROBE " + text + "\n"
        print(line, terminator: "")
        guard let path = environment["PROBE_OUT"] else { return }
        if !FileManager.default.fileExists(atPath: path) { FileManager.default.createFile(atPath: path, contents: nil) }
        if let handle = FileHandle(forWritingAtPath: path) { handle.seekToEndOfFile(); handle.write(Data(line.utf8)); try? handle.close() }
    }

    private func control(_ json: String) { try? json.write(toFile: environment["PROBE_CONTROL"] ?? "/dev/null", atomically: true, encoding: .utf8) }

    override func setUp() async throws {
        guard environment["PROBE_CONTROL"] != nil else { throw XCTSkip("probe") }
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("probe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        control("{}")
    }

    private func photo(_ name: String = UUID().uuidString) throws -> URL {
        let url = folder.appendingPathComponent(name + ".png")
        var bitmap = PrintRaster.Bitmap(white: 600, 800)
        for i in stride(from: 0, to: bitmap.pixels.count, by: 4) { bitmap.pixels[i] = UInt8(i / 7 % 256) }
        try PrintRecordStore.write(bitmap, to: url)
        return url
    }

    private func shell(_ command: String) -> String {
        let process = Process(), pipe = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-c", command]
        process.standardOutput = pipe
        process.standardError = pipe
        do { try process.run() } catch { return "\(error)" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func describe(_ outcome: PrintService.Outcome) -> String {
        let sent = outcome.sent.map { "\($0.printer)/\($0.paper) job=\($0.job.map(String.init) ?? "-") copies=\($0.copies) area=\($0.area.map { "\($0.width)x\($0.height)" } ?? "-")" }
        switch outcome {
        case .sent: return "sent \(sent)"
        case .cancelled: return "cancelled \(sent)"
        case .failed(let error, _): return "FAILED [\(error.localizedDescription)] \(sent)"
        }
    }

    private var remembered: PrintChoice { PrintChoice(printer: selphy, paper: "") }

    func test01SuppliesAndRecords() throws {
        var supplies = Supplies()
        supplies.loadInk(prints: 36); supplies.inkLeft = 3; supplies.loadPaper(sheets: 3)
        for _ in 0..<10 { supplies.consume() }
        for _ in 0..<7 { supplies.giveBack() }
        say("supplies: 3 left, 10 sent, 7 not printed -> ink \(supplies.inkLeft ?? -1) paper \(supplies.paperLeft ?? -1) (right: 0)")
        supplies = Supplies(); supplies.loadPaper(sheets: 18)
        supplies.consume(30); supplies.loadPaper(sheets: 18)
        say("supplies: 18 loaded, 30 sent, refilled half way with 18 -> paper \(supplies.paperLeft ?? -1) once all are out (right: 6)")

        let store = PrintRecordStore(folder: folder)
        let record = PrintRecord(title: "a", photos: [], intent: "perceptual", blackPointCompensation: true, profile: "", layout: 1, fit: "fit",
                                 printer: selphy, paper: "Postcard.Fullbleed", area: BorderlessRaster.postcard.area, created: Date(), state: .sent, sent: Date())
        try store.add(record, sheet: PrintRaster.Bitmap(white: 10, 10))
        say("record sent, app opened again -> \(PrintRecordStore(folder: folder).history.map(\.state))")
    }

    func test02OtherPapersOfTheSELPHY() throws {
        for paper in ["89x119mm.Fullbleed", "54x86mm"] {
            let info = PrintService.defaultPrintInfo()
            PrinterSetup.apply(PrintChoice(printer: selphy, paper: paper), to: info)
            let kept = PrinterSetup.keepToItsPapers(info, withBorder: false), choice = PrinterSetup.choice(in: info)
            let outcome = PrintService.Outcome.sent([.init(file: folder, title: "", printer: choice.printer, paper: choice.paper, sentAt: Date())])
            say("paper remembered \(paper) -> proposed \(choice.paper) \(info.paperSize) kept=\(kept) warning=\(outcome.paperWarning ?? "none")")
        }
        let operation = try PrintService.makeOperation(for: try photo(), fit: .fit, printInfo: PrintService.defaultPrintInfo(), showsPanel: true)
        let options = operation.printPanel.options
        say("dialog options raw=\(options.rawValue) paperSize=\(options.contains(.showsPaperSize)) copies=\(options.contains(.showsCopies)) scaling=\(options.contains(.showsScaling))")
    }

    func test03SmallPaperOfAnotherPrinter() async throws {
        let office = PrintService.defaultPrintInfo()
        PrinterSetup.apply(PrintChoice(printer: "Office_Generic", paper: ""), to: office)
        guard let printer = NSPrinter(name: selphy) else { return say("no selphy") }
        for (what, size) in [("4x6 in", CGSize(width: 288, height: 432)), ("10x15 cm", CGSize(width: 283, height: 425)), ("Letter", CGSize(width: 612, height: 792))] {
            guard let info = office.copy() as? NSPrintInfo else { continue }
            info.paperSize = size
            let before = PrinterSetup.choice(in: info).paper
            info.printer = printer
            let after = PrinterSetup.choice(in: info).paper, afterSize = info.paperSize
            let kept = PrinterSetup.keepToItsPapers(info, withBorder: false)
            let choice = PrinterSetup.choice(in: info)
            let area = PrintRaster.printableArea(paper: info.paperSize, imageable: info.imageablePageBounds)
            say("\(what): office paper \(before) -> on SELPHY \(after) \(afterSize) -> checked(\(kept)) \(choice.paper) \(info.paperSize) area \(area.x),\(area.y) \(area.width)x\(area.height) direct=\(BorderlessRaster.on(printer: choice.printer, paper: choice.paper, area: area) != nil)")
            let name = "paper-\(UUID().uuidString)"
            let operation = try PrintService.makeOperation(for: try photo(name), fit: .fill, printInfo: info, showsPanel: false)
            operation.showsProgressPanel = false
            let ran = operation.run()
            try await Task.sleep(for: .seconds(4))
            say("  ran=\(ran) arrived: " + shell("f=$(grep -l '\(name)' \(environment["PROBE_GOT"] ?? "")/*.json | tail -1); python3 -c \"import json,sys;d=json.load(open(sys.argv[1]));print({k:v for k,v in d['job'].get('job',{}).items() if k in ('media','media-col','print-scaling')}, d['document']['operation'].get('document-format'))\" $f 2>&1 | tail -1"))
        }
    }

    func test04DialogChoicesStay() {
        let info = PrintService.defaultPrintInfo()
        PrinterSetup.apply(remembered, to: info)
        PMSetCopies(OpaquePointer(info.pmPrintSettings()), 3, false)
        PMPrintSettingsSetValue(OpaquePointer(info.pmPrintSettings()), "ColorModel" as CFString, "Gray" as CFString, false)
        info.updateFromPMPrintSettings()
        // What the app does after a sheet, and before the next print.
        PrintService.removeMargins(info); PrintService.sendToPrinter(info)
        PrinterSetup.proposePostcard(in: info)
        let next = (info.copy() as? NSPrintInfo) ?? info
        PrintService.removeMargins(next)
        say("3 copies in black and white, then the next print -> copies \(PrintService.copies(in: next)) grey \(PrintService.isGrayscale(next))")
    }

    func test05LongNames() async throws {
        for (what, name) in [("90 Japanese characters", String(repeating: "日", count: 80) + "\(Int.random(in: 1000...9999))"),
                             ("245 letters", String(repeating: "a", count: 240) + "\(Int.random(in: 1000...9999))")] {
            for border in [false, true] {
                let file: URL
                do { file = try photo(name) } catch { say("\(what): cannot write the file \(error)"); continue }
                let outcome = await PrintService().print(files: [file], fit: .fit, remembered: remembered, showsPanel: false, withBorder: border, in: nil)
                var followed = "-"
                if let sheet = outcome.printed.first { followed = "\(await PrintMonitor.follow(sheet, every: .milliseconds(1500)) { _ in })" }
                let titles = PrintQueue.jobs(on: selphy)?.prefix(1).map { "\($0.title.utf8.count) bytes \($0.title.prefix(12))" } ?? []
                say("\(what), border \(border): \(describe(outcome).prefix(160)) followed=\(followed) last job title \(titles)")
            }
        }
    }

    func test06QueueAddedAgain() async throws {
        let ppd = environment["PROBE_PPD"] ?? "", name = "SELPHY_Again"
        let generic = "/System/Library/Frameworks/ApplicationServices.framework/Frameworks/PrintCore.framework/Resources/Generic.ppd"
        let choice = PrintChoice(printer: name, paper: "")
        say("add generic: " + shell("sudo lpadmin -p \(name) -E -v ipp://127.0.0.1:8632/ipp/print -P \(generic) 2>&1 | tail -1"))
        try await Task.sleep(for: .seconds(2))
        let service = PrintService()
        say("generic driver: \(describe(await service.print(files: [try photo()], fit: .fit, remembered: choice, showsPanel: false, in: nil)).prefix(150))")
        say("remove: " + shell("sudo lpadmin -x \(name) 2>&1"))
        try await Task.sleep(for: .seconds(2))
        say("removed: \(describe(await service.print(files: [try photo()], fit: .fit, remembered: choice, showsPanel: false, in: nil)))")
        say("add AirPrint: " + shell("sudo lpadmin -p \(name) -E -v ipp://127.0.0.1:8632/ipp/print -P '\(ppd)' 2>&1 | tail -1"))
        try await Task.sleep(for: .seconds(3))
        say("added again, same app session: \(describe(await service.print(files: [try photo()], fit: .fit, remembered: choice, showsPanel: false, in: nil)))")
        say("added again, app opened again: \(describe(await PrintService().print(files: [try photo()], fit: .fit, remembered: choice, showsPanel: false, in: nil)))")
    }

    /// In another process: the app really opened again.
    func test11AppOpenedAgain() async throws {
        let choice = PrintChoice(printer: "SELPHY_Again", paper: "")
        say("added again, a new process: \(describe(await PrintService().print(files: [try photo()], fit: .fit, remembered: choice, showsPanel: false, in: nil)))")
        say("its paper list: " + shell("lpoptions -p SELPHY_Again -l | grep -i pagesize | cut -c1-150"))
        _ = shell("sudo lpadmin -x SELPHY_Again")
    }

    private func trace(_ what: String, _ sheet: PrintService.SentSheet, seconds: Int, then: @escaping @MainActor (Int) -> Void) async {
        let start = ContinuousClock.now
        func t() -> Int { Int((ContinuousClock.now - start) / .seconds(1)) }
        let follower = Task { await PrintMonitor.follow(sheet, every: .seconds(1)) { self.say("\(what) +\(t())s app says: \($0)") } }
        let watcher = Task {
            var last = ""
            while !Task.isCancelled, t() < seconds {
                then(t())
                let status = await Task.detached { PrintQueue.status(of: "SELPHY_Bonjour") }.value ?? nil
                let job = sheet.job.flatMap { id in PrintQueue.jobs(on: self.selphy)?.first { $0.id == id } }
                let now = "queue \(status.map { "\($0.state)" } ?? "?") \(status?.reasons ?? []) job \(job.map { "\($0.state)" } ?? "?")"
                if now != last { self.say("\(what) +\(t())s \(now)"); last = now }
                try? await Task.sleep(for: .seconds(1))
            }
            follower.cancel()
        }
        let result = await follower.value
        say("\(what) END +\(t())s: \(result)")
        watcher.cancel()
        _ = await watcher.value
        if let job = sheet.job { _ = shell("cancel \(selphy)-\(job)") }
        control("{}")
        _ = shell("sudo cupsenable \(selphy); for i in $(seq 20); do nc -z 127.0.0.1 8632 && break; sleep 0.5; done")
        try? await Task.sleep(for: .seconds(4))
    }

    private func send() async throws -> PrintService.SentSheet {
        let outcome = await PrintService().print(files: [try photo()], fit: .fit, remembered: remembered, showsPanel: false, in: nil)
        return try XCTUnwrap(outcome.printed.first, describe(outcome))
    }

    private let printing = #"{"jstate":5,"pstate":4}"#

    func test07CancelledOnThePrinter() async throws {
        control(printing)
        await trace("cancelled on the printer", try await send(), seconds: 40) { if $0 == 6 { self.control(#"{"jstate":7,"jreason":"job-canceled-at-device"}"#) } }
        control(printing)
        await trace("stopped by the printer", try await send(), seconds: 40) { if $0 == 6 { self.control(#"{"jstate":8,"jreason":"aborted-by-system"}"#) } }
    }

    func test08SwitchedOffHalfWay() async throws {
        control(printing)
        await trace("switched off half way and on again", try await send(), seconds: 110) {
            if $0 == 6 { self.control(#"{"quit":1}"#) }
            if $0 == 60 { self.control(#"{"notfound":1}"#) }
        }
    }

    func test09OffFromTheStart() async throws {
        control(#"{"quit":1}"#)
        try await Task.sleep(for: .seconds(1))
        await trace("off from the start", try await send(), seconds: 75) { _ in }
        say("before the next print: \(await PrintMonitor.problemBeforePrinting(selphy) ?? "no problem")")
    }

    func test10NoPaper() async throws {
        control(#"{"jstate":6,"pstate":5,"reasons":["media-empty-error"]}"#)
        await trace("no paper, then loaded", try await send(), seconds: 40) { if $0 == 14 { self.control(self.printing) }; if $0 == 22 { self.control("{}") } }
        control(#"{"jstate":6,"pstate":5,"reasons":["other-error"]}"#)
        await trace("an unnamed error", try await send(), seconds: 15) { _ in }
    }
}
