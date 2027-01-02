import AppKit
import XCTest
@testable import SELPHYCP1500Print

@MainActor
final class AppLifecycleTests: XCTestCase {
    func testClosingTheLastWindowQuitsTheApp() {
        XCTAssertTrue(AppDelegate().applicationShouldTerminateAfterLastWindowClosed(NSApplication.shared))
    }

    /// Counts how often macOS asks whether to quit, and never does.
    private final class Asked: NSObject, NSApplicationDelegate {
        var times = 0
        func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
            times += 1
            return false
        }
    }

    /// The window that asks how many sheets are loaded does not count: closing it does not quit the app, and the app
    /// does not stay open, without windows, because of it.
    func testTheQuestionAboutThePaperDoesNotDecideWhenTheAppQuits() throws {
        HostedView.prepareApplication()
        let suite = "selphy-lifecycle-\(UUID().uuidString)"
        defer { UserDefaults().removePersistentDomain(forName: suite) }
        let app = NSApplication.shared, before = app.delegate, asked = Asked()
        app.delegate = asked
        defer { app.delegate = before }
        func pump(_ seconds: TimeInterval) { RunLoop.current.run(until: Date().addingTimeInterval(seconds)) }
        func makeWindow() -> NSWindow {
            let window = NSWindow(contentRect: CGRect(x: 100, y: 100, width: 300, height: 200), styleMask: [.titled, .closable, .miniaturizable],
                                  backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.orderFrontRegardless()
            return window
        }
        var window = makeWindow()
        pump(0.5)
        window.close()
        pump(1)
        try XCTSkipIf(asked.times == 0, "macOS does not ask in this test run")

        let reload = PaperReload(settings: AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite))))
        let popUp = PaperReloadPopUp(reload: reload, isBusy: { false })
        popUp.follow()
        func ask() {
            reload.note(CPNP.Status(paper: .missing), of: "Canon SELPHY CP1500")
            reload.note(CPNP.Status(paper: .postcard), of: "Canon SELPHY CP1500")
            pump(1)
        }
        window = makeWindow()
        ask()
        let panel = try XCTUnwrap(popUp.panel)
        XCTAssertTrue(panel.isVisible)
        asked.times = 0
        panel.performClose(nil)
        pump(1)
        XCTAssertFalse(panel.isVisible)
        XCTAssertFalse(reload.isAsking)
        XCTAssertEqual(asked.times, 0, "the main window is open")
        ask()
        XCTAssertTrue(panel.isVisible)
        window.close()
        pump(1)
        XCTAssertEqual(asked.times, 1, "the last window of the app is closed")
        reload.dismiss()
        pump(0.5)
    }
}
