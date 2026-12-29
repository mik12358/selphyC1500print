import XCTest
@testable import SELPHYCP1500Print

final class SheetArrangementTests: XCTestCase {
    private let a = URL(fileURLWithPath: "/p/a.jpg"), b = URL(fileURLWithPath: "/p/b.jpg"), c = URL(fileURLWithPath: "/p/c.jpg")
    private let d = URL(fileURLWithPath: "/p/d.jpg"), e = URL(fileURLWithPath: "/p/e.jpg"), f = URL(fileURLWithPath: "/p/f.jpg")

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
}
