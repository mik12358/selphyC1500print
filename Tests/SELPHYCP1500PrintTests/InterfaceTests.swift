import AppKit
import ApplicationServices
import Observation
import SwiftUI
import XCTest
@testable import SELPHYCP1500Print

/// A SwiftUI view hosted in a real, off-screen window, read and driven through its accessibility
/// tree (what VoiceOver and UI tests see), with the AppKit controls underneath as a fallback for
/// menus and switches. The run loop is pumped between steps so that SwiftUI applies its updates.
@MainActor
final class HostedView {
    struct Node {
        let object: NSObject
        let role: String
        /// Label, title, value and help; for a control without its own label, also the text just
        /// before it (a Form row: "Language" [English ▾], "Show the notice…" [switch]).
        let texts: [String]
        let enabled: Bool
        let depth: Int
        /// The current value of a pop-up menu or switch.
        let value: String?

        func matches(_ text: String) -> Bool { texts.contains(text) }
        func mentions(_ text: String) -> Bool { texts.contains { $0.contains(text) } }
    }

    let window: NSWindow
    let host: NSView

    init<V: View>(_ view: V, size: CGSize = CGSize(width: 1024, height: 660)) {
        Self.prepareApplication()
        let host = NSHostingView(rootView: view)
        // The toolbar is part of the window, as in the app: SwiftUI installs it on the window.
        host.sceneBridgingOptions = [.toolbars, .title]
        host.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderBack(nil)
        self.window = window
        self.host = host
        pump(0.5)
    }

    /// Takes the window apart while nothing else is laid out: its toolbar and content views are
    /// released here, not later during the layout of the next test's window.
    func close() {
        window.toolbar = nil
        window.contentView = nil
        window.close()
        pump(0.1)
    }

    /// Whether SwiftUI exposes its accessibility tree in this process (it does not when no
    /// assistive client has asked for it, as on a CI runner without accessibility permission).
    static var accessibilityAvailable: Bool {
        if let cachedAvailability { return cachedAvailability }
        let probe = HostedView(Button("Accessibility probe") {}.padding(), size: CGSize(width: 300, height: 120))
        defer { probe.close() }
        var available = probe.waitUntil(timeout: 1) { probe.control("Accessibility probe") != nil }
        if !available {
            clientStatus = AccessibilityClient.connect(pumping: probe)
            available = probe.waitUntil(timeout: 3) { probe.control("Accessibility probe") != nil }
        }
        cachedAvailability = available
        return available
    }

    private static var cachedAvailability: Bool?
    static var clientStatus = "not needed"
    private static var launched = false

    /// A test process creates NSApplication but never finishes launching it, so the app has no
    /// accessibility service; finishing the launch once gives it one, as in the real app.
    static func prepareApplication() {
        _ = NSApplication.shared
        guard !launched else { return }
        launched = true
        NSApp.setActivationPolicy(.accessory)
        NSApp.finishLaunching()
    }

    /// The window as drawn (what a person sees), for comparisons before and after a change.
    func image() -> NSBitmapImageRep? {
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        return rep
    }

    /// Share of pixels that differ visibly between two drawings of the same window.
    static func difference(_ a: NSBitmapImageRep, _ b: NSBitmapImageRep) -> Double {
        guard a.pixelsWide == b.pixelsWide, a.pixelsHigh == b.pixelsHigh,
              let pa = a.bitmapData, let pb = b.bitmapData else { return 1 }
        var differing = 0
        let step = 2
        var total = 0
        for y in stride(from: 0, to: a.pixelsHigh, by: step) {
            for x in stride(from: 0, to: a.pixelsWide, by: step) {
                total += 1
                let ia = y * a.bytesPerRow + x * a.bitsPerPixel / 8
                let ib = y * b.bytesPerRow + x * b.bitsPerPixel / 8
                var delta = 0
                for c in 0..<3 { delta = max(delta, abs(Int(pa[ia + c]) - Int(pb[ib + c]))) }
                if delta > 24 { differing += 1 }
            }
        }
        return Double(differing) / Double(max(1, total))
    }

    /// Waits until the drawing differs from `reference` by more than `threshold` (or, with
    /// `same`, until it matches it again); returns the last difference.
    @discardableResult
    func waitForDrawing(comparedWith reference: NSBitmapImageRep, changed: Bool, threshold: Double = 0.002,
                        timeout: TimeInterval = 5) -> Double {
        var last = changed ? 0 : 1.0
        _ = waitUntil(timeout: timeout) {
            guard let now = image() else { return false }
            last = Self.difference(reference, now)
            return changed ? last > threshold : last <= threshold
        }
        return last
    }

    func pump(_ seconds: TimeInterval = 0.2) {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            host.layoutSubtreeIfNeeded()
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        } while Date() < end
    }

    /// Pumps the run loop until `condition` holds or the time runs out; returns whether it held.
    @discardableResult
    func waitUntil(timeout: TimeInterval = 5, _ condition: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while Date() < end {
            if condition() { return true }
            pump(0.1)
        }
        return condition()
    }

    // MARK: Accessibility tree

    private static func string(_ object: NSObject, _ key: String) -> String? {
        guard object.responds(to: NSSelectorFromString(key)) else { return nil }
        let value = object.value(forKey: key)
        if let text = value as? String { return text }
        if let text = value as? NSAttributedString { return text.string }
        return nil
    }

    private static func children(of object: NSObject) -> [NSObject] {
        guard object.responds(to: NSSelectorFromString("accessibilityChildren")) else { return [] }
        return (object.value(forKey: "accessibilityChildren") as? [Any] ?? []).compactMap { $0 as? NSObject }
    }

    func nodes() -> [Node] {
        var result: [Node] = []
        var seen = Set<ObjectIdentifier>()
        func visit(_ object: NSObject, depth: Int, precedingText: String?) {
            guard depth < 60, seen.insert(ObjectIdentifier(object)).inserted else { return }
            let role = Self.string(object, "accessibilityRole") ?? ""
            var texts: [String] = []
            for key in ["accessibilityLabel", "accessibilityTitle", "accessibilityValue", "accessibilityHelp"] {
                if let text = Self.string(object, key), !text.isEmpty { texts.append(text) }
            }
            var value: String?
            if object.responds(to: NSSelectorFromString("accessibilityValue")) {
                let raw = object.value(forKey: "accessibilityValue")
                value = (raw as? String) ?? (raw as? NSNumber).map { $0.stringValue }
            }
            if Self.controlRoles.contains(role), let precedingText, !texts.contains(precedingText) {
                texts.append(precedingText)
            }
            if let control = object as? NSButton, !control.title.isEmpty { texts.append(control.title) }
            if let field = object as? NSTextField, !field.stringValue.isEmpty { texts.append(field.stringValue) }
            var enabled = true
            if object.responds(to: NSSelectorFromString("isAccessibilityEnabled")) {
                enabled = (object.value(forKey: "accessibilityEnabled") as? Bool) ?? true
            }
            if let control = object as? NSControl { enabled = enabled && control.isEnabled }
            result.append(Node(object: object, role: role, texts: texts, enabled: enabled, depth: depth, value: value))
            var text: String?
            for child in Self.children(of: object) + ((object as? NSView)?.subviews ?? []).map({ $0 as NSObject }) {
                visit(child, depth: depth + 1, precedingText: text)
                // The label of the next control: the last static text seen among the siblings.
                if Self.string(child, "accessibilityRole") == NSAccessibility.Role.staticText.rawValue {
                    text = Self.string(child, "accessibilityValue") ?? Self.string(child, "accessibilityLabel")
                } else if Self.controlRoles.contains(Self.string(child, "accessibilityRole") ?? "") {
                    text = nil
                }
            }
        }
        // The whole window: content and title bar with its toolbar.
        visit(window.contentView?.superview ?? host, depth: 0, precedingText: nil)
        return result
    }

    /// Everything readable in the window: labels, titles, values and help texts.
    func texts() -> [String] { nodes().flatMap(\.texts) }

    func shows(_ text: String) -> Bool { nodes().contains { $0.mentions(text) } }

    private static let controlRoles: Set<String> = [
        NSAccessibility.Role.button.rawValue, NSAccessibility.Role.checkBox.rawValue,
        NSAccessibility.Role.radioButton.rawValue, NSAccessibility.Role.popUpButton.rawValue,
        NSAccessibility.Role.menuButton.rawValue, "AXSwitch", NSAccessibility.Role.link.rawValue
    ]

    /// The control (button, switch, checkbox, link...) labelled exactly `label`.
    func control(_ label: String) -> Node? {
        nodes().first { Self.controlRoles.contains($0.role) && $0.matches(label) }
            ?? nodes().first { $0.object is NSControl && $0.matches(label) }
    }

    /// Clicks the control labelled `label`, as a user would.
    func press(_ label: String, file: StaticString = #filePath, line: UInt = #line) {
        guard let node = control(label) else {
            XCTFail("No control labelled “\(label)”. Tree:\n\(dump())", file: file, line: line)
            return
        }
        XCTAssertTrue(node.enabled, "“\(label)” is disabled", file: file, line: line)
        if let button = node.object as? NSButton {
            button.performClick(nil)
        } else {
            // SwiftUI switches act on the press but report it as not handled: the tests check
            // the effect instead of this result.
            _ = (node.object as AnyObject).accessibilityPerformPress?()
        }
        pump(0.3)
    }

    /// The pop-up menus (menu-style pickers) of the window.
    /// The frame of a node on the screen, as the accessibility tree reports it.
    func frame(of node: Node) -> CGRect? {
        guard node.object.responds(to: NSSelectorFromString("accessibilityFrame")) else { return nil }
        return (node.object.value(forKey: "accessibilityFrame") as? NSValue)?.rectValue
    }

    func popUpMenus() -> [Node] { nodes().filter { $0.role == NSAccessibility.Role.popUpButton.rawValue } }

    /// The value shown by the pop-up menu labelled `label` (its selected item).
    func value(of label: String) -> String? {
        popUpMenus().first { $0.matches(label) }?.value
            ?? nodes().first { Self.controlRoles.contains($0.role) && $0.matches(label) }?.value
    }

    private final class MenuPick: @unchecked Sendable {
        var opened = false
        var picked = false
        var offered: [String] = []
    }

    /// Opens a pop-up menu as a person does (press) and, in the menu that appears, picks `item`;
    /// closes the menu without choosing if it does not offer it. Returns whether it was picked.
    private func pick(_ item: String, in popUp: Node) -> Bool {
        let state = MenuPick()
        let observer = NotificationCenter.default.addObserver(
            forName: NSMenu.didBeginTrackingNotification, object: nil, queue: .main
        ) { note in
            nonisolated(unsafe) let menu = note.object as? NSMenu
            MainActor.assumeIsolated {
                guard let menu, !state.opened else { return }
                state.opened = true
                state.offered = menu.items.map(\.title)
                // Inside the menu's own event loop: pick, then close.
                DispatchQueue.main.async {
                    MainActor.assumeIsolated {
                        if let index = menu.items.firstIndex(where: { $0.title == item && $0.isEnabled }) {
                            menu.cancelTrackingWithoutAnimation()
                            menu.performActionForItem(at: index)
                            state.picked = true
                        } else {
                            menu.cancelTrackingWithoutAnimation()
                        }
                    }
                }
                // Never leave a menu open (it would block the test).
                DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
                    MainActor.assumeIsolated { menu.cancelTracking() }
                }
            }
        }
        defer { NotificationCenter.default.removeObserver(observer) }
        _ = (popUp.object as AnyObject).accessibilityPerformPress?()
        waitUntil(timeout: 4) { state.picked || (state.opened && !state.offered.contains(item)) }
        pump(0.3)
        return state.picked
    }

    /// Chooses `item` in the pop-up menu that offers it (a menu-style Picker), as a person would:
    /// open the menu, click the item.
    /// Does what an accessibility action named `action` does (also in the menu of a photo of the list), on the control
    /// whose label contains `label`.
    func perform(_ action: String, on label: String, file: StaticString = #filePath, line: UInt = #line) {
        for node in nodes() where node.texts.contains(where: { $0.contains(label) }) {
            guard node.object.responds(to: NSSelectorFromString("accessibilityCustomActions")),
                  let actions = node.object.value(forKey: "accessibilityCustomActions") as? [NSAccessibilityCustomAction],
                  let found = actions.first(where: { $0.name == action }) else { continue }
            if let handler = found.handler { _ = handler() } else if let target = found.target, let selector = found.selector {
                _ = target.perform(selector, with: found)
            }
            pump(0.3)
            return
        }
        XCTFail("No “\(label)” with the action “\(action)”. Tree:\n\(dump())", file: file, line: line)
    }

    func choose(_ item: String, file: StaticString = #filePath, line: UInt = #line) {
        // Radio groups and segmented pickers show their items directly.
        if let radio = nodes().first(where: { $0.role == NSAccessibility.Role.radioButton.rawValue && $0.matches(item) }) {
            _ = (radio.object as AnyObject).accessibilityPerformPress?()
            pump(0.3)
            return
        }
        let menus = popUpMenus()
        // The menu already showing the item first, then the others.
        for popUp in menus.sorted(by: { ($0.value == item ? 0 : 1) < ($1.value == item ? 0 : 1) }) {
            if pick(item, in: popUp) { return }
        }
        XCTFail("No pop-up menu offers “\(item)” (menus: \(menus.map(\.texts))). Tree:\n\(dump())", file: file, line: line)
    }

    func dump(limit: Int = 400) -> String {
        nodes().prefix(limit).map { node in
            String(repeating: " ", count: min(node.depth, 30)) + "\(node.role) \(node.texts)\(node.value.map { " = \($0)" } ?? "")\(node.enabled ? "" : " [disabled]")"
        }.joined(separator: "\n")
    }
}

/// Talks to this process through the system accessibility API, as VoiceOver would, so that
/// SwiftUI builds its accessibility tree. Runs on another thread: the main thread answers.
@MainActor
enum AccessibilityClient {
    private final class Box: @unchecked Sendable {
        let lock = NSLock()
        var text = ""
        var done = false
    }

    static func connect(pumping window: HostedView) -> String {
        let box = Box()
        let pid = getpid()
        let thread = Thread {
            let app = AXUIElementCreateApplication(pid)
            AXUIElementSetMessagingTimeout(app, 3)
            let manual = AXUIElementSetAttributeValue(app, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            var windows: CFTypeRef?
            let copy = AXUIElementCopyAttributeValue(app, kAXWindowsAttribute as CFString, &windows)
            var described: [String] = []
            for element in (windows as? [AXUIElement]) ?? [] {
                var children: CFTypeRef?
                AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &children)
                described.append("\((children as? [AnyObject])?.count ?? -1)")
            }
            box.lock.withLock {
                box.text = "trusted=\(AXIsProcessTrusted()) manual=\(manual.rawValue) windows=\(copy.rawValue) children=\(described)"
                box.done = true
            }
        }
        thread.start()
        _ = window.waitUntil(timeout: 12) { box.lock.withLock { box.done } }
        return box.lock.withLock { box.text }
    }
}

/// The interface, used the way a person uses it: every window is opened in a real window, its
/// controls are clicked and chosen, and what it then shows is read back. Together with the model
/// tests this checks the whole path control -> state -> view after the move to Observation.
@MainActor
final class InterfaceTests: XCTestCase {
    override func setUp() async throws {
        try await super.setUp()
        guard HostedView.accessibilityAvailable else {
            let reason = "The SwiftUI accessibility tree is not available: give the app running the tests (Terminal, Xcode) "
                + "access in System Settings > Privacy & Security > Accessibility. \(HostedView.clientStatus)"
            // In CI these tests must run: a silent skip would hide a broken interface.
            if ProcessInfo.processInfo.environment["CI"] == "true" { XCTFail(reason) }
            throw XCTSkip(reason)
        }
    }

    // MARK: Main window

    func testTheAccessibilityTreeIsReadable() throws {
        let settings = try interfaceSettings(profile: false)
        let window = HostedView(ContentView().environment(settings).environment(PhotoSelection()))
        defer { window.close() }
        print("Interface check tree (main window, empty):\n\(window.dump(limit: 120))")
        XCTAssertTrue(window.shows(tr("Generate corrected copies")), window.dump())
    }

    func testGenerateIsDisabledWithTheReasonUntilProfileAndPhotosAreThere() throws {
        let settings = try interfaceSettings(profile: false)
        let selection = PhotoSelection()
        let empty = HostedView(ContentView().environment(settings).environment(selection))
        defer { empty.close() }
        XCTAssertEqual(empty.control(tr("Generate corrected copies"))?.enabled, false, empty.dump())
        XCTAssertTrue(empty.shows(tr("Choose the ICC profile in Settings first.")))
        XCTAssertTrue(empty.shows(tr("Open Settings…")))
        XCTAssertTrue(empty.shows(tr("Drop photos here")))

        // Choosing the profile (in Settings) updates the open window: next reason, no warning.
        try settings.chooseProfile(at: try interfaceProfileURL())
        XCTAssertTrue(empty.waitUntil { empty.shows(tr("Add photos to the list first.")) }, empty.dump())
        XCTAssertFalse(empty.shows(tr("Open Settings…")))
        XCTAssertEqual(empty.control(tr("Generate corrected copies"))?.enabled, false)

        empty.close()
        let photos = try interfacePhotos(2)
        let shared = PhotoSelection()
        let ready = HostedView(ContentView(initialPhotos: photos).environment(settings).environment(shared))
        defer { ready.close() }
        XCTAssertTrue(ready.waitUntil { ready.control(tr("Generate corrected copies"))?.enabled == true }, ready.dump())
        XCTAssertFalse(ready.shows(tr("Add photos to the list first.")))
        // The window publishes its photos for the Statistics window and the full-screen view.
        XCTAssertTrue(ready.waitUntil { shared.photos == photos }, "\(shared.photos)")
        XCTAssertEqual(shared.selected, photos[0])
    }

    /// The main window closed while another one stays open, and opened again from the Window menu: the list
    /// is there, and the work kept on disk was not replaced by the empty list of the new window.
    func testTheMainWindowOpenedAgainHasItsList() throws {
        let settings = try interfaceSettings(profile: false)
        let photos = try interfacePhotos(2)
        let folder = photos[0].deletingLastPathComponent()
        let file = folder.appendingPathComponent("Work in progress.json")
        let work = WorkInProgress(settings: settings, file: file, receivedFolder: folder.appendingPathComponent("Received"),
                                  downloadFolder: folder.appendingPathComponent("Originals"))
        let first = HostedView(ContentView(work: work).environment(settings).environment(PhotoSelection()))
        XCTAssertTrue(first.waitUntil { work.isRestored })
        first.close()
        work.note(WorkSnapshot(photos: photos.map { WorkSnapshot.Photo(url: $0) }, selected: photos[1]))
        work.writeNow()
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        for _ in 0..<2 {
            let selection = PhotoSelection()
            let window = HostedView(ContentView(work: work).environment(settings).environment(selection))
            XCTAssertTrue(window.waitUntil { selection.photos == photos && selection.selected == photos[1] }, "\(selection.photos)")
            window.close()
            XCTAssertEqual(work.current.photos.map(\.url), photos)
        }
        work.writeNow()
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    /// The window of the test sheet makes the sheet by itself, and offers to print it only then.
    func testTheTestSheetIsMadeAndCanBeQueued() throws {
        let settings = try interfaceSettings(profile: true)
        let photo = try interfacePhotos(1)[0]
        let store = PrintRecordStore(folder: photo.deletingLastPathComponent().appendingPathComponent("records"))
        defer { PhotoEdits.shared.clear(photo) }
        var said: PrintReport.Message?
        let window = HostedView(TestSheetView(photo: photo, adjustments: .none, queue: PrintQueueModel(store: store)) { said = $0 }.environment(settings))
        defer { window.close() }
        XCTAssertTrue(window.waitUntil(timeout: 60) { window.control(tr("Add to Print Queue"))?.enabled == true }, window.dump())
        window.press(tr("Add to Print Queue"))
        XCTAssertTrue(window.waitUntil(timeout: 30) { said != nil }, window.dump())
        XCTAssertEqual(said?.kind, .success)
        XCTAssertEqual(store.queue.count, 1)
        XCTAssertEqual(PhotoEdits.shared.testSheet(of: photo)?.versions.count, 4)
    }

    /// A photo received while the window of the test sheet is open comes on screen behind it: the window stays, with its photo.
    func testTheTestSheetWindowStaysWhenAnotherPhotoComesOnScreen() throws {
        let settings = try interfaceSettings(profile: true)
        let photos = try interfacePhotos(2)
        let selection = PhotoSelection()
        selection.photos = photos
        selection.selected = photos[0]
        let queue = PrintQueueModel(store: PrintRecordStore(folder: photos[0].deletingLastPathComponent().appendingPathComponent("records")))
        struct Panel: View {
            let selection: PhotoSelection
            var body: some View {
                if let photo = selection.selected { AdjustmentsPanel(photo: photo, photos: selection.photos, analysis: PreviewAnalysis()) }
            }
        }
        let window = HostedView(Panel(selection: selection).environment(settings).environment(queue), size: CGSize(width: 300, height: 800))
        defer { window.close() }
        window.press(tr("Test sheet…"))
        XCTAssertTrue(window.waitUntil { window.window.attachedSheet != nil }, window.dump())
        let sheet = window.window.attachedSheet
        selection.selected = photos[1]
        window.pump(1)
        XCTAssertNotNil(sheet)
        XCTAssertTrue(window.window.attachedSheet === sheet, "still open")
        if let sheet { window.window.endSheet(sheet) }
    }

    func testGeneratingTheCopiesShowsThemAndThePrintActionsAndClearingRemovesThem() throws {
        let settings = try interfaceSettings(profile: true)
        let selection = PhotoSelection()
        let photos = try interfacePhotos(2)
        let window = HostedView(ContentView(initialPhotos: photos).environment(settings).environment(selection))
        defer { window.close() }
        XCTAssertTrue(window.waitUntil { window.control(tr("Generate corrected copies"))?.enabled == true }, window.dump())

        window.press(tr("Generate corrected copies"))
        let ready = trn(2, one: "1 copy ready", other: "%d copies ready")
        XCTAssertTrue(window.waitUntil(timeout: 30) { window.shows(ready) }, window.dump())
        // The preview turns to the Postcard layout, to see the copies on the sheet.
        XCTAssertTrue(window.waitUntil { window.shows(tr("Postcard 100 × 148 mm")) }, window.dump())
        XCTAssertEqual(window.control(tr("Print…"))?.enabled, true, window.dump())
        XCTAssertEqual(window.control(tr("Save"))?.enabled, true, window.dump())
        XCTAssertNotNil(window.control(tr("Save to a folder…")), window.dump())
        XCTAssertTrue(window.shows(tr("Show in Finder")))
        // Each photo of the list says its copy is ready; a change of settings makes them outdated.
        XCTAssertTrue(window.shows(tr("Copy ready")), window.dump())
        // An adjusted photo has a copy to update, which printing makes again first: the command stays; back to 0, it is ready again.
        PhotoEdits.shared.set(20, of: .contrast, for: photos[1])
        XCTAssertTrue(window.waitUntil { window.shows(tr("Copy to update")) && window.shows(tr("Copy ready")) }, window.dump())
        XCTAssertEqual(window.control(tr("Print…"))?.enabled, true, window.dump())
        PhotoEdits.shared.clear(photos[1])
        XCTAssertTrue(window.waitUntil { !window.shows(tr("Copy to update")) }, window.dump())
        PhotoEdits.shared.set(20, of: .contrast, for: photos[1])
        settings.renderingIntent = settings.renderingIntent == .perceptual ? .saturation : .perceptual
        XCTAssertTrue(window.waitUntil { window.shows(tr("Settings changed")) && window.shows(tr("Generate again")) }, window.dump())
        XCTAssertEqual(window.control(tr("Print…"))?.enabled, false, "outdated copies are not printed")

        window.press(tr("Clear"))
        XCTAssertTrue(window.waitUntil { !window.shows(ready) }, window.dump())
        XCTAssertTrue(PhotoEdits.shared.adjusted.isEmpty, "the adjustments go with the photos")
        XCTAssertTrue(window.shows(tr("Drop photos here")))
        XCTAssertEqual(window.control(tr("Generate corrected copies"))?.enabled, false)
        XCTAssertTrue(window.shows(tr("Add photos to the list first.")))
        XCTAssertTrue(window.waitUntil { selection.photos.isEmpty })
    }

    /// A photo left out stays in the list; its copy, once made, is there again with it.
    func testAPhotoLeftOutIsNotConvertedNorPrinted() throws {
        let settings = try interfaceSettings(profile: true)
        let selection = PhotoSelection()
        let photos = try interfacePhotos(2)
        let window = HostedView(ContentView(initialPhotos: photos).environment(settings).environment(selection))
        defer { window.close() }
        let first = trf("Print %@ with the others", photos[0].lastPathComponent), second = trf("Print %@ with the others", photos[1].lastPathComponent)
        let one = trn(1, one: "1 copy ready", other: "%d copies ready"), both = trn(2, one: "1 copy ready", other: "%d copies ready")
        XCTAssertTrue(window.waitUntil { window.control(second) != nil && window.control(tr("Generate corrected copies"))?.enabled == true }, window.dump())
        window.press(second)
        XCTAssertTrue(window.waitUntil { window.shows(tr("Left out of the print")) }, window.dump())
        window.press(tr("Generate corrected copies"))
        XCTAssertTrue(window.waitUntil(timeout: 30) { window.shows(one) }, window.dump())
        XCTAssertEqual(selection.photos, photos, "still in the list")
        // It has no copy: they are made again, for both.
        window.press(second)
        XCTAssertTrue(window.waitUntil { !window.shows(one) && !window.shows(tr("Left out of the print")) }, window.dump())
        XCTAssertEqual(window.control(tr("Print…"))?.enabled, false)
        window.press(tr("Generate corrected copies"))
        XCTAssertTrue(window.waitUntil(timeout: 30) { window.shows(both) }, window.dump())
        // Left out and back: nothing to make again.
        window.press(first)
        XCTAssertTrue(window.waitUntil { window.shows(one) }, window.dump())
        XCTAssertEqual(window.control(tr("Print…"))?.enabled, true)
        window.press(first)
        XCTAssertTrue(window.waitUntil { window.shows(both) }, window.dump())
        // None: nothing to print, and why.
        window.press(first)
        window.press(second)
        XCTAssertTrue(window.waitUntil { window.shows(tr("No photo of the list is set to print: tick at least one.")) }, window.dump())
        XCTAssertEqual(window.control(tr("Print…"))?.enabled, false)
        XCTAssertEqual(window.control(tr("Generate corrected copies"))?.enabled, false)
        // One left out goes from the list: the copy of the other is still there.
        window.press(first)
        XCTAssertTrue(window.waitUntil { window.shows(one) }, window.dump())
        window.perform(tr("Remove from list"), on: photos[1].lastPathComponent)
        XCTAssertTrue(window.waitUntil { selection.photos == [photos[0]] }, window.dump())
        XCTAssertTrue(window.shows(one), window.dump())
        XCTAssertEqual(window.control(tr("Print…"))?.enabled, true)
    }

    func testTheMenusOfTheMainWindowAndTheSettingsStayInStep() throws {
        let settings = try interfaceSettings(profile: true)
        let photos = try interfacePhotos(1)
        let window = HostedView(ContentView(initialPhotos: photos).environment(settings).environment(PhotoSelection()))
        defer { window.close() }
        let saturation = RenderingIntent.saturation.title
        let relative = RenderingIntent.relativeColorimetric.title

        // Menu -> setting.
        window.choose(saturation)
        XCTAssertEqual(settings.renderingIntent, .saturation)
        window.choose(OutputFormat.jpeg.title)
        XCTAssertEqual(settings.outputFormat, .jpeg)
        // Setting (changed elsewhere, e.g. in Settings or Statistics) -> menu.
        settings.renderingIntent = .relativeColorimetric
        XCTAssertTrue(window.waitUntil { window.value(of: tr("Rendering intent")) == relative }, window.dump())
        settings.outputFormat = .png
        XCTAssertTrue(window.waitUntil { window.value(of: tr("Output file format")) == OutputFormat.png.title })
    }

    func testThePreviewViewMenuSwitchesTheView() throws {
        let settings = try interfaceSettings(profile: true)
        let photos = try interfacePhotos(1)
        let window = HostedView(ContentView(initialPhotos: photos).environment(settings).environment(PhotoSelection()))
        defer { window.close() }
        let compareHint = tr("Left: predicted print without correction. Right: with correction. Drag to move the divider.")

        window.choose(tr("Compare"))
        XCTAssertTrue(window.waitUntil(timeout: 20) { window.shows(compareHint) }, window.dump())
        window.choose(tr("Original"))
        XCTAssertTrue(window.waitUntil { !window.shows(compareHint) }, window.dump())
        // Correction by ΔE: the slider starts at the photo's largest ΔE00, with no pixel corrected.
        window.choose(tr("Correction by ΔE"))
        XCTAssertTrue(window.waitUntil(timeout: 20) { window.shows(PreviewPanel.revealHint) }, window.dump())
        let noneCorrected = String(trf("Corrected: %.1f%% of pixels; the largest ΔE00 of this photo is %.1f.", 0.0, 0.0)
            .prefix { $0 != ";" })
        XCTAssertTrue(window.waitUntil { window.shows(noneCorrected) }, window.dump())
    }

    func testThePostcardLayoutControlsStayInTheirPlace() throws {
        let settings = try interfaceSettings(profile: true)
        let photos = try interfacePhotos(1)
        let window = HostedView(ContentView(initialPhotos: photos).environment(settings).environment(PhotoSelection()))
        defer { window.close() }
        for language in AppLanguage.allCases {
            settings.language = language
            let caption = tr("The whole photo is printed; the rest of the paper stays white.")
            window.choose(tr("Postcard layout"))
            XCTAssertTrue(window.waitUntil(timeout: 20) { window.shows(caption) }, window.dump())
            window.pump(0.3)
            let nodes = window.nodes()
            let staticText = NSAccessibility.Role.staticText.rawValue
            let text = try XCTUnwrap(window.frame(of: try XCTUnwrap(nodes.first { $0.role == staticText && $0.matches(caption) })))
            // The menu of the preview's bar: the inspector, further right, has the same one.
            let menus = window.popUpMenus().filter { $0.value == PhotoPlacement.fit.title }.compactMap(window.frame(of:))
            let menu = try XCTUnwrap(menus.min { $0.minX < $1.minX }, window.dump())
            XCTAssertLessThanOrEqual(menu.maxX, text.minX + 1, "\(language): the caption starts after the menu")
        }
        settings.language = .english

        // The margin: chosen in one menu, its width asked for in the inspector.
        window.choose(PhotoPlacement.margin.title)
        XCTAssertEqual(settings.photoPlacement, .margin)
        XCTAssertTrue(window.waitUntil { window.shows(tr("The whole photo with a white margin: its width is in the panel on the right.")) }, window.dump())
        XCTAssertTrue(window.shows(tr("Measured from the edge of the paper. The photo stays whole, so where its shape differs from the paper's two sides are wider.")),
                      window.dump())
        window.choose(PhotoPlacement.fill.title)
        XCTAssertEqual(settings.printFit, .fill)
        XCTAssertFalse(settings.hasPhotoMargin)
    }

    func testTheLanguageChangesTheOpenWindowsAtOnce() throws {
        let settings = try interfaceSettings(profile: false)
        let window = HostedView(ContentView().environment(settings).environment(PhotoSelection()))
        defer { window.close() }
        let english = tr("Generate corrected copies")
        XCTAssertTrue(window.shows(english))
        settings.language = .italian
        let italian = tr("Generate corrected copies")
        XCTAssertNotEqual(english, italian)
        XCTAssertTrue(window.waitUntil { window.shows(italian) }, window.dump())
        // The words are in more than one place, and the toolbar may follow a moment after the window.
        XCTAssertTrue(window.waitUntil { !window.shows(english) }, window.dump())
    }

    // MARK: The work in progress (1.4)

    func testTheListOfTheLastSessionIsThereAgain() throws {
        let settings = try interfaceSettings(profile: false)
        let photos = try interfacePhotos(2)
        let folder = photos[0].deletingLastPathComponent()
        func open() -> WorkInProgress {
            WorkInProgress(settings: settings, file: folder.appendingPathComponent("work.json"),
                           receivedFolder: folder.appendingPathComponent("received"), downloadFolder: folder.appendingPathComponent("downloads"))
        }
        let first = open()
        let window = HostedView(ContentView(initialPhotos: photos, work: first).environment(settings).environment(PhotoSelection()))
        XCTAssertTrue(window.waitUntil { first.isRestored && window.shows(photos[1].lastPathComponent) }, window.dump())
        PhotoCaptions.shared.setCaption("Val d'Orcia", for: photos[1])
        window.pump(0.3)
        first.writeNow()
        window.close()
        PhotoCaptions.shared.setCaption("", for: photos[1])

        // The app opened again, one of the two photos deleted meanwhile.
        try FileManager.default.removeItem(at: photos[0])
        let second = open()
        let again = HostedView(ContentView(work: second).environment(settings).environment(PhotoSelection()))
        defer { again.close() }
        XCTAssertTrue(again.waitUntil(timeout: 20) { again.shows(photos[1].lastPathComponent) }, again.dump())
        XCTAssertFalse(again.shows(photos[0].lastPathComponent))
        XCTAssertTrue(again.shows(trn(1, one: "1 photo of the last session was not found (moved, deleted or on a disk not connected) and was left out.",
                                      other: "%d photos of the last session were not found (moved, deleted or on a disk not connected) and were left out.")),
                      again.dump())
        let found = try XCTUnwrap(try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .first { $0.lastPathComponent == photos[1].lastPathComponent })
        let captions = [photos[1], found, found.resolvingSymlinksInPath(), URL(fileURLWithPath: "/private" + photos[1].path)]
            .map { PhotoCaptions.shared.caption(for: $0) }
        XCTAssertTrue(captions.contains("Val d'Orcia"), "the caption comes back with its photo: \(captions)")
        for url in [photos[1], found, found.resolvingSymlinksInPath()] { PhotoCaptions.shared.setCaption("", for: url) }
    }

    // MARK: PhotoPrism (1.3)

    func testPhotoPrismAlbumsPhotosMarksAndAddingToThePrintList() throws {
        let settings = try interfaceSettings(profile: false)
        settings.usePhotoPrism = true
        settings.photoPrismAddress = FakePhotoPrism.address
        FakePhotoPrism.reset()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-photoprism-\(UUID().uuidString)", isDirectory: true)
        let library = PhotoServerLibrary(service: .photoPrism, settings: settings, secrets: MemorySecrets(FakePhotoPrism.password),
                                        session: FakePhotoPrism.session(), cacheFolder: folder)
        UserDefaults.standard.set(SidebarSource.photoPrism.rawValue, forKey: "sidebarSource")
        addTeardownBlock {
            UserDefaults.standard.removeObject(forKey: "sidebarSource")
            try? FileManager.default.removeItem(at: folder)
        }
        let window = HostedView(ContentView().environment(settings).environment(PhotoSelection()).environment(PhotoServers(settings: settings, library)),
                                size: CGSize(width: 1280, height: 800))
        defer { window.close() }
        // The albums in the sidebar, newest first; every photo in the grid, by day.
        XCTAssertTrue(window.waitUntil { window.shows("250704 - iPhone") && window.shows("250601 - Viaggio") }, window.dump())
        XCTAssertTrue(window.shows(tr("All photos")))
        XCTAssertTrue(window.shows(tr("Marked photos")))
        XCTAssertTrue(window.waitUntil { window.shows("img00.jpg") && window.shows("iphone.heic.jpg") }, window.dump())
        XCTAssertFalse(window.shows(tr("Drop photos here")), "the photos to print give way to the albums")
        XCTAssertEqual(window.control(trf("Add to print (%d)", 0))?.enabled, false)

        let jpeg = try XCTUnwrap(library.photos.first { $0.uid == "p-jpeg" })
        library.toggleMark(jpeg)
        XCTAssertTrue(window.waitUntil { window.control(trf("Add to print (%d)", 1))?.enabled == true }, window.dump())
        window.press(trf("Add to print (%d)", 1))
        // Downloaded, added to the list, and the window is back on the photos to print.
        XCTAssertTrue(window.waitUntil { window.shows(trn(1, one: "1 photo from PhotoPrism was added to the list.",
                                                          other: "%d photos from PhotoPrism were added to the list.")) }, window.dump())
        XCTAssertTrue(window.shows(trn(1, one: "1 photo", other: "%d photos")), "the list of photos to print, with the photo added")
        XCTAssertFalse(window.shows("250704 - iPhone"), "the albums give way to the photos to print")
        XCTAssertEqual(FakePhotoPrism.downloads, ["h-jpeg"])
        XCTAssertTrue(library.marked.isEmpty, "the photos added are no longer marked")
    }

    func testImmichHasItsOwnPlaceInTheSidebarAndInSettings() throws {
        let settings = try interfaceSettings(profile: false)
        settings.useImmich = true
        settings.immichAddress = FakeImmich.address
        FakeImmich.reset()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-immich-\(UUID().uuidString)", isDirectory: true)
        let library = PhotoServerLibrary(service: .immich, settings: settings, secrets: MemorySecrets(FakeImmich.key),
                                         session: FakeImmich.session(), cacheFolder: folder)
        let servers = PhotoServers(settings: settings, library)
        UserDefaults.standard.set(SidebarSource.immich.rawValue, forKey: "sidebarSource")
        addTeardownBlock {
            UserDefaults.standard.removeObject(forKey: "sidebarSource")
            try? FileManager.default.removeItem(at: folder)
        }
        let window = HostedView(ContentView().environment(settings).environment(PhotoSelection()).environment(servers),
                                size: CGSize(width: 1280, height: 800))
        defer { window.close() }
        XCTAssertTrue(window.waitUntil { window.shows("250601 - Viaggio") && window.shows("iphone.heic") }, window.dump())
        XCTAssertFalse(window.shows("PhotoPrism"), "PhotoPrism is off")
        library.toggleMark(try XCTUnwrap(library.photos.first { $0.uid == "i-jpeg" }))
        XCTAssertTrue(window.waitUntil { window.control(trf("Add to print (%d)", 1))?.enabled == true }, window.dump())
        window.press(trf("Add to print (%d)", 1))
        XCTAssertTrue(window.waitUntil { window.shows(trn(1, one: "1 photo from Immich was added to the list.",
                                                          other: "%d photos from Immich were added to the list.")) }, window.dump())
        XCTAssertEqual(FakeImmich.downloads, ["i-jpeg original"])

        settings.useImmich = false
        let settingsWindow = HostedView(SettingsView(tab: .server(.immich)).environment(settings).environment(servers),
                                        size: CGSize(width: 540, height: 700))
        defer { settingsWindow.close() }
        XCTAssertFalse(settingsWindow.shows(tr("Immich on your local network")), "off: only the switch")
        settingsWindow.press(tr("Use Immich (experimental)"))
        XCTAssertTrue(settings.useImmich)
        XCTAssertFalse(settings.usePhotoPrism)
        XCTAssertTrue(settingsWindow.waitUntil { settingsWindow.shows(tr("Immich on your local network")) }, settingsWindow.dump())
    }

    func testPhotoPrismAsksForSettingsUntilConnected() throws {
        let settings = try interfaceSettings(profile: false)
        settings.usePhotoPrism = true
        let library = PhotoServerLibrary(service: .photoPrism, settings: settings, secrets: MemorySecrets(), session: FakePhotoPrism.session(),
                                        cacheFolder: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
        UserDefaults.standard.set(SidebarSource.photoPrism.rawValue, forKey: "sidebarSource")
        addTeardownBlock { UserDefaults.standard.removeObject(forKey: "sidebarSource") }
        let window = HostedView(ContentView().environment(settings).environment(PhotoSelection()).environment(PhotoServers(settings: settings, library)))
        defer { window.close() }
        XCTAssertTrue(window.waitUntil { window.shows(tr("Connect your PhotoPrism")) }, window.dump())
        XCTAssertTrue(window.shows(tr("PhotoPrism Settings…")))
        // Turned off while it is shown: back to the photos to print, and the switch is gone.
        XCTAssertTrue(window.shows(tr("To print")))
        settings.usePhotoPrism = false
        XCTAssertTrue(window.waitUntil { !window.shows(tr("Connect your PhotoPrism")) }, window.dump())
        XCTAssertFalse(window.shows(tr("To print")), "no choice in the sidebar without PhotoPrism")
        XCTAssertTrue(window.shows(tr("Drop photos here")), window.dump())
        let settingsWindow = HostedView(SettingsView(tab: .server(.photoPrism)).environment(settings).environment(PhotoServers(settings: settings, library)),
                                        size: CGSize(width: 540, height: 700))
        defer { settingsWindow.close() }
        XCTAssertFalse(settingsWindow.shows(tr("PhotoPrism on your local network")), "off: only the switch")
        settingsWindow.press(tr("Use PhotoPrism"))
        XCTAssertTrue(settings.usePhotoPrism)
        XCTAssertTrue(settingsWindow.waitUntil { settingsWindow.shows(tr("PhotoPrism on your local network")) }, settingsWindow.dump())
        XCTAssertEqual(settingsWindow.control(tr("Test and Save"))?.enabled, false, "nothing typed yet")
    }

    // MARK: Settings window

    func testTheSettingsControlsChangeTheSettings() throws {
        let settings = try interfaceSettings(profile: true)
        settings.renderingIntent = .relativeColorimetric   // BPC is a free choice only here
        let window = HostedView(SettingsView().environment(settings), size: CGSize(width: 540, height: 900))
        defer { window.close() }
        XCTAssertTrue(window.shows(settings.profileDisplayName), window.dump())
        // The scanner profile sits with the other colour profiles (owner, 2026-12-09).
        XCTAssertTrue(window.shows(tr("Scanner settings to remember")), window.dump())

        let bpc = settings.blackPointCompensation
        window.press(tr("Black point compensation (BPC)"))
        XCTAssertEqual(settings.blackPointCompensation, !bpc, window.dump())

        // The General tab (the window has three tabs, so that none is taller than the screen).
        let general = HostedView(SettingsView(tab: .general).environment(settings), size: CGSize(width: 540, height: 900))
        defer { general.close() }
        let notice = settings.hidePrintNotice
        general.press(tr("Show the notice before printing"))
        XCTAssertEqual(settings.hidePrintNotice, !notice, general.dump())

        general.press(tr("Reopen the photos of the last session"))
        XCTAssertFalse(settings.reopenWork, general.dump())

        XCTAssertTrue(settings.checkForUpdates, "the update check is on by default")
        general.press(tr("Check for updates automatically (once a day)"))
        XCTAssertFalse(settings.checkForUpdates, general.dump())
        XCTAssertTrue(general.shows(tr("Not checked yet")), general.dump())

        XCTAssertEqual(settings.theme, .neutralGrey, "the default")
        general.choose(AppTheme.dark.title)
        XCTAssertEqual(settings.theme, .dark)
        XCTAssertTrue(general.waitUntil { general.shows(AppTheme.dark.explanation) }, general.dump())
        general.choose(AppTheme.neutralGrey.title)
        XCTAssertEqual(settings.theme, .neutralGrey)
        XCTAssertTrue(general.waitUntil { general.shows(AppTheme.neutralGrey.explanation) }, general.dump())

        general.choose(AppLanguage.italian.nativeName)
        XCTAssertEqual(settings.language, .italian)
        XCTAssertTrue(general.waitUntil { general.shows(tr("Interface theme")) }, general.dump())
        general.choose(AppLanguage.english.nativeName)
        XCTAssertEqual(settings.language, .english)

        let name = settings.profileDisplayName
        window.press(tr("Remove"))
        XCTAssertNil(settings.profileBookmark)
        XCTAssertTrue(window.waitUntil { !window.shows(name) }, window.dump())
        XCTAssertTrue(window.shows(tr("Choose profile…")))
    }

    func testBlackPointCompensationIsLockedWhereTheProfileForcesIt() throws {
        let settings = try interfaceSettings(profile: true)
        settings.renderingIntent = .relativeColorimetric
        let window = HostedView(SettingsView().environment(settings), size: CGSize(width: 540, height: 900))
        defer { window.close() }
        XCTAssertEqual(window.control(tr("Black point compensation (BPC)"))?.enabled, true, window.dump())
        window.choose(RenderingIntent.perceptual.title)
        XCTAssertEqual(settings.renderingIntent, .perceptual)
        // The Farbenwerk profile is ICC v4: BPC always applies with Perceptual.
        XCTAssertTrue(window.waitUntil { window.control(tr("Black point compensation (BPC)"))?.enabled == false }, window.dump())
    }

    // MARK: Software update window

    func testTheUpdateWindowShowsTheNotesAndDownloadsTheZip() throws {
        let settings = try interfaceSettings(profile: false)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-update-ui-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let zipURL = ReleaseFixtures.zipURL("1.0.2")
        let network = StubNetwork(answers: [zipURL: ReleaseFixtures.zip,
                                            URL(string: zipURL.absoluteString + ".sha256")!: ReleaseFixtures.checksum(of: ReleaseFixtures.zip)])
        let updates = UpdateChecker(settings: settings, currentVersion: "1.0.1", network: network, downloadsFolder: { folder })
        let releases = try UpdateCheck.releases(from: ReleaseFixtures.json([
            ReleaseFixtures.release("1.0.2", body: "### Changed\n- The scanner profile is in the Colour tab.")]))
        updates.present(try XCTUnwrap(UpdateCheck.offer(releases: releases, current: try XCTUnwrap(AppVersion("1.0.1")))))
        let window = HostedView(UpdateView().environment(settings).environment(updates), size: CGSize(width: 600, height: 560))
        defer { window.close() }
        XCTAssertTrue(window.shows(trf("Version %@ is out; you have version %@. What changed:", "1.0.2", "1.0.1")), window.dump())
        XCTAssertTrue(window.shows("The scanner profile is in the Colour tab."), window.dump())

        window.press(trf("Download %@", "1.0.2"))
        XCTAssertTrue(window.waitUntil { window.shows(tr("Show in Finder")) }, window.dump())
        XCTAssertEqual(try Data(contentsOf: folder.appendingPathComponent("SELPHY-CP1500-Print-1.0.2-macOS.zip")), ReleaseFixtures.zip)
    }

    // MARK: Statistics window

    func testTheStatisticsListThePhotosAndFollowTheSelection() throws {
        let settings = try interfaceSettings(profile: true)
        let photos = try interfacePhotos(3)
        let selection = PhotoSelection()
        selection.photos = photos
        selection.selected = photos[0]
        UserDefaults.standard.set(StatisticsTab.summary.rawValue, forKey: "statisticsTab")
        let window = HostedView(StatisticsView().environment(settings).environment(selection), size: CGSize(width: 1000, height: 900))
        defer { window.close() }
        func showsSelected(_ url: URL) -> Bool { window.shows(trf("Selected photo: %@", url.lastPathComponent)) }
        XCTAssertTrue(window.waitUntil(timeout: 30) { photos.allSatisfy { window.shows($0.lastPathComponent) } },
                      window.dump())
        XCTAssertTrue(showsSelected(photos[0]), window.dump())

        // Selecting elsewhere (main window) -> the statistics follow.
        selection.selected = photos[2]
        XCTAssertTrue(window.waitUntil { showsSelected(photos[2]) }, window.dump())
        // Choosing here, in the list of photos -> the main window follows.
        window.press(photos[1].lastPathComponent)
        XCTAssertEqual(selection.selected, photos[1])
        XCTAssertTrue(window.waitUntil { showsSelected(photos[1]) }, window.dump())

        // The intent comparison suggests the best intent: "Use <intent>", disabled when it is the
        // one in use; pressing it changes the setting for every window.
        let buttons = RenderingIntent.allCases.map { (intent: $0, label: trf("Use %@", $0.title)) }
        XCTAssertTrue(window.waitUntil(timeout: 40) { buttons.contains { window.control($0.label) != nil } }, window.dump())
        let suggested = try XCTUnwrap(buttons.first { window.control($0.label) != nil })
        if suggested.intent == settings.renderingIntent {
            XCTAssertEqual(window.control(suggested.label)?.enabled, false)
        } else {
            window.press(suggested.label)
            XCTAssertEqual(settings.renderingIntent, suggested.intent)
            XCTAssertTrue(window.waitUntil { window.shows(trf("Rendering intent in use: %@", suggested.intent.title)) }, window.dump())
            XCTAssertTrue(window.waitUntil(timeout: 40) { window.control(suggested.label)?.enabled == false }, window.dump())
        }
    }

    // MARK: Print queue window

    func testThePrintQueueListsTheSheetsAndCountsTheSupplies() throws {
        let settings = try interfaceSettings(profile: false)
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-queue-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let store = PrintRecordStore(folder: folder)
        let area = PrintRaster.PixelRect(x: 0, y: 0, width: 30, height: 44)
        func entry(_ title: String, _ state: PrintRecord.State) -> PrintRecord {
            PrintRecord(title: title, photos: ["\(title).jpg"], intent: RenderingIntent.perceptual.rawValue, blackPointCompensation: true,
                        profile: "", layout: 1, fit: PrintFit.fit.rawValue, printer: "Canon SELPHY CP1500",
                        paper: PrinterSetup.borderlessPostcard, area: area, created: Date(), state: state,
                        sent: state == .queued ? nil : Date())
        }
        let white = PrintRaster.Bitmap(white: 30, 44)
        try store.add(entry("Waiting-A", .queued), sheet: white)
        try store.add(entry("Waiting-B", .queued), sheet: white)
        try store.add(entry("Done-C", .sent), sheet: white)
        let window = HostedView(PrintQueueView(model: PrintQueueModel(store: store)).environment(settings), size: CGSize(width: 760, height: 900))
        defer { window.close() }
        XCTAssertTrue(window.waitUntil { ["Waiting-A", "Waiting-B", "Done-C"].allSatisfy(window.shows) }, window.dump())
        XCTAssertEqual(window.control(trn(2, one: "Print 1 sheet…", other: "Print %d sheets…"))?.enabled, true, window.dump())
        XCTAssertTrue(window.shows(tr("Ink cassette: not counted (choose New ink cassette when you load one)")), window.dump())

        // Loading a cassette (as the menu does) shows the count; the sheet sent already counts from now on.
        store.updateSupplies { $0.loadInk(prints: 36) }
        XCTAssertTrue(window.waitUntil { window.shows(trf("Ink cassette: %d of %d prints left", 36, 36)) }, window.dump())
        store.remove([try XCTUnwrap(store.queue.first).id])
        XCTAssertTrue(window.waitUntil { !window.shows("Waiting-A") }, window.dump())
        XCTAssertEqual(window.control(trn(1, one: "Print 1 sheet…", other: "Print %d sheets…"))?.enabled, true, window.dump())
    }

    func testTheStatisticsShowOneViewAtATime() throws {
        let settings = try interfaceSettings(profile: true)
        let photos = try interfacePhotos(2)
        let selection = PhotoSelection()
        selection.photos = photos
        selection.selected = photos[0]
        UserDefaults.standard.set(StatisticsTab.summary.rawValue, forKey: "statisticsTab")
        defer { UserDefaults.standard.removeObject(forKey: "statisticsTab") }
        let window = HostedView(StatisticsView().environment(settings).environment(selection), size: CGSize(width: 1000, height: 800))
        defer { window.close() }
        XCTAssertTrue(window.waitUntil(timeout: 30) { window.shows(tr("ΔE00 of the pixels")) }, window.dump())
        XCTAssertFalse(window.shows(tr("How to read these plots")), "the gamut is on its own tab")

        // The gamut, with the photo next to the plots.
        window.choose(tr("Gamut"))
        XCTAssertTrue(window.waitUntil(timeout: 30) { window.shows(tr("How to read these plots")) }, window.dump())
        XCTAssertTrue(window.shows(tr("The original photo: what you explore in the plots is shown on it.")), window.dump())
        XCTAssertFalse(window.shows(tr("ΔE00 of the pixels")))

        // The distribution, with the photo as well.
        window.choose(tr("Distribution"))
        XCTAssertTrue(window.waitUntil { window.shows(tr("ΔE00 distribution (selected photo)")) }, window.dump())
        XCTAssertTrue(window.shows(tr("The original photo: what you explore in the plots is shown on it.")), window.dump())

        // Every photo in one table, the whole height of the window.
        window.choose(tr("All photos"))
        XCTAssertTrue(window.waitUntil { window.shows(tr("All loaded photos")) }, window.dump())
        XCTAssertFalse(window.shows(trf("Selected photo: %@", photos[0].lastPathComponent)), "no photo list beside the table")
    }

    func testTheStatisticsWithoutPhotosSayWhatToDo() throws {
        let settings = try interfaceSettings(profile: true)
        let window = HostedView(StatisticsView().environment(settings).environment(PhotoSelection()), size: CGSize(width: 920, height: 760))
        defer { window.close() }
        XCTAssertTrue(window.waitUntil { window.shows(tr("Add photos in the main window to see their statistics.")) }, window.dump())
    }

    // MARK: Full-screen view

    func testTheFullScreenIndicationsFollowTheCommandsAndTheSettings() throws {
        let settings = try interfaceSettings(profile: true)
        let photos = try interfacePhotos(2)
        let model = FullScreenModel(photos: photos, current: photos[0], settings: settings, selection: nil)
        model.autoHidesHUD = false
        model.backingScale = 1
        model.start()
        let window = HostedView(FullScreenView(model: model).environment(settings), size: CGSize(width: 1280, height: 800))
        defer { window.close() }
        XCTAssertTrue(window.waitUntil { window.shows(photos[0].lastPathComponent) && window.shows(tr("Compare")) }, window.dump())

        model.handle(.mode(.original))
        XCTAssertTrue(window.waitUntil { window.shows("\(photos[0].lastPathComponent)  ·  \(tr("Original"))") }, window.dump())
        model.handle(.next)
        XCTAssertTrue(window.waitUntil { window.shows(photos[1].lastPathComponent + "  ·  ") }, window.dump())
        // A setting changed in another window shows up here too.
        settings.renderingIntent = .saturation
        XCTAssertTrue(window.waitUntil { window.shows("  ·  \(RenderingIntent.saturation.title)") }, window.dump())
        model.handle(.toggleHUD)
        XCTAssertTrue(window.waitUntil { !window.shows(photos[1].lastPathComponent + "  ·  ") }, window.dump())
    }

    // MARK: Validation assistant

    func testTheAssistantStepsThroughWithBackAndNext() throws {
        let settings = try interfaceSettings(profile: false)
        let model = ValidationModel(settings: settings, storeURL: nil)
        let window = HostedView(ValidationAssistantView(model: model).environment(settings), size: CGSize(width: 1040, height: 760))
        defer { window.close() }
        XCTAssertTrue(window.shows(ValidationStep.intro.title), window.dump())
        XCTAssertNil(window.control(tr("Back")))
        XCTAssertTrue(window.shows(tr("Choose the printer ICC profile in Settings first.")))
        // The completed steps (the reference chart has a default) are announced as such, not as "Selected".
        XCTAssertTrue(window.nodes().contains { $0.role == NSAccessibility.Role.image.rawValue && $0.matches(tr("Completed")) }, window.dump())
        XCTAssertFalse(window.nodes().contains { $0.role == NSAccessibility.Role.image.rawValue && $0.matches("Selected") })

        window.press(tr("Next"))
        XCTAssertTrue(window.waitUntil { window.control(tr("Back")) != nil }, window.dump())
        window.press(tr("Back"))
        XCTAssertTrue(window.waitUntil { window.control(tr("Back")) == nil }, window.dump())

        // The profile chosen in Settings reaches the open assistant.
        try settings.chooseProfile(at: try interfaceProfileURL())
        XCTAssertTrue(window.waitUntil { window.shows(trf("Printer profile: %@", settings.profileDisplayName)) }, window.dump())
    }

    func testTheScannerComesFirstWithItsHelp() throws {
        let settings = try interfaceSettings(profile: true)
        let model = ValidationModel(settings: settings, storeURL: nil)
        let step = model.resumeStep(profileChosen: settings.profileBookmark != nil)
        XCTAssertEqual(step, .scannerCheck)
        let window = HostedView(ValidationAssistantView(model: model, initialStep: step).environment(settings), size: CGSize(width: 1040, height: 760))
        defer { window.close() }
        // The sidebar groups the steps by session, the scanner first.
        XCTAssertTrue(window.waitUntil { window.shows(trf("Session %d · %@", 1, tr("Scanner, any day"))) }, window.dump())
        XCTAssertTrue(window.shows(trf("Session %d · %@", 2, tr("Printing"))), window.dump())
        XCTAssertTrue(window.shows(trf("Session %d · %@", 3, tr("Measuring, 24 h after printing"))), window.dump())
        XCTAssertTrue(window.shows("3. " + tr("Scanner check")), window.dump())
        XCTAssertTrue(window.shows("6. " + tr("ColorChecker again")), window.dump())
        // The help on the scanning software opens on request.
        XCTAssertFalse(window.shows(tr("VueScan 9.8")))
        window.press(tr("How to set up the scanning software"))
        XCTAssertTrue(window.waitUntil { window.shows(tr("VueScan 9.8")) && window.shows("colprof -v -D") }, window.dump())
        // Next leads to the printing.
        window.press(tr("Next"))
        XCTAssertTrue(window.waitUntil { window.control(tr("Export the files to print…")) != nil }, window.dump())
        // The files to print: Next only once the print order is made and the files are exported.
        XCTAssertTrue(window.shows(tr("Make the print order first (step 2).")), window.dump())
        XCTAssertEqual(window.control(tr("Next"))?.enabled, false)
        XCTAssertEqual(window.control(tr("Export the files to print…"))?.enabled, false, "no order yet")
        model.makePlan()
        XCTAssertTrue(window.waitUntil { window.shows(tr("Export the files first (step 3).")) }, window.dump())
        XCTAssertEqual(window.control(tr("Export the files to print…"))?.enabled, true)
        model.data.exportedAt = Date()
        XCTAssertTrue(window.waitUntil { window.control(tr("Next"))?.enabled == true }, window.dump())
    }

    func testTheAssistantModeMenuChangesTheSession() throws {
        let settings = try interfaceSettings(profile: false)
        let model = ValidationModel(settings: settings, storeURL: nil)
        let window = HostedView(ValidationAssistantView(model: model).environment(settings), size: CGSize(width: 1040, height: 760))
        defer { window.close() }
        for mode in ValidationMode.allCases where mode != model.data.mode {
            window.choose(mode.title)
            XCTAssertEqual(model.data.mode, mode, window.dump())
            let visible = ValidationStep.allCases.filter { $0.isVisible(in: mode) }
            XCTAssertTrue(window.waitUntil { visible.allSatisfy { step in window.shows(step.title) } }, window.dump())
        }
    }

    /// The cassette is back (2.4): the question comes up in a window of its own, over the others, and leaves them the keyboard.
    func testTheQuestionAboutThePaperHasItsOwnWindow() throws {
        HostedView.prepareApplication()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-paper-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let store = PrintRecordStore(folder: folder), reload = PaperReload(settings: try interfaceSettings(profile: false), store: store)
        var isBusy = true
        let popUp = PaperReloadPopUp(reload: reload, isBusy: { isBusy })
        defer { popUp.panel?.orderOut(nil) }
        func pump(until condition: () -> Bool) -> Bool {
            let end = Date().addingTimeInterval(5)
            while !condition(), Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.05)) }
            return condition()
        }
        func isShown() -> Bool { popUp.panel?.isVisible ?? false }
        let selphy = "Canon SELPHY CP1500"
        func refill() {
            reload.note(CPNP.Status(paper: .missing), of: selphy)
            reload.note(CPNP.Status(paper: .postcard), of: selphy)
        }
        popUp.follow()
        XCTAssertNil(popUp.panel, "nothing to ask yet")
        refill()
        XCTAssertTrue(reload.isAsking)
        RunLoop.current.run(until: Date().addingTimeInterval(0.8))
        XCTAssertFalse(isShown(), "the print dialog is open")
        isBusy = false
        XCTAssertTrue(pump { isShown() })
        let panel = try XCTUnwrap(popUp.panel)
        XCTAssertFalse(panel.isKeyWindow, "the keyboard stays where it was")
        XCTAssertTrue(panel.becomesKeyOnlyIfNeeded)
        XCTAssertEqual(panel.level, .floating)
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertGreaterThan(panel.frame.height, 100, "as large as its text")
        reload.note(CPNP.Status(paper: .missing), of: selphy)
        XCTAssertTrue(pump { !isShown() }, "taken out again")
        reload.note(CPNP.Status(paper: .postcard), of: selphy)
        XCTAssertTrue(pump { isShown() })
        reload.answer(12)
        XCTAssertTrue(pump { !isShown() })
        XCTAssertEqual(store.supplies.paperLeft, 12)
        refill()
        XCTAssertTrue(pump { isShown() })
        panel.close()
        XCTAssertFalse(reload.isAsking, "closed: not now")
        XCTAssertEqual(store.supplies.paperLeft, 12)
        refill()
        XCTAssertTrue(pump { isShown() }, "asked again the next time")
        reload.settings.asksSheetsLoaded = false
        XCTAssertTrue(pump { !isShown() }, "turned off in Settings")
        reload.paperLoaded(10)
        XCTAssertEqual(store.supplies.paperLeft, 10)
        reload.settings.asksSheetsLoaded = true
        XCTAssertFalse(reload.isAsking, "already said in the print queue's window")
        refill()
        reload.paperLoaded(5)
        XCTAssertFalse(reload.isAsking)
        XCTAssertEqual(store.supplies.paperLeft, 5)
        // A print started after a click in the question: its dialog goes on the main window, not on one that goes away.
        let main = NSWindow(), other = NSWindow()
        XCTAssertTrue(PaperReloadPopUp.windowInUse(key: panel, main: main) === main)
        XCTAssertTrue(PaperReloadPopUp.windowInUse(key: other, main: main) === other)
        XCTAssertNil(PaperReloadPopUp.windowInUse(key: nil, main: main))
    }
}

/// The models behind the windows notify their views of every change the views read, and of
/// nothing else (the bookkeeping is ignored, so it never redraws a window).
@MainActor
final class ObservationTests: XCTestCase {
    /// Whether reading `read` registers a dependency that `change` then invalidates.
    private func invalidates(_ read: () -> Void, _ change: () -> Void) -> Bool {
        let flag = CancellationFlag()
        withObservationTracking(read, onChange: { flag.set() })
        change()
        return flag.isSet
    }

    private func makeSettings() throws -> AppSettings {
        let suite = "selphy-observation-\(UUID().uuidString)"
        addTeardownBlock { UserDefaults().removePersistentDomain(forName: suite) }
        return AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
    }

    func testTheLanguageIsObservedThroughTheTranslations() {
        defer { Localizer.shared.language = .english }
        Localizer.shared.language = .english
        // A view that only calls tr() depends on the language, so a change redraws it...
        XCTAssertTrue(invalidates({ _ = tr("Statistics") }, { Localizer.shared.language = .italian }))
        XCTAssertTrue(invalidates({ _ = trf("Use %@", "x") }, { Localizer.shared.language = .english }))
        // ...and setting the same language again does not.
        XCTAssertFalse(invalidates({ _ = tr("Statistics") }, { Localizer.shared.language = .english }))
        // Still usable from background threads.
        let done = expectation(description: "background translation")
        DispatchQueue.global().async {
            XCTAssertEqual(tr("Statistics"), "Statistics")
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
    }

    func testEverySettingIsObservedAndStillSaved() throws {
        let suite = "selphy-observation-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer {
            defaults.removePersistentDomain(forName: suite)
            Localizer.shared.language = .english
        }
        let settings = AppSettings(defaults: defaults)
        XCTAssertTrue(invalidates({ _ = settings.renderingIntent }, { settings.renderingIntent = .saturation }))
        XCTAssertTrue(invalidates({ _ = settings.blackPointCompensation }, { settings.blackPointCompensation.toggle() }))
        XCTAssertTrue(invalidates({ _ = settings.printFit }, { settings.printFit = .fill }))
        XCTAssertTrue(invalidates({ _ = settings.hidePrintNotice }, { settings.hidePrintNotice.toggle() }))
        XCTAssertTrue(invalidates({ _ = settings.outputFormat }, { settings.outputFormat = .jpeg }))
        XCTAssertTrue(invalidates({ _ = settings.simulatePaperWhite }, { settings.simulatePaperWhite.toggle() }))
        XCTAssertTrue(invalidates({ _ = settings.previewMonitorBlack }, { settings.previewMonitorBlack.toggle() }))
        XCTAssertTrue(invalidates({ _ = settings.theme }, { settings.theme = .dark }))
        XCTAssertTrue(invalidates({ _ = settings.language }, { settings.language = .italian }))
        XCTAssertTrue(invalidates({ _ = settings.selectedPrinterName }, { settings.selectedPrinterName = "SELPHY" }))
        XCTAssertTrue(invalidates({ _ = settings.printChoice }, { settings.printChoice = PrintChoice(printer: "SELPHY", paper: "Postcard.Fullbleed") }))
        XCTAssertTrue(settings.previewNeutralSurround, "grey behind the photo by default")
        XCTAssertEqual(settings.photosPerSheet, .one)
        XCTAssertTrue(invalidates({ _ = settings.previewNeutralSurround }, { settings.previewNeutralSurround = false }))
        XCTAssertTrue(invalidates({ _ = settings.photosPerSheet }, { settings.photosPerSheet = .four }))
        XCTAssertFalse(settings.printsWithBorder, "borderless by default")
        XCTAssertTrue(invalidates({ _ = settings.printsWithBorder }, { settings.printsWithBorder = true }))
        XCTAssertTrue(invalidates({ _ = settings.usePhotoPrism }, { settings.usePhotoPrism.toggle() }))
        XCTAssertTrue(invalidates({ _ = settings.useImmich }, { settings.useImmich.toggle() }))
        XCTAssertTrue(invalidates({ _ = settings.reopenWork }, { settings.reopenWork.toggle() }))
        // A view reading one setting is not redrawn for another one.
        XCTAssertFalse(invalidates({ _ = settings.theme }, { settings.outputFormat = .png }))

        // The didSet observers still persist every change.
        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.renderingIntent, .saturation)
        XCTAssertEqual(reloaded.printFit, .fill)
        XCTAssertEqual(reloaded.outputFormat, .png)
        XCTAssertEqual(reloaded.theme, .dark)
        XCTAssertEqual(reloaded.language, .italian)
        XCTAssertEqual(reloaded.selectedPrinterName, "SELPHY")
        XCTAssertEqual(reloaded.printChoice, PrintChoice(printer: "SELPHY", paper: "Postcard.Fullbleed"), "printer and paper are remembered")
        XCTAssertFalse(reloaded.previewNeutralSurround)
        XCTAssertEqual(reloaded.photosPerSheet, .four)
        XCTAssertTrue(reloaded.printsWithBorder)
    }

    func testTheProfileAndFolderChoicesAreObserved() throws {
        let settings = try makeSettings()
        guard let path = ProcessInfo.processInfo.environment["SELPHY_TEST_PRINTER_PROFILE"],
              FileManager.default.fileExists(atPath: path) else {
            throw XCTSkip("Set SELPHY_TEST_PRINTER_PROFILE")
        }
        XCTAssertTrue(invalidates({ _ = settings.profileBookmark }, { try? settings.chooseProfile(at: URL(fileURLWithPath: path)) }))
        XCTAssertTrue(invalidates({ _ = settings.profileDisplayName }, { settings.clearProfile() }))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-obs-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        XCTAssertTrue(invalidates({ _ = settings.saveFolderDisplayName }, { try? settings.chooseSaveFolder(at: folder) }))
        XCTAssertTrue(invalidates({ _ = settings.temporaryFolderDisplayName }, { try? settings.chooseTemporaryFolder(at: folder) }))
        XCTAssertTrue(invalidates({ _ = settings.temporaryFolderBookmark }, { settings.clearTemporaryFolder() }))
    }

    func testTheSharedSelectionAndTheSmallModelsAreObserved() {
        let selection = PhotoSelection()
        let url = URL(fileURLWithPath: "/tmp/a.png")
        XCTAssertTrue(invalidates({ _ = selection.photos }, { selection.photos = [url] }))
        XCTAssertTrue(invalidates({ _ = selection.selected }, { selection.selected = url }))
        XCTAssertFalse(invalidates({ _ = selection.photos }, { selection.selected = nil }))

        let pointer = PointerReadout()
        XCTAssertTrue(invalidates({ _ = pointer.reading }, {
            pointer.reading = PixelReading(x: 1, y: 2, intended: Lab3(l: 50, a: 0, b: 0), predicted: Lab3(l: 51, a: 0, b: 0), deltaE: 1)
        }))

        let highlight = ScopeHighlight.shared
        XCTAssertTrue(invalidates({ _ = highlight.marker }, {
            highlight.marker = .init(photo: url, vertical: true, start: 0.1, span: 0.01)
        }))
        highlight.marker = nil
    }

    func testConversionProgressFromABackgroundThreadReachesTheView() {
        let progress = ConversionProgress()
        let flag = CancellationFlag()
        withObservationTracking({ _ = progress.completed }, onChange: { flag.set() })
        let done = expectation(description: "background update")
        DispatchQueue.global().async {
            progress.update(completed: 3, total: 5)
            done.fulfill()
        }
        wait(for: [done], timeout: 2)
        let end = Date().addingTimeInterval(2)
        while !flag.isSet, Date() < end { RunLoop.current.run(until: Date().addingTimeInterval(0.02)) }
        XCTAssertTrue(flag.isSet)
        XCTAssertEqual(progress.completed, 3)
        XCTAssertEqual(progress.total, 5)
    }

    func testTheFullScreenModelIsObservedButItsBookkeepingIsNot() throws {
        let settings = try makeSettings()
        let photos = [URL(fileURLWithPath: "/tmp/a.png"), URL(fileURLWithPath: "/tmp/b.png")]
        let model = FullScreenModel(photos: photos, current: photos[0], settings: settings, selection: nil)
        XCTAssertTrue(invalidates({ _ = model.mode }, { model.handle(.mode(.original)) }))
        XCTAssertTrue(invalidates({ _ = model.sideBySide }, { model.handle(.toggleSideBySide) }))
        XCTAssertTrue(invalidates({ _ = model.divider }, { model.divider = 0.3 }))
        XCTAssertTrue(invalidates({ _ = model.area }, { model.area = CGSize(width: 800, height: 600) }))
        // The status line depends on a setting held by another object.
        XCTAssertTrue(invalidates({ _ = model.statusLine }, { settings.renderingIntent = .saturation }))
        // Bookkeeping (not shown) never redraws the window.
        XCTAssertFalse(invalidates({ _ = model.backingScale; _ = model.pointerOnHUD }, {
            model.backingScale = 2
            model.pointerOnHUD = true
        }))
    }

    func testTheValidationSessionIsObservedAndSavedOnChange() throws {
        let settings = try makeSettings()
        let store = FileManager.default.temporaryDirectory.appendingPathComponent("selphy-obs-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: store) }
        let model = ValidationModel(settings: settings, storeURL: store)
        let other = ValidationMode.allCases.first { $0 != model.data.mode }!
        XCTAssertTrue(invalidates({ _ = model.data.mode }, { model.data.mode = other }))
        XCTAssertTrue(invalidates({ _ = model.message }, { model.message = "x" }))
        XCTAssertEqual(ValidationModel(settings: settings, storeURL: store).data.mode, other, "saved by didSet")
    }
}

/// Settings, profile and photos for the interface tests (each test gets its own defaults).
@MainActor
extension XCTestCase {
    func interfaceSettings(profile: Bool) throws -> AppSettings {
        let suite = "selphy-interface-\(UUID().uuidString)"
        addTeardownBlock {
            UserDefaults().removePersistentDomain(forName: suite)
            Localizer.shared.language = .english
        }
        let settings = AppSettings(defaults: try XCTUnwrap(UserDefaults(suiteName: suite)))
        if profile { try settings.chooseProfile(at: try interfaceProfileURL()) }
        return settings
    }

    func interfaceProfileURL() throws -> URL {
        guard let path = ProcessInfo.processInfo.environment["SELPHY_TEST_PRINTER_PROFILE"],
              FileManager.default.fileExists(atPath: path) else {
            throw XCTSkip("Set SELPHY_TEST_PRINTER_PROFILE to run the interface tests with the printer profile.")
        }
        return URL(fileURLWithPath: path)
    }

    func interfacePhotos(_ count: Int) throws -> [URL] {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("selphy-interface-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let space = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        return try (0..<count).map { index in
            let context = try XCTUnwrap(CGContext(data: nil, width: 300, height: 200, bitsPerComponent: 8, bytesPerRow: 0,
                                                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            context.setFillColor(NSColor(hue: 0.2 * CGFloat(index), saturation: 0.6, brightness: 0.8, alpha: 1).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 300, height: 200))
            context.setFillColor(NSColor(white: 0.2, alpha: 1).cgColor)
            context.fill(CGRect(x: 0, y: 0, width: 150, height: 100))
            let url = folder.appendingPathComponent("Photo-\(index + 1).png")
            let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try XCTUnwrap(context.makeImage()), nil)
            XCTAssertTrue(CGImageDestinationFinalize(destination))
            return url
        }
    }
}
