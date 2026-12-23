import XCTest
@testable import PhotoServerClient

/// What of the Immich client needs no server (the rest: `ImmichLiveTests`).
final class ImmichClientTests: XCTestCase {
    func testTheCaptionIsTheFirstLineUnlessACameraWroteIt() {
        XCTAssertEqual(ImmichClient.caption(from: "\n  Al mare \nseconda"), "Al mare")
        XCTAssertNil(ImmichClient.caption(from: ""))
        XCTAssertNil(ImmichClient.caption(from: "OLYMPUS DIGITAL CAMERA         "))
        XCTAssertNil(ImmichClient.caption(from: "Sony DSC"))
    }

    func testAPictureImmichMadeIsNamedByItsType() {
        XCTAssertEqual(ImmichClient.renditionName("IMG_1.CR2", type: "image/jpeg"), "IMG_1.jpg")
        XCTAssertEqual(ImmichClient.renditionName("a.b.dng", type: "image/webp"), "a.b.webp")
        XCTAssertNil(ImmichClient.renditionName("moving.gif", type: "image/gif"), "not one the app reads")
        XCTAssertNil(ImmichClient.renditionName("x.jpg", type: nil))
    }

    func testAnAlbumThatSaysItsDateNeedsNoReading() {
        let date = ServerDates.parse("2025-06-06T00:00:00.000Z")
        var catalogue = ServerCatalogue(albums: [ServerAlbum(uid: "a", title: "A", photoCount: 3, newestDate: date),
                                                 ServerAlbum(uid: "b", title: "B", photoCount: 1)])
        XCTAssertEqual(catalogue.albumsNeedingDates.map(\.uid), ["b"])
        XCTAssertEqual(catalogue.date(of: catalogue.albums[0]), date)
        catalogue.setDate(date?.addingTimeInterval(86400), for: catalogue.albums[1])
        XCTAssertEqual(catalogue.listed(search: "", order: .date).map(\.uid), ["b", "a"])
    }
}
