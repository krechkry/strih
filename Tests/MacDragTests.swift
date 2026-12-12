import XCTest
@testable import Bombocut

/// Mac block 29: what a drag from the workspace carries, and Finder files told apart from project files.
final class MacDragTests: XCTestCase {
    func testTaggedItemsRoundTrip() {
        let items: [DragItem] = [.effect("vhs"), .transition("fade"), .cutStyle("flash"), .filter("film:portra"),
                                 .libraryPicture("/Users/x/Library/logo.png"), .librarySound("/a b/c.mp3"),
                                 .bomboSound("oga-100-cc0-sfx-explosion")]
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

    /// Block 35: a Sound library sound is dropped by its id, and the drop knows it.
    func testSoundLibraryDrag() {
        guard case .bomboSound(let id)? = DragItem(DragItem.bomboSound("abc").text) else { return XCTFail() }
        XCTAssertEqual(id, "abc")
        XCTAssertFalse(DragItem.bomboSound("abc").forClip)
    }

    /// Music off (MusicFeature.robo) = no Music tab, the Sound library off (SoundLibraryFeature, until 1.5) = no
    /// Sounds tab; a remembered tab that is gone opens Media.
    func testWorkspaceTabsWithoutMusicAndSoundLibrary() {
        XCTAssertEqual(Workspace.Tab.shown.contains(.sounds), SoundLibraryFeature.on)
        XCTAssertEqual(Workspace.Tab.current("sounds"), SoundLibraryFeature.on ? .sounds : .media)
        XCTAssertEqual(Workspace.Tab.current("nonsense"), .media)
        if !MusicFeature.robo {
            XCTAssertFalse(Workspace.Tab.shown.contains(.music))
            XCTAssertEqual(Workspace.Tab.current("music"), .media)
        }
    }

    func testEffectsAndFiltersNeedAClip() {
        XCTAssertTrue(DragItem.effect("vhs").forClip)
        XCTAssertTrue(DragItem.filter("x").forClip)
        XCTAssertFalse(DragItem.transition("fade").forClip)
        XCTAssertFalse(DragItem.media("a.mov").forClip)
    }
}

/// Mac block 29: the Media tab's sort orders.
final class MediaSortTests: XCTestCase {
    private let items = [
        MediaItem(file: "a", kind: .sound, length: 30, firstUse: 0, uses: 1, name: "Zvuk"),
        MediaItem(file: "b", kind: .video, length: 5, firstUse: 1, uses: 3, name: "Video 10"),
        MediaItem(file: "c", kind: .picture, length: 0, firstUse: 2, uses: 1, name: "Video 2"),
    ]

    func testTimelineOrderKeepsTheList() {
        XCTAssertEqual(MediaSort.timeline.sorted(items, ascending: true).map(\.file), ["a", "b", "c"])
    }

    func testNameSortsNumbersNaturally() {
        XCTAssertEqual(MediaSort.name.sorted(items, ascending: true).map(\.file), ["c", "b", "a"])
        XCTAssertEqual(MediaSort.name.sorted(items, ascending: false).map(\.file), ["a", "b", "c"])
    }

    func testLengthKindUsesAndDate() {
        XCTAssertEqual(MediaSort.length.sorted(items, ascending: true).map(\.file), ["c", "b", "a"])
        XCTAssertEqual(MediaSort.kind.sorted(items, ascending: true).map(\.file), ["b", "c", "a"])
        XCTAssertEqual(MediaSort.uses.sorted(items, ascending: false).first?.file, "b")
        let d = Date()
        let dates = ["a": d, "b": d.addingTimeInterval(-60), "c": d.addingTimeInterval(60)]
        XCTAssertEqual(MediaSort.date.sorted(items, ascending: true, dates: dates).map(\.file), ["b", "a", "c"])
    }
}
