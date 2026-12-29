import Foundation

/// What the status line says about a print, the same from the main window and from the print queue:
/// right after the sheets are sent, while they print and at the end. What the user must know besides
/// the count (a print stopped half way, a paper that was not the one set, a sheet not kept in the
/// history) stays to the end: "2 sheets printed." alone would hide it.
struct PrintReport: Equatable {
    struct Message: Equatable {
        var text: String
        var kind: MessageKind
    }

    /// Right after the sheets were handed to the print system (or were not).
    let sent: Message
    /// What stays in the messages that follow; nil: nothing.
    let note: Message?
    /// The copies asked for of each sheet sent to the printer: each is a sheet of paper.
    let copies: [Int]

    private var total: Int { copies.reduce(0, +) }

    /// `warnings`: what the caller found besides (nil or empty entries are left out).
    init(_ outcome: PrintService.Outcome, warnings: [String?] = []) {
        let copies = outcome.printed.map { max(1, $0.copies) }
        self.copies = copies
        let total = copies.reduce(0, +)
        let warning = warnings.compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
        let line: Message
        var note = warning.isEmpty ? nil : Message(text: warning, kind: .warning)
        switch outcome {
        case .sent where copies.isEmpty:
            line = Message(text: PrintService.savedAsPDF, kind: .success)
        case .sent:
            line = Message(text: trn(total, one: "Sent 1 sheet to the printer.", other: "Sent %d sheets to the printer."), kind: .success)
        case .cancelled:
            line = Message(text: copies.isEmpty ? tr("Printing cancelled.")
                           : trn(total, one: "Printing cancelled after 1 sheet.", other: "Printing cancelled after %d sheets."), kind: .info)
        case .failed(let error, _):
            let text = copies.isEmpty ? trf("Printing failed: %@", error.localizedDescription)
                : trn(total, one: "Printing stopped after 1 sheet: %@", other: "Printing stopped after %d sheets: %@", error.localizedDescription)
            line = Message(text: text, kind: .error)
            note = Message(text: Self.joined(text, warning), kind: .error)
        }
        self.note = note
        if case .failed = outcome { sent = note ?? line } else { sent = Self.adding(note, to: line) }
    }

    /// What to say about sheet `index` while it is followed; nil for what is no news of a print going on.
    func following(_ index: Int, _ progress: PrintMonitor.Progress) -> Message? {
        switch progress {
        case .connecting: connecting(index)
        case .printing(let explanation): printing(index, explanation: explanation)
        case .completed, .failed, .unconfirmed, .unknown: nil
        }
    }

    /// While the printer does not answer yet for sheet `index`.
    func connecting(_ index: Int) -> Message {
        let (first, last) = numbers(index)
        let line = first == last ? trf("Connecting to the printer… (sheet %d of %d)", first, total)
            : trf("Connecting to the printer… (sheets %d–%d of %d)", first, last, total)
        return Message(text: Self.joined(line, note?.text ?? ""), kind: .progress)
    }

    /// While sheet `index` prints, with what the printer needs, if anything.
    func printing(_ index: Int, explanation: String?) -> Message {
        let (first, last) = numbers(index)
        let line = first == last ? trf("Printing sheet %d of %d…", first, total) : trf("Printing sheets %d–%d of %d…", first, last, total)
        // What the printer needs now comes before the note: the status line is short.
        return Message(text: Self.joined(Self.joined(line, explanation ?? ""), note?.text ?? ""), kind: .progress)
    }

    /// The line about a sheet the print system did not print.
    func notPrinted(_ index: Int, reason: String) -> String {
        let (first, last) = numbers(index)
        return first == last ? trf("Sheet %d of %d was not printed: %@", first, total, reason)
            : trf("Sheets %d–%d of %d were not printed: %@", first, last, total, reason)
    }

    /// Once every sheet was followed: `notPrinted` holds the lines of those that did not print,
    /// `unfollowed` how many could not be followed (what is known is then only that they were sent),
    /// `unconfirmed` the entries the printer did not confirm: the user has to look.
    func finished(notPrinted: [String], unfollowed: Int, unconfirmed: [Int] = []) -> Message {
        let doubtful = unconfirmed.reduce(0) { $0 + copies[$1] }
        let doubt = doubtful == 0 ? "" : trn(doubtful, one: "The printer did not confirm 1 sheet: check whether it came out.",
                                             other: "The printer did not confirm %d sheets: check whether they came out.")
        if !notPrinted.isEmpty {
            return Message(text: Self.joined(Self.joined(notPrinted.joined(separator: " "), doubt), note?.text ?? ""), kind: .error)
        }
        if doubtful > 0 {
            let line = trn(total, one: "Sent 1 sheet to the printer.", other: "Sent %d sheets to the printer.")
            return Self.adding(note, to: Message(text: Self.joined(line, doubt), kind: .warning))
        }
        if unfollowed > 0 { return sent }
        return Self.adding(note, to: Message(text: trn(total, one: "1 sheet printed.", other: "%d sheets printed."), kind: .success))
    }

    /// The sheets of paper of entry `index` among all those sent, counted from 1.
    private func numbers(_ index: Int) -> (Int, Int) {
        let before = copies.prefix(index).reduce(0, +)
        return (before + 1, before + copies[index])
    }

    private static func adding(_ note: Message?, to line: Message) -> Message {
        guard let note else { return line }
        return Message(text: joined(line.text, note.text), kind: note.kind)
    }

    private static func joined(_ first: String, _ second: String) -> String {
        second.isEmpty ? first : first + " " + second
    }
}
