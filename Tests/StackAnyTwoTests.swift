import XCTest
@testable import Bombocut

/// Any two media make a Stack (iOS 1.6 05, Krystof 2026-12-24: "mělo by stačit 2 jakékoliv media").
@MainActor
final class StackAnyTwoTests: XCTestCase {
    /// Four clips of 2 s, a text over the first, a GIF over the last.
    private func project() -> Project {
        var p = Project(name: "any two")
        p.clips = (0..<4).map { _ in Clip(mediaFile: "a.mov", sourceDuration: 2) }
        p.overlays = [Overlay(kind: .text("x"), start: 0.5, duration: 1), Overlay(kind: .sticker("basic.heart", color: RGBA(r: 1, g: 1, b: 1)), start: 6.5, duration: 1)]
        return p
    }

    func testTheButtonCountsClipsAndLayersNotSounds() {
        var p = Project(name: "count")
        XCTAssertEqual(p.stackableCount, 0)
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 2)]
        p.audio = [AudioItem(file: "a.m4a", name: "a", sourceDuration: 2, start: 0, duration: 2)]
        XCTAssertEqual(p.stackableCount, 1)
        p.overlays = [Overlay(kind: .text("x"), start: 0, duration: 1)]
        XCTAssertEqual(p.stackableCount, 2)
    }

    func testAClipAndALayerOverIt() {
        let p = project()
        let s = p.stackOf([p.clips[0].id, p.overlays[0].id])
        XCTAssertEqual(s?.stack.clipIDs, [p.clips[0].id])
        XCTAssertEqual(s?.stack.layerIDs, [p.overlays[0].id])
        XCTAssertEqual(s?.reached, false)
    }

    func testTwoLayersFarApart() {
        let p = project()
        let s = p.stackOf(Set(p.overlays.map(\.id)))
        XCTAssertEqual(s?.stack.clipIDs, [])
        XCTAssertEqual(s?.stack.layerIDs, p.overlays.map(\.id))
    }

    #if os(iOS)
    /// The layer sits over the last clip, the second one is picked: the clips between join, nothing before it.
    func testALayerElsewhereBringsTheClipsBetween() {
        let p = project()
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.stackClips([p.clips[1].id, p.overlays[1].id])
        XCTAssertEqual(model.project.stacks.count, 1)
        XCTAssertEqual(model.project.stacks.first?.clipIDs, p.clips[1...3].map(\.id))
        XCTAssertEqual(model.project.stacks.first?.layerIDs, [p.overlays[1].id])
        model.undo()
        XCTAssertTrue(model.project.stacks.isEmpty)
        let back = p.stackOf([p.clips[2].id, p.overlays[0].id])
        XCTAssertEqual(back?.stack.clipIDs, p.clips[0...2].map(\.id))
        XCTAssertEqual(back?.reached, true)
    }
    #endif

    func testOneThingIsNoStack() {
        let p = project()
        XCTAssertNil(p.stackOf([p.clips[0].id]))
        XCTAssertNil(p.stackOf([p.overlays[0].id]))
    }

    #if os(iOS)
    /// All with one clip picks the layers too, so there is something to put together.
    func testAllWithOneClip() {
        var p = project()
        p.clips = [p.clips[0]]
        let model = EditorModel(project: p, store: ProjectStore())
        defer { model.tearDown() }
        model.startStackPick()
        model.pickAll()
        XCTAssertEqual(model.pick?.picked, Set([p.clips[0].id] + p.overlays.map(\.id)))
    }
    #endif
}
