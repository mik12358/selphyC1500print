import Foundation

/// A measurement worth reading in CI (timings, model checks): printed and, when
/// SELPHY_TEST_DIAGNOSTICS names a file, also appended to it. The parallel test runner shows the
/// output of failed tests only, so CI collects these lines from the file.
func diagnostic(_ text: String) {
    print(text)
    guard let path = ProcessInfo.processInfo.environment["SELPHY_TEST_DIAGNOSTICS"] else { return }
    // O_APPEND: one write per line, safe with several test processes writing at once.
    let descriptor = open(path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
    guard descriptor >= 0 else { return }
    defer { close(descriptor) }
    let line = Array((text + "\n").utf8)
    _ = line.withUnsafeBytes { write(descriptor, $0.baseAddress, $0.count) }
}
