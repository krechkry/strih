import XCTest
@testable import Bombocut

/// Muted colors for the drawn GIFs and a default color for every one of them (iOS 1.6 14).
@MainActor
final class GifColorTests: XCTestCase {
    private let arrow = Sticker.basic(.arrow), circle = Sticker.basic(.circle)
    private let rust = GifColors.muted[0].color, dusk = GifColors.muted[3].color
    private let suite = "gif-color-tests"
    private var defaults: UserDefaults!

    override func setUp() async throws {
        defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() async throws { defaults.removePersistentDomain(forName: suite) }

    private func editor(_ layers: [Overlay] = []) -> EditorModel {
        var p = Project(name: "Colors")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 10)]
        p.overlays = layers
        p.normalizeOverlays()
        return EditorModel(project: p, store: ProjectStore())
    }

    private func color(_ o: Overlay?) -> RGBA? {
        if case .sticker(_, let c)? = o?.kind { return c }
        return nil
    }

    func testTheOfferHasNoLime() {
        XCTAssertEqual(GifColors.muted.count, 6)
        XCTAssertEqual(GifColors.presets.count, 8)
        XCTAssertTrue(GifColors.presets.contains { $0.color == .white })
        XCTAssertTrue(GifColors.presets.contains { $0.color == .black })
        XCTAssertFalse(GifColors.presets.contains { $0.color.near(.lime) })
        // captions, texts and the rest keep theirs
        XCTAssertTrue(RGBA.palette.contains(.lime))
    }

    /// Kept for each GIF on its own, and a value nobody can read is no color.
    func testKeptForEachGif() throws {
        XCTAssertNil(GifColors.picked(arrow, defaults))
        GifColors.pick(rust, for: arrow, defaults)
        GifColors.pick(.black, for: circle, defaults)
        XCTAssertTrue(try XCTUnwrap(GifColors.picked(arrow, defaults)).near(rust))
        XCTAssertEqual(GifColors.picked(circle, defaults), .black)
        XCTAssertNil(GifColors.picked(.bombo, defaults))
        GifColors.pick(dusk, for: arrow, defaults)
        XCTAssertTrue(try XCTUnwrap(GifColors.picked(arrow, defaults)).near(dusk))
        XCTAssertEqual(GifColors.picked(circle, defaults), .black)
        for raw in ["", "x", "[1]"] { XCTAssertTrue(GifColors.decode(raw).isEmpty) }
        XCTAssertEqual(GifColors.decode("{\"bombo\":\"nope\",\"cinema\":\"#FFFFFF\"}"), ["cinema": .white])
    }

    /// Without a default a tile has one of the muted colors, always the same one, and neighbors differ.
    func testUnpickedTiles() {
        let muted = Set(GifColors.muted.map(\.color))
        for s in Sticker.all {
            XCTAssertTrue(muted.contains(GifColors.unpicked(s)), s.id)
            XCTAssertEqual(GifColors.color(of: s, defaults), GifColors.unpicked(s))
        }
        XCTAssertEqual(Set(Sticker.all.map(GifColors.unpicked)), muted)
        for shelf in GifLibrary.categories.map(\.id) {
            let tiles = GifLibrary.items(mine: []).filter { $0.categories.contains(shelf) }
            let colors: [RGBA?] = tiles.map { item in
                if case .sticker(let s) = item { return GifColors.unpicked(s) }
                return nil
            }
            for (i, c) in colors.enumerated() {
                guard let c else { continue }
                if i % 3 < 2, i + 1 < colors.count { XCTAssertNotEqual(c, colors[i + 1], tiles[i].id) }
                if i + 3 < colors.count { XCTAssertNotEqual(c, colors[i + 3], tiles[i].id) }
            }
        }
    }

    /// The first tap asks and changes nothing. Closed without a color: asked again. A color picked: kept, the GIF is on
    /// the video in it. The next tap adds it without asking.
    func testFirstAndSecondTap() throws {
        let m = editor()
        defer { m.tearDown() }
        for _ in 0..<2 {
            XCTAssertEqual(m.gifTapped(arrow, defaults), GifColorAsk(sticker: arrow, adds: true))
            XCTAssertTrue(m.project.overlays.isEmpty)
            XCTAssertNil(GifColors.picked(arrow, defaults))
            XCTAssertFalse(m.canUndo)
        }
        m.gifColorPicked(rust, GifColorAsk(sticker: arrow, adds: true), defaults)
        XCTAssertEqual(m.project.overlays.count, 1)
        XCTAssertTrue(try XCTUnwrap(color(m.project.overlays[0])).near(rust))
        XCTAssertNil(m.gifTapped(arrow, defaults))
        XCTAssertEqual(m.project.overlays.count, 2)
        XCTAssertEqual(color(m.project.overlays[1]), color(m.project.overlays[0]))
        // another GIF has its own question
        XCTAssertNotNil(m.gifTapped(circle, defaults))
        XCTAssertEqual(m.project.overlays.count, 2)
    }

    /// Hold: only the default changes. And a GIF painted on the video doesn't change the default.
    func testTheDefaultAndTheLayersAreApart() throws {
        let m = editor()
        defer { m.tearDown() }
        m.gifColorPicked(rust, GifColorAsk(sticker: arrow, adds: true), defaults)
        let before = m.project.overlays
        m.gifColorPicked(dusk, GifColorAsk(sticker: arrow, adds: false), defaults)
        XCTAssertEqual(m.project.overlays, before)
        XCTAssertTrue(try XCTUnwrap(GifColors.picked(arrow, defaults)).near(dusk))
        m.setOverlay { $0.kind = .sticker(Sticker.basic(.arrow).id, color: .white) }
        XCTAssertEqual(color(m.project.overlays[0]), .white)
        XCTAssertTrue(try XCTUnwrap(GifColors.picked(arrow, defaults)).near(dusk))
    }

    /// Replace: the layer's color stays, a layer without one takes the GIF's default, else the color of its tile.
    func testReplace() throws {
        let was = GifColors.picked(circle)
        defer {
            var all = GifColors.decode(UserDefaults.standard.string(forKey: GifColors.key) ?? "")
            all[circle.id] = was
            UserDefaults.standard.set(GifColors.encode(all), forKey: GifColors.key)
        }
        let id = GifItem.sticker(circle).id
        var dance = Overlay(kind: .video(file: "gif-a.mov", sourceDuration: 60, inPoint: 0), start: 0, duration: 4)
        dance.loop = 1
        if was == nil {
            let o = dance.showing(.drawing(circle), id: id, canvasAspect: 1)
            XCTAssertEqual(color(o), GifColors.unpicked(circle))
        }
        GifColors.pick(dusk, for: circle)
        XCTAssertTrue(try XCTUnwrap(color(dance.showing(.drawing(circle), id: id, canvasAspect: 1))).near(dusk))
        dance.gifColor = rust
        XCTAssertEqual(color(dance.showing(.drawing(circle), id: id, canvasAspect: 1)), rust)
        let lime = Overlay(kind: .sticker(arrow.id, color: .lime), start: 0, duration: 4)
        XCTAssertEqual(color(lime.showing(.drawing(circle), id: id, canvasAspect: 1)), .lime)
    }

    /// A project from before: its lime GIF stays lime, whatever the default is.
    func testOldLimeGifStaysLime() throws {
        GifColors.pick(rust, for: arrow, defaults)
        var p = Project(name: "Old")
        p.overlays = [Overlay(kind: .sticker(arrow.id, color: .lime), start: 0, duration: 3)]
        let back = try ProjectCoder.decode(Project.self, from: ProjectCoder.encode(p))
        XCTAssertEqual(color(back.overlays[0]), .lime)
        let m = editor(back.overlays)
        defer { m.tearDown() }
        m.gifColorPicked(dusk, GifColorAsk(sticker: arrow, adds: false), defaults)
        XCTAssertEqual(color(m.project.overlays[0]), .lime)
    }
}
