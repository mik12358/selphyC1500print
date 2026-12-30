import XCTest
@testable import SELPHYCP1500Print

/// The settings of the printer's own menu: how they are asked for, read and spoken of.
final class PrinterSettingsTests: XCTestCase {
    private let selphy = "Canon SELPHY CP1500"

    /// A status as the CP1500 sends it, with the bytes the owner found (Documentation/CPNP.md).
    private func status(finish: UInt8 = 1, imageOptimize: UInt8 = 1) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: 512)
        bytes[0] = 1; bytes[2] = 4; bytes[3] = 4
        bytes[43] = finish
        bytes[44] = imageOptimize
        return bytes
    }

    private func answer(_ status: [UInt8], id: (UInt8, UInt8), refusal: UInt8 = 0) -> [UInt8] {
        Array("CPNP".utf8) + [0x81, 0x20, refusal, 0, id.0, id.1, 0, 0, 0, 0, 2, 0] + status
    }

    // MARK: The protocol

    func testTheMenuSettingsAreReadFromTheStatus() {
        XCTAssertEqual(CPNP.Status(bytes: status()), .init(imageOptimize: false, finish: .glossy, paper: .postcard, ink: .postcard))
        XCTAssertEqual(CPNP.Status(bytes: status(finish: 3, imageOptimize: 2)), .init(imageOptimize: true, finish: .semiGloss, paper: .postcard, ink: .postcard))
        XCTAssertEqual(CPNP.Status(bytes: status(finish: 4)), .init(imageOptimize: false, finish: .satin, paper: .postcard, ink: .postcard))
        XCTAssertEqual(CPNP.Status(bytes: status(finish: 2, imageOptimize: 0)), .init(imageOptimize: nil, finish: nil, paper: .postcard, ink: .postcard),
                       "a value never seen is not guessed")
        XCTAssertNil(CPNP.Status(bytes: [1, 0, 4, 4]))
    }

    func testOnlyTheAnswerToTheQuestionIsTaken() {
        let id: (UInt8, UInt8) = (7, 9)
        XCTAssertEqual(CPNP.statusRequest(id: id), [0x43, 0x50, 0x4E, 0x50, 1, 0x20, 0, 0, 7, 9, 0, 0, 0, 0, 0, 0])
        XCTAssertEqual(CPNP.status(in: answer(status(), id: id), id: id), status())
        XCTAssertNil(CPNP.status(in: answer(status(), id: (7, 8)), id: id), "the answer to someone else")
        XCTAssertNil(CPNP.status(in: answer(status(), id: id, refusal: 0x85), id: id))
        XCTAssertNil(CPNP.status(in: Array("CPNP".utf8), id: id))
        XCTAssertNil(CPNP.status(in: CPNP.statusRequest(id: id), id: id), "a question is not an answer")
    }

    /// A printer on this Mac that lets the first `silent` questions fall (nil: all of them).
    private func withPrinter(silent: Int?, _ body: (UInt16) -> Void) throws -> Int {
        let descriptor = socket(AF_INET, SOCK_DGRAM, 0)
        XCTAssertGreaterThanOrEqual(descriptor, 0)
        defer { close(descriptor) }
        var address = sockaddr_in()
        address.sin_family = sa_family_t(AF_INET)
        address.sin_addr.s_addr = inet_addr("127.0.0.1")
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        let port: UInt16? = withUnsafeMutablePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                guard Darwin.bind(descriptor, $0, length) == 0, getsockname(descriptor, $0, &length) == 0 else { return nil }
                return $0.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { UInt16(bigEndian: $0.pointee.sin_port) }
            }
        }
        let bound = try XCTUnwrap(port)
        let printer = Printer(descriptor: descriptor, silent: silent, head: answer([], id: (0, 0)), status: status(finish: 4, imageOptimize: 2))
        let finished = expectation(description: "the printer is off")
        Thread.detachNewThread {
            printer.run()
            finished.fulfill()
        }
        body(bound)
        printer.stop()
        wait(for: [finished], timeout: 5)
        return printer.questions
    }

    private final class Printer: Sendable {
        private let descriptor: Int32, silent: Int?, head: [UInt8], status: [UInt8]
        private let state = Guarded((questions: 0, stopped: false))
        var questions: Int { state.withLock { $0.questions } }

        init(descriptor: Int32, silent: Int?, head: [UInt8], status: [UInt8]) {
            self.descriptor = descriptor; self.silent = silent; self.head = head; self.status = status
        }

        func stop() { state.withLock { $0.stopped = true } }

        func run() {
            while !state.withLock({ $0.stopped }) {
                var ready = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
                guard poll(&ready, 1, 50) > 0 else { continue }
                var buffer = [UInt8](repeating: 0, count: 256)
                var sender = sockaddr()
                var length = socklen_t(MemoryLayout<sockaddr>.size)
                guard recvfrom(descriptor, &buffer, buffer.count, 0, &sender, &length) == 16 else { continue }
                let count = state.withLock { $0.questions += 1; return $0.questions }
                guard let silent, count > silent else { continue }
                var packet = head + status
                packet[8] = buffer[8]; packet[9] = buffer[9]
                _ = sendto(descriptor, packet, packet.count, 0, &sender, length)
            }
        }
    }

    func testAQuestionLeftUnansweredIsAskedAgain() throws {
        let asked = try withPrinter(silent: 2) { port in
            XCTAssertEqual(CPNP.ask("127.0.0.1", port: port, attempts: 4, wait: 0.3), .init(imageOptimize: true, finish: .satin, paper: .postcard, ink: .postcard))
        }
        XCTAssertEqual(asked, 3)
    }

    func testAPrinterThatNeverAnswersIsGivenUp() throws {
        let start = ContinuousClock.now
        let asked = try withPrinter(silent: nil) { port in
            XCTAssertNil(CPNP.ask("127.0.0.1", port: port, attempts: 3, wait: 0.1))
        }
        XCTAssertEqual(asked, 3)
        XCTAssertGreaterThanOrEqual(start.duration(to: .now), .milliseconds(290))
    }

    // MARK: The address of the printer

    func testTheAddressComesFromTheQueue() {
        XCTAssertEqual(PrinterAddress(deviceURI: "dnssd://Canon%20SELPHY%20CP1500._ipp._tcp.local./?uuid=00000000-0000-1000-8000"),
                       .service(name: selphy, type: "_ipp._tcp", domain: "local"))
        XCTAssertEqual(PrinterAddress(deviceURI: "ipps://SELPHY%20v1.0%20%40casa._ipps._tcp.local:631/ipp/print"),
                       .service(name: "SELPHY v1.0 @casa", type: "_ipps._tcp", domain: "local"))
        XCTAssertEqual(PrinterAddress(deviceURI: "ipp://192.168.1.40:631/ipp/print"), .host("192.168.1.40"))
        XCTAssertEqual(PrinterAddress(deviceURI: "ipp://selphy.local/ipp/print"), .host("selphy.local"))
        XCTAssertEqual(PrinterAddress(deviceURI: "ipp://[fe80::1]:631/ipp/print"), .host("fe80::1"))
        XCTAssertEqual(PrinterAddress(deviceURI: "usb://Canon/SELPHY%20CP1500?serial=1"), .usb)
        XCTAssertEqual(PrinterAddress(deviceURI: "ippusb://Canon%20SELPHY%20CP1500._ipp._tcp.local./"), .usb)
        XCTAssertNil(PrinterAddress(deviceURI: ""))
        XCTAssertNil(PrinterAddress(deviceURI: "file:/dev/null"))
        XCTAssertNil(PrinterAddress.usb.resolvedHost())
    }

    func testTheQueueSaysWhereItsPrinterIs() async throws {
        guard ProcessInfo.processInfo.environment["SELPHY_TEST_PRINT_QUEUE"] != nil else { throw XCTSkip("no test queue") }
        let status = try XCTUnwrap(PrintQueue.status(of: "Canon_SELPHY_CP1500") ?? nil)
        XCTAssertEqual(PrinterAddress(deviceURI: status.deviceURI), .host("127.0.0.1"), status.deviceURI)
        let missing = await PrinterSettingsReader.ask("No such printer")
        XCTAssertNil(missing)
    }

    // MARK: Which printer, and what is shown

    @MainActor
    private func makeSettings() throws -> AppSettings {
        let suite = "selphy-printer-settings-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
    }

    @MainActor
    func testTheSelphyUsedLastIsReadElseTheFirstOne() async throws {
        let settings = try makeSettings()
        let states: [String: PrinterSettingsReader.State] = [
            "SELPHY A": .read(.init(imageOptimize: true, finish: .glossy), printer: "SELPHY A"),
            "SELPHY B": .read(.init(imageOptimize: false, finish: .satin), printer: "SELPHY B"),
        ]
        let reader = PrinterSettingsReader(settings: settings, printers: { ["Laser", "SELPHY A", "SELPHY B"] }, ask: { states[$0] })
        XCTAssertEqual(reader.state, .checking)
        await reader.read()
        XCTAssertEqual(reader.state, states["SELPHY A"])
        settings.printChoice = PrintChoice(printer: "SELPHY B", paper: "")
        await reader.read()
        XCTAssertEqual(reader.state, states["SELPHY B"])
        settings.printChoice = PrintChoice(printer: "Laser", paper: "")
        let onLaser = await reader.imageOptimize(on: "Laser")
        XCTAssertNil(onLaser, "the SELPHY's setting says nothing about another printer")
        let onA = await reader.imageOptimize(on: "SELPHY A")
        XCTAssertEqual(onA, true)

        let none = PrinterSettingsReader(settings: settings, printers: { ["Laser"] }, ask: { states[$0] })
        await none.read()
        XCTAssertEqual(none.state, .unavailable(.noPrinter))
    }

    @MainActor
    func testASettingNoLongerReadIsNotShownAsThePresentOne() async throws {
        let settings = try makeSettings()
        let answers = Guarded<[PrinterSettingsReader.State]>([.read(.init(imageOptimize: true, finish: .glossy), printer: selphy),
                                                            .unavailable(.noAnswer)])
        let asked = Guarded(0)
        let reader = PrinterSettingsReader(settings: settings, printers: { ["Canon SELPHY CP1500"] }, ask: { _ in
            asked.withLock { $0 += 1 }
            return answers.withLock { $0.count > 1 ? $0.removeFirst() : $0[0] }
        })
        await reader.read()
        await reader.read()
        XCTAssertEqual(reader.state, .unavailable(.noAnswer))
        let known = await reader.imageOptimize(on: selphy)
        XCTAssertNil(known)
        XCTAssertEqual(asked.withLock { $0 }, 2, "a printer just found silent is not waited for before printing")
    }

    @MainActor
    func testThePrinterIsLeftAloneWhileNobodyCanSeeTheSettings() async throws {
        let asked = Guarded(0)
        var onScreen = true
        let reader = PrinterSettingsReader(settings: try makeSettings(), printers: { ["Canon SELPHY CP1500"] }, ask: { name in
            asked.withLock { $0 += 1 }
            return .read(.init(imageOptimize: true, finish: .glossy), printer: name)
        }, isOnScreen: { onScreen })
        let following = Task { await reader.follow(every: .milliseconds(5)) }
        while asked.withLock({ $0 }) < 3 { try await Task.sleep(for: .milliseconds(5)) }
        onScreen = false
        while reader.state != .checking { try await Task.sleep(for: .milliseconds(5)) }
        let count = asked.withLock { $0 }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(asked.withLock { $0 }, count)
        XCTAssertEqual(reader.state, .checking, "what was read before is not the present setting")
        following.cancel()
        await following.value
    }

    @MainActor
    func testTheNoticeSpeaksOfImageOptimizeOnlyWhenItMatters() {
        XCTAssertFalse(PrintAlerts.noticeText(imageOptimize: false).contains("Image Optimize"))
        XCTAssertTrue(PrintAlerts.noticeText(imageOptimize: true).hasPrefix("Image Optimize is on"))
        XCTAssertTrue(PrintAlerts.noticeText(imageOptimize: nil).contains("switch Image Optimize off"))
        for known in [nil, true, false] {
            XCTAssertTrue(PrintAlerts.noticeText(imageOptimize: known).contains("n the print dialog keep the printer and paper proposed"))
        }
    }

    @MainActor
    func testTheValidationPromptComparesTheSettingWithTheOneNeeded() {
        func kind(_ on: Bool?, needed: Bool) -> MessageKind {
            SheetSettingCheck.message(for: .read(.init(imageOptimize: on, finish: .glossy), printer: selphy), needed: needed).kind
        }
        XCTAssertEqual(kind(false, needed: false), .success)
        XCTAssertEqual(kind(true, needed: true), .success)
        XCTAssertEqual(kind(true, needed: false), .warning)
        XCTAssertEqual(kind(false, needed: true), .warning)
        XCTAssertEqual(kind(nil, needed: true), .info)
        XCTAssertEqual(SheetSettingCheck.message(for: .unavailable(.usb), needed: false).kind, .info)
        XCTAssertEqual(SheetSettingCheck.message(for: .checking, needed: false).kind, .progress)
    }
}
