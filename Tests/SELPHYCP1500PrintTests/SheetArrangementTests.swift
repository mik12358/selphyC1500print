import XCTest
@testable import SELPHYCP1500Print

final class SheetArrangementTests: XCTestCase {
    private let a = URL(fileURLWithPath: "/p/a.jpg"), b = URL(fileURLWithPath: "/p/b.jpg"), c = URL(fileURLWithPath: "/p/c.jpg")
    private let d = URL(fileURLWithPath: "/p/d.jpg"), e = URL(fileURLWithPath: "/p/e.jpg"), f = URL(fileURLWithPath: "/p/f.jpg")

    func testPhotosAddedFillTheEmptyPlacesInOrderAndThenGoAtTheEnd() {
        let gaps = SheetArrangement(places: [a, nil, nil, b], perSheet: 2)
        XCTAssertEqual(gaps.reconciled(with: [a, b, c, d, e, f], layout: .two).places, [a, c, d, b, e, f])
        XCTAssertEqual(gaps.reconciled(with: [f, a, b], layout: .two).places, [a, f, nil, b])
    }

    func testByDefaultThePhotosOfTheListInOrder() {
        let arrangement = SheetArrangement.listOrder([a, b, c, d, e], layout: .four)
        XCTAssertEqual(arrangement.sheets, [[a, b, c, d], [e, nil, nil, nil]], "the last sheet filled with empty places")
        XCTAssertEqual(arrangement.photos, [a, b, c, d, e])
        XCTAssertTrue(arrangement.isListOrder(of: [a, b, c, d, e]))
        XCTAssertEqual(SheetArrangement.listOrder([a, b, c], layout: .two).sheets, [[a, b], [c, nil]])
        XCTAssertEqual(SheetArrangement.listOrder([], layout: .two).sheets, [])
    }

    func testPhotosCanBeSwappedAndMovedToAnEmptyPlace() {
        var arrangement = SheetArrangement.listOrder([a, b, c, d, e], layout: .four)
        arrangement.swapPlaces(0, 4)
        XCTAssertEqual(arrangement.sheets, [[e, b, c, d], [a, nil, nil, nil]], "swapped between sheets")
        arrangement.swapPlaces(3, 6)
        XCTAssertEqual(arrangement.sheets, [[e, b, c, nil], [a, nil, d, nil]], "moved onto an empty place")
        XCTAssertFalse(arrangement.isListOrder(of: [a, b, c, d, e]))
        arrangement.swapPlaces(0, 99)
        XCTAssertEqual(arrangement.sheets, [[e, b, c, nil], [a, nil, d, nil]], "a place that does not exist changes nothing")
    }

    func testPhotosLeftOutOfThePrintLetTheOthersCloseUpAndKeepTheirPlace() {
        let whole = SheetArrangement.listOrder([a, b, c, d, e], layout: .two)           // [a b] [c d] [e -]
        XCTAssertEqual(whole.leavingOut([]), whole)
        let shown = whole.leavingOut([b])
        XCTAssertEqual(shown.sheets, [[a, c], [d, e]])
        XCTAssertTrue(shown.isListOrder(of: [a, c, d, e]))
        XCTAssertEqual(whole.leavingOut([a, b, c, d, e]).sheets, [])
        // Nothing moved: back where it was.
        XCTAssertEqual(whole.merging(shown, leavingOut: [b]), whole)
        // Moved meanwhile: the others go where they were put, the photo left out stays in its place.
        var moved = shown
        moved.swapPlaces(0, 3)                                                          // [e c] [d a]
        let merged = whole.merging(moved, leavingOut: [b])
        XCTAssertEqual(merged.sheets, [[e, b], [c, d], [a, nil]])
        XCTAssertEqual(merged.leavingOut([b]), moved)
        // A photo moved to an empty place at the end is not lost.
        var alone = SheetArrangement.listOrder([a, b, c, d], layout: .four)
        alone = alone.leavingOut([d])                                                   // [a b c -]
        alone.swapPlaces(0, 3)                                                          // [- b c a]
        let back = SheetArrangement.listOrder([a, b, c, d], layout: .four).merging(alone, leavingOut: [d])
        XCTAssertEqual(back.sheets, [[nil, b, c, d], [a, nil, nil, nil]])
        XCTAssertEqual(back.leavingOut([d]), alone)
    }

    func testAPhotoLeftOutThatLeavesTheListLeavesNoEmptyPlace() {
        var arrangement = SheetArrangement.listOrder([a, b, c, d], layout: .two)
        arrangement.swapPlaces(0, 2)                                                    // [c b] [a d]
        let shown = arrangement.leavingOut([b])                                         // [c a] [d -]
        let kept = arrangement.removing(b, from: [a, b, c, d], leavingOut: [b], layout: .two)
        XCTAssertEqual(kept.reconciled(with: [a, c, d], layout: .two), shown, "the sheets stay as they were shown")
        // Another one left out keeps its place, and an empty place of the user's stays.
        let other = arrangement.removing(b, from: [a, b, c, d], leavingOut: [b], layout: .two).reconciled(with: [a, c, d], layout: .two)
        XCTAssertEqual(other.leavingOut([a]), arrangement.leavingOut([a, b]))
        var gap = SheetArrangement.listOrder([a, b, c], layout: .four)
        gap.swapPlaces(0, 3)                                                            // [- b c a]
        XCTAssertEqual(gap.removing(c, from: [a, b, c], leavingOut: [c], layout: .four).sheets, [[nil, b, a, nil]])
        // A photo added since the places were chosen, and places chosen for another number per sheet.
        let added = gap.removing(b, from: [a, b, c, e], leavingOut: [b], layout: .four).reconciled(with: [a, c, e], layout: .four)
        XCTAssertEqual(added, gap.reconciled(with: [a, b, c, e], layout: .four).leavingOut([b]))
        XCTAssertEqual(arrangement.removing(b, from: [a, b, c, d], leavingOut: [b], layout: .one).sheets, shown.sheets)
        // The plain list order follows the list by itself.
        XCTAssertEqual(SheetArrangement().removing(a, from: [a, b], leavingOut: [a], layout: .two), SheetArrangement())
    }

    func testTheChosenPlacesFollowTheList() {
        var arrangement = SheetArrangement.listOrder([a, b, c, d, e], layout: .four)
        arrangement.swapPlaces(0, 4)                                       // [e b c d] [a - - -]
        let removed = arrangement.reconciled(with: [a, c, d, e], layout: .four)
        XCTAssertEqual(removed.sheets, [[e, nil, c, d], [a, nil, nil, nil]], "a removed photo leaves its place empty; the others stay")
        let added = removed.reconciled(with: [a, c, d, e, f], layout: .four)
        XCTAssertEqual(added.sheets, [[e, f, c, d], [a, nil, nil, nil]], "a new photo takes the first empty place")
        let onlyFirst = added.reconciled(with: [e, c, d, f], layout: .four)
        XCTAssertEqual(onlyFirst.sheets, [[e, f, c, d]], "a sheet left with no photo is dropped")
        XCTAssertEqual(added.reconciled(with: [a, c, d, e, f], layout: .two).sheets, [[e, f], [c, d], [a, nil]],
                       "another number per sheet: laid out again in the order of the places")
    }

    func testEachPhotoIsReplacedByItsCopy() {
        let arrangement = SheetArrangement.listOrder([a, b, c], layout: .two)
        let copyA = URL(fileURLWithPath: "/t/a.png"), copyC = URL(fileURLWithPath: "/t/c.png")
        XCTAssertEqual(arrangement.mapped([a: copyA, c: copyC]), [[copyA, nil], [copyC, nil]], "a photo without a copy leaves its place empty")
    }

    func testRepeatEachPhotoGivesEverySheetToOnePhoto() {
        let four = SheetArrangement.repeating([a, b, c], layout: .four)
        XCTAssertEqual(four.sheets, [[a, a, a, a], [b, b, b, b], [c, c, c, c]], "one sheet per photo, in list order")
        XCTAssertEqual(four.distinctPhotos, [a, b, c])
        XCTAssertTrue(four.repeatsEachPhoto)
        XCTAssertEqual(SheetArrangement.repeating([a, b], layout: .two).sheets, [[a, a], [b, b]])
        XCTAssertEqual(SheetArrangement.repeating([], layout: .two).sheets, [])
        XCTAssertFalse(SheetArrangement.listOrder([a, b, c], layout: .four).repeatsEachPhoto)
        let copyA = URL(fileURLWithPath: "/t/a.png")
        XCTAssertEqual(SheetArrangement.repeating([a], layout: .two).mapped([a: copyA]), [[copyA, copyA]],
                       "every place prints the photo's corrected copy")
    }

    // MARK: A number of photos for each sheet

    private var all: [URL] { [a, b, c, d, e, f] }

    func testASheetTakesItsOwnNumberAndTheOthersMoveOn() {
        var sheets = SheetArrangement.listOrder([a, b, c, d, e], layout: .four)          // [a b c d] [e - - -]
        sheets.setCount(.one, ofSheet: 0)
        XCTAssertEqual(sheets.sheets, [[a], [b, c, d, e]], "those left out go on the next sheet, before the photos there")
        XCTAssertEqual(sheets.layouts, [.one, .four])
        XCTAssertEqual(sheets.layoutByPhoto, [a: .one, b: .four, c: .four, d: .four, e: .four])
        XCTAssertTrue(sheets.isListOrder(of: [a, b, c, d, e]))
        // Through full sheets, up to a new one.
        var full = SheetArrangement.listOrder(all, layout: .two)                         // [a b] [c d] [e f]
        full.setCount(.one, ofSheet: 0)
        XCTAssertEqual(full.sheets, [[a], [b, c], [d, e], [f, nil]])
        // The common number again: nothing of its own is left, and the photos do not come back by themselves.
        full.setCount(.two, ofSheet: 0)
        XCTAssertFalse(full.hasOwnCounts)
        XCTAssertEqual(full.sheets, [[a, nil], [b, c], [d, e], [f, nil]])
        full.setCount(.four, ofSheet: 9)
        XCTAssertEqual(full.layouts, [.two, .two, .two, .two], "a sheet that does not exist changes nothing")
    }

    func testThePlacesAddedStayEmptyUntilTheyAreFilled() {
        var sheets = SheetArrangement.listOrder([a, b, c, d], layout: .one)
        sheets.setCount(.four, ofSheet: 1)
        XCTAssertEqual(sheets.sheets, [[a], [b, nil, nil, nil], [c], [d]])
        XCTAssertFalse(sheets.isListOrder(of: [a, b, c, d]))
        XCTAssertEqual(sheets.inListOrder([a, b, c, d]).sheets, [[a], [b, c, d, nil]], "Back to the list order fills them")
        // A photo moved there leaves its sheet empty: the sheet goes.
        sheets.swapPlaces(2, 5)
        XCTAssertEqual(sheets.sheets, [[a], [b, c, nil, nil], [nil], [d]])
        let kept = sheets.reconciled(with: [a, b, c, d], layout: .one)
        XCTAssertEqual(kept.sheets, [[a], [b, c, nil, nil], [d]])
        XCTAssertEqual(kept.layouts, [.one, .four, .one])
        // A photo added fills the first empty place; then come new sheets, of the common number.
        XCTAssertEqual(kept.reconciled(with: all, layout: .one).sheets, [[a], [b, c, e, f], [d]])
        // An empty place in the middle does not push a photo out when they all fit.
        var gap = SheetArrangement(places: [a, nil, b, nil], perSheet: 4)
        gap.setCount(.two, ofSheet: 0)
        XCTAssertEqual(gap.sheets, [[a, b]])
        var tail = SheetArrangement(places: [nil, a, nil, nil], perSheet: 4)
        tail.setCount(.two, ofSheet: 0)
        XCTAssertEqual(tail.sheets, [[nil, a]], "it stays where it was put")
    }

    func testAnotherCommonNumberLeavesTheSheetsWithTheirOwn() {
        var sheets = SheetArrangement.listOrder(all, layout: .one)
        sheets.setCount(.four, ofSheet: 1)                                               // [a] [b - - -] [c] [d] [e] [f]
        let two = sheets.reconciled(with: all, layout: .two)
        XCTAssertEqual(two.sheets, [[a, nil], [b, nil, nil, nil], [c, d], [e, f]])
        XCTAssertEqual(two.layouts, [.two, .four, .two, .two])
        XCTAssertEqual(two.alike().sheets, [[a, b], [c, d], [e, f]])
        XCTAssertFalse(two.alike().hasOwnCounts)
    }

    func testTheNumbersAloneFollowTheList() {
        let numbers = SheetArrangement(places: [], perSheet: 4, ownCounts: [1, nil, 2, nil])
        XCTAssertEqual(numbers.ownCounts, [1, nil, 2])
        XCTAssertEqual(numbers.reconciled(with: all, layout: .four).sheets, [[a], [b, c, d, e], [f, nil]])
        XCTAssertEqual(numbers.reconciled(with: [a, c, d, e, f], layout: .four).sheets, [[a], [c, d, e, f]], "a photo removed leaves no empty place")
        XCTAssertEqual(numbers.reconciled(with: all, layout: .four).countsOnly, numbers)
        // A sheet that is gone takes its number with it: one made later has the common one.
        let fewer = numbers.removing(f, from: [a, b, f], layout: .four).removing(c, from: [a, b, c], layout: .four)
        XCTAssertEqual(fewer.ownCounts, [1])
        XCTAssertEqual(fewer.places, [])
        // The first sheet gone: the second does not take its number.
        XCTAssertEqual(numbers.removing(a, from: all, layout: .four).reconciled(with: [b, c, d, e, f], layout: .four).sheets, [[b, c, d, e], [f, nil]])
        XCTAssertEqual(numbers.removing(c, from: all, layout: .four).reconciled(with: [a, b, d, e, f], layout: .four).sheets, [[a], [b, d, e, nil], [f, nil]],
                       "the photo on the sheet with its own number stays there")
        XCTAssertEqual(SheetArrangement(places: [], perSheet: 4, ownCounts: [5, 0, 1]).ownCounts, [nil, nil, 1], "only numbers there are")
        XCTAssertEqual(SheetArrangement(places: [], perSheet: 4, ownCounts: [3]).ownCounts, [3], "three too (2.4)")
    }

    func testANumberStaysWithItsPhotosWhenTheCommonOneChanges() {
        var sheets = SheetArrangement.listOrder(all, layout: .two)
        sheets.setCount(.one, ofSheet: 2)                                                // [a b] [c d] [e] [f -]
        let kept = SheetArrangement().reconciled(with: all, layout: .two).changed(to: sheets, of: all, leavingOut: [])
        XCTAssertEqual(kept.places, [], "in list order: only the numbers are kept")
        XCTAssertEqual(kept.reconciled(with: all, layout: .one).sheets, [[a], [b], [c], [d], [e], [f]])
        XCTAssertEqual(kept.reconciled(with: all, layout: .four).sheets, [[a, b, c, d], [e], [f, nil, nil, nil]])
        XCTAssertEqual(kept.reconciled(with: all, layout: .two), sheets, "and back")
    }

    func testASheetLeftOutAltogetherGoesWithItsNumber() {
        var whole = SheetArrangement.listOrder(all, layout: .four)
        whole.setCount(.one, ofSheet: 0)                                                 // [a] [b c d e] [f - - -]
        var shown = whole.leavingOut([a])
        XCTAssertEqual(shown.sheets, [[b, c, d, e], [f, nil, nil, nil]], "the others print as before")
        XCTAssertEqual(shown.layouts, [.four, .four])
        XCTAssertFalse(whole.leavingOut([b, c, d, e, f, a]).hasOwnCounts)
        // Another sheet changed meanwhile: the first comes back with its number.
        shown.setCount(.two, ofSheet: 1)                                                 // [b c d e] [f -]
        let kept = whole.changed(to: shown, of: all, leavingOut: [a])
        XCTAssertEqual(kept.reconciled(with: all, layout: .four).sheets, [[a], [b, c, d, e], [f, nil]])
        XCTAssertEqual(kept.places, [], "still the list in order")
        // The last sheet, the one with a number, left out: nothing says that some sheet has its own.
        var last = SheetArrangement.listOrder([a, b, c], layout: .two)
        last.setCount(.one, ofSheet: 1)
        XCTAssertFalse(last.leavingOut([c]).hasOwnCounts)
    }

    /// Two photos per sheet, one of them alone: it stays alone whatever happens to the others.
    func testANumberStaysWithItsPhotosWhenPhotosOfOtherSheetsGo() {
        var sheets = SheetArrangement.listOrder(all, layout: .two)
        sheets.setCount(.one, ofSheet: 1)                                                // [a b] [c] [d e] [f -]
        let whole = sheets, numbers = sheets.countsOnly
        XCTAssertEqual(whole.leavingOut([a]).sheets, [[b, nil], [c], [d, e], [f, nil]])
        XCTAssertEqual(whole.leavingOut([a]).layoutByPhoto[c], .one)
        XCTAssertEqual(whole.leavingOut([a, d]).sheets, [[b, nil], [c], [e, f]], "the others close up between them")
        let kept = numbers.removing(a, from: all, layout: .two).reconciled(with: [b, c, d, e, f], layout: .two)
        XCTAssertEqual(kept.sheets, [[b, nil], [c], [d, e], [f, nil]])
        XCTAssertEqual(kept.ownCounts, [nil, 1])
        // Its places left free are filled from the sheets after it.
        var four = SheetArrangement.listOrder(all, layout: .one)
        four.setCount(.four, ofSheet: 0)
        four = four.inListOrder(all)                                                     // [a b c d] [e] [f]
        XCTAssertEqual(four.leavingOut([b]).sheets, [[a, c, d, e], [f]])
        XCTAssertEqual(four.countsOnly.removing(b, from: all, layout: .one).places, [], "still the list in order")
        // A sheet changed while a photo is left out: that photo comes back where it was.
        var shown = whole.leavingOut([a])
        shown.setCount(.one, ofSheet: 2)                                                 // [b -] [c] [d] [e f]
        let back = whole.changed(to: shown, of: all, leavingOut: [a]).reconciled(with: all, layout: .two)
        XCTAssertEqual(back.sheets, [[a, b], [c], [d], [e, f]])
    }

    /// The common number changed since the numbers were chosen, or a photo added: the sheets are those shown now.
    func testTheSheetsShownNowCount() {
        let numbers = SheetArrangement(places: [], perSheet: 2, ownCounts: [nil, 4])     // [a b] [c d e f]
        let one = numbers.removing(a, from: all, layout: .one).reconciled(with: [b, c, d, e, f], layout: .one)
        XCTAssertEqual(one.sheets, [[b], [c, d, e, f]])
        let placed = SheetArrangement(places: [a, b, nil, nil, nil, c], perSheet: 1, ownCounts: [nil, 4])   // [a] [b - - -] [c]
        XCTAssertEqual(placed.reconciled(with: [a, b, c, d], layout: .two).sheets, [[a, nil], [b, d, nil, nil], [c, nil]],
                       "the photo added stays on the sheet where it was shown")
        XCTAssertEqual(placed.removing(b, from: [a, b, c, d], layout: .one).reconciled(with: [a, c, d], layout: .one).sheets,
                       [[a], [nil, d, nil, nil], [c]])
    }

    /// A sheet with its own number and empty places, left out while another sheet is changed: it comes back as it was.
    func testASheetLeftOutKeepsItsNumberWhenAnotherIsChanged() {
        let whole = SheetArrangement(places: [a, nil, b, c], perSheet: 1, ownCounts: [2])       // [a -] [b] [c]
        var shown = whole.leavingOut([a])                                                       // [b] [c]
        XCTAssertEqual(whole.changed(to: shown, of: [a, b, c], leavingOut: [a]), whole, "nothing changed")
        shown.setCount(.two, ofSheet: 1)                                                        // [b] [c -]
        let back = whole.changed(to: shown, of: [a, b, c], leavingOut: [a]).reconciled(with: [a, b, c], layout: .one)
        XCTAssertEqual(back.sheets, [[a, nil], [b], [c, nil]])
        // One of the two photos of a sheet left out removed: the other keeps the sheet.
        let two = SheetArrangement(places: [], perSheet: 1, ownCounts: [2])                     // [a b] [c]
        let kept = two.removing(b, from: [a, b, c], leavingOut: [a, b], layout: .one).reconciled(with: [a, c], layout: .one)
        XCTAssertEqual(kept.sheets, [[a, nil], [c]])
        XCTAssertEqual(kept.leavingOut([a]).sheets, [[c]])
    }

    /// The last session's sheets come back while photos were already being added: every number stays with its photos.
    func testTheNumbersOfTheLastSessionStayWithTheirPhotos() {
        let saved = SheetArrangement(places: [], perSheet: 1, ownCounts: [nil, 2])              // [a] [b c]
        let none = SheetArrangement()
        XCTAssertEqual(SheetArrangement.reopening(saved, of: [a, b, c], before: none, of: [d], layout: .one), saved)
        // "a" was opened with the app again: it is now last in the list.
        let twice = SheetArrangement.reopening(saved, of: [a, b, c], before: none, of: [a, d], layout: .one)
        XCTAssertEqual(twice.reconciled(with: [b, c, a, d], layout: .one).sheets, [[a], [b, c], [d]])
        // A sheet already changed: its number does not pass to the photos that come before it.
        let chosen = SheetArrangement(places: [], perSheet: 1, ownCounts: [2])                  // [d e]
        let both = SheetArrangement.reopening(saved, of: [a, b, c], before: chosen, of: [d, e], layout: .one)
        XCTAssertEqual(both.reconciled(with: [a, b, c, d, e], layout: .one).sheets, [[a], [b, c], [d, e]])
        XCTAssertEqual(both.places, [], "still the list in order")
        XCTAssertEqual(SheetArrangement.reopening(none, of: [a], before: chosen, of: [d, e], layout: .one)
            .reconciled(with: [a, d, e], layout: .one).sheets, [[a], [d, e]])
        let moved = SheetArrangement(places: [e, d], perSheet: 2)
        XCTAssertEqual(SheetArrangement.reopening(none, of: [a], before: moved, of: [d, e], layout: .two), moved, "without numbers, as before")
    }

    func testAllTheSheetsAreShownOnlyWhereThereIsAChoice() {
        let two = SheetArrangement.listOrder([a, b], layout: .one), last = SheetArrangement.listOrder([a], layout: .one)
        XCTAssertFalse(PreviewPanel.showsAllSheets(two, isAlone: true, chosen: nil))
        XCTAssertTrue(PreviewPanel.showsAllSheets(two, isAlone: true, chosen: true))
        XCTAssertFalse(PreviewPanel.showsAllSheets(last, isAlone: true, chosen: true), "the only photo left: its crop can be moved again")
        XCTAssertTrue(PreviewPanel.showsAllSheets(last, isAlone: false, chosen: false))
    }

    /// A photo moved away empties its sheet; what is left is the list in order, and follows it.
    func testAnEmptiedSheetLeavesTheListInOrder() {
        var sheets = SheetArrangement.listOrder([a, b, c], layout: .one)
        sheets.setCount(.two, ofSheet: 1)                                                // [a] [b -] [c]
        sheets.swapPlaces(2, 3)                                                          // [a] [b c] [-]
        let kept = SheetArrangement.listOrder([a, b, c], layout: .one).changed(to: sheets, of: [a, b, c], leavingOut: [])
        XCTAssertEqual(kept.places, [])
        XCTAssertEqual(kept.reconciled(with: [a, c, d], layout: .one).sheets, [[a], [c, d]])
    }

    func testPhotosLeftOutWithSheetsOfDifferentNumbers() {
        var whole = SheetArrangement.listOrder(all, layout: .four)
        whole.setCount(.one, ofSheet: 0)                                                 // [a] [b c d e] [f - - -]
        let shown = whole.leavingOut([c])
        XCTAssertEqual(shown.sheets, [[a], [b, d, e, f]])
        XCTAssertEqual(whole.merging(shown, leavingOut: [c]), whole)
        var changed = shown
        changed.setCount(.two, ofSheet: 1)                                               // [a] [b d] [e f - -]
        let merged = whole.merging(changed, leavingOut: [c])
        XCTAssertEqual(merged.leavingOut([c]), changed)
        XCTAssertEqual(Set(merged.photos), Set(all))
        XCTAssertEqual(whole.leavingOut([a, b, c, d, e, f]).sheets, [])
    }

    func testRepeatedPhotosWithTheirOwnNumberOfCopies() {
        let sheets = SheetArrangement.repeating([a, b, c], layout: .four, own: [b: .one, c: .two, d: .one])
        XCTAssertEqual(sheets.sheets, [[a, a, a, a], [b], [c, c]])
        XCTAssertEqual(sheets.layouts, [.four, .one, .two])
        XCTAssertTrue(sheets.repeatsEachPhoto)
    }

    /// Whatever is chosen, in any order: no photo is lost or printed twice, every sheet is whole and has a photo.
    func testNoPhotoIsEverLost() {
        var random = SystemRandomNumberGenerator()
        let photos = (0..<12).map { URL(fileURLWithPath: "/p/\($0).jpg") }
        for _ in 0..<400 {
            var list = Array(photos.prefix(Int.random(in: 1...12, using: &random)))
            var leftOut = Set<URL>(), kept = SheetArrangement(), layout = SheetLayout.allCases.randomElement(using: &random)!
            for _ in 0..<25 {
                let whole = kept.reconciled(with: list, layout: layout)
                var shown = whole.leavingOut(leftOut)
                // Sheets with their own number: their photos never share another sheet because of the others.
                for (sheet, range) in whole.ranges.enumerated() where whole.ownCounts.indices.contains(sheet) && whole.ownCounts[sheet] != nil {
                    let there = Set(whole.places[range].compactMap { $0 }.filter { !leftOut.contains($0) })
                    XCTAssertTrue(there.isEmpty || shown.sheets.contains { $0.count == range.count && there.isSubset(of: Set($0.compactMap { $0 })) })
                }
                XCTAssertEqual(whole.photos.count, list.count)
                XCTAssertEqual(Set(whole.photos), Set(list))
                XCTAssertEqual(shown.photos.count, list.filter { !leftOut.contains($0) }.count)
                XCTAssertTrue(whole.sheets.allSatisfy { $0.contains { $0 != nil } })
                XCTAssertEqual(whole.sheets.map(\.count), whole.layouts.map(\.rawValue))
                XCTAssertEqual(shown.sheets.map(\.count), shown.layouts.map(\.rawValue))
                switch Int.random(in: 0..<7, using: &random) {
                case 0: layout = SheetLayout.allCases.randomElement(using: &random)!
                case 1:
                    guard let index = list.indices.randomElement(using: &random) else { continue }
                    kept = kept.removing(list[index], from: list, leavingOut: leftOut, layout: layout)
                    let wasLeftOut = leftOut.contains(list[index]), isCurrent = kept.perSheet == layout.rawValue || kept.hasOwnCounts
                    list.remove(at: index)
                    leftOut.formIntersection(list)
                    if wasLeftOut, isCurrent { XCTAssertEqual(kept.reconciled(with: list, layout: layout).leavingOut(leftOut), shown) }
                case 2: if let new = photos.first(where: { !list.contains($0) }) { list.append(new) }
                case 3: if let photo = list.randomElement(using: &random) { leftOut.formSymmetricDifference([photo]) }
                case 4, 5:
                    guard let sheet = shown.sheets.indices.randomElement(using: &random) else { continue }
                    shown.setCount(SheetLayout.allCases.randomElement(using: &random)!, ofSheet: sheet)
                    kept = whole.changed(to: shown, of: list, leavingOut: leftOut)
                    XCTAssertEqual(kept.reconciled(with: list, layout: layout).leavingOut(leftOut), shown, "what was chosen is what is shown")
                    // A sheet left out altogether is not shown: it is not changed either.
                    let after = kept.reconciled(with: list, layout: layout)
                    for (sheet, range) in whole.ranges.enumerated() where whole.ownCounts.indices.contains(sheet) && whole.ownCounts[sheet] != nil {
                        let there = Set(whole.places[range].compactMap { $0 })
                        guard there.isSubset(of: leftOut) else { continue }
                        XCTAssertTrue(after.ranges.enumerated().contains { index, places in
                            after.ownCounts.indices.contains(index) && after.ownCounts[index] == range.count && Set(after.places[places].compactMap { $0 }) == there
                        })
                    }
                default:
                    guard let one = shown.places.indices.randomElement(using: &random), let other = shown.places.indices.randomElement(using: &random) else { continue }
                    shown.swapPlaces(one, other)
                    kept = whole.changed(to: shown, of: list, leavingOut: leftOut)
                    XCTAssertEqual(kept.reconciled(with: list, layout: layout).leavingOut(leftOut), shown.withoutEmptySheets())
                }
            }
        }
    }
}
