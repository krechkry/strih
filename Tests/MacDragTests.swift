import XCTest
@testable import Bombocut

/// Mac block 29: what a drag from the workspace carries, and Finder files told apart from project files.
final class MacDragTests: XCTestCase {
    func testTaggedItemsRoundTrip() {
        let items: [DragItem] = [.effect("vhs"), .transition("fade"), .cutStyle("flash"), .filter("film:portra"),
                                 .libraryPicture("/Users/x/Library/logo.png"), .librarySound("/a b/c.mp3")]
        for i in items {
            XCTAssertEqual(DragItem(i.text)?.text, i.text)
        }
    }

    func testPlainTextIsAProjectFile() {
        guard case .media(let f)? = DragItem("clip-123.mov") else { return XCTFail() }
        XCTAssertEqual(f, "clip-123.mov")
    }

    func testFinderPathsAreNotOurs() {
        XCTAssertNil(DragItem("/Users/k/Movies/a.mov"))
        XCTAssertNil(DragItem("file:///Users/k/Movies/a.mov"))
        XCTAssertNil(DragItem(""))
        XCTAssertEqual(MacDropBridge.fileURLs(["/a/b.mov", "file:///c/d.mp3", "e.mov"]).map(\.path), ["/a/b.mov", "/c/d.mp3"])
    }

    func testEffectsAndFiltersNeedAClip() {
        XCTAssertTrue(DragItem.effect("vhs").forClip)
        XCTAssertTrue(DragItem.filter("x").forClip)
        XCTAssertFalse(DragItem.transition("fade").forClip)
        XCTAssertFalse(DragItem.media("a.mov").forClip)
    }
}
