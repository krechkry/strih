import SwiftUI
import XCTest
@testable import Bombocut

/// The bottom bar (Krystof 2026-12-25): Split of what's selected stays on the left while the other tools go under it,
/// and the bar opens where it was left, so the same thing can be done to one clip after another.
@MainActor
final class ToolBarTests: XCTestCase {
    // MARK: How long it remembers

    private func memory() -> (ToolBarMemory, (TimeInterval) -> Void) {
        let m = ToolBarMemory()
        var clock = Date(timeIntervalSince1970: 1000)
        m.now = { clock }
        m.selected("none")
        return (m, { clock += $0 })
    }

    func testFromClipToClipItStays() {
        let (m, wait) = memory()
        m.selected("clip")
        m.scrolled("clip", to: 420)
        wait(300)
        XCTAssertEqual(m.start("clip"), 420, "while a clip is selected there is no limit")
        m.selected("clip")
        XCTAssertEqual(m.start("clip"), 420)
    }

    func testAfterATapAwayItHoldsFifteenSeconds() {
        let (m, wait) = memory()
        m.selected("clip")
        m.scrolled("clip", to: 420)
        m.selected("none")
        wait(14.9)
        XCTAssertEqual(m.start("clip"), 420)
        // selected again in time: it holds, and the fifteen seconds start over with the next tap away
        m.selected("clip")
        wait(60)
        m.selected("none")
        wait(10)
        XCTAssertEqual(m.start("clip"), 420)
        wait(5.1)
        XCTAssertEqual(m.start("clip"), 0, "from the start")
        m.selected("clip")
        wait(1)
        XCTAssertEqual(m.start("clip"), 0, "the old place doesn't come back")
    }

    func testEveryKindHasAPlaceOfItsOwn() {
        let (m, wait) = memory()
        m.selected("clip")
        m.scrolled("clip", to: 420)
        m.selected("text")
        XCTAssertEqual(m.start("text"), 0)
        m.scrolled("text", to: 90)
        wait(5)
        m.selected("clip")
        XCTAssertEqual(m.start("clip"), 420)
        XCTAssertEqual(m.start("text"), 90)
        // a bar that is on its way out can still say where it is: that doesn't keep it for longer
        m.scrolled("text", to: 80)
        wait(16)
        XCTAssertEqual(m.start("text"), 0)
        m.scrolled("clip", to: -30)
        XCTAssertEqual(m.start("clip"), 0, "pulled past its start")
    }

    // MARK: The bar in the editor

    private var window: UIWindow?

    override func tearDown() async throws {
        window?.isHidden = true
        window = nil
    }

    /// The editor on the screen, `width` points wide.
    private func open(_ p: Project, width: CGFloat = 375) async throws -> EditorModel {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let m = EditorModel(project: p, store: ProjectStore(persist: false))
        let w = UIWindow(windowScene: scene)
        w.frame = CGRect(x: 0, y: 0, width: width, height: 667)
        w.rootViewController = UIHostingController(rootView: EditorView(model: m) {}.environment(\.helperPractice, true))
        w.isHidden = false
        window = w
        HelperAnchors.shared.practice = true
        addTeardownBlock { @MainActor in HelperAnchors.shared.practice = false; m.tearDown() }
        await settle()
        return m
    }

    private func settle() async { try? await Task.sleep(for: .seconds(0.6)) }

    /// The part of the bar that scrolls.
    private func bar() throws -> UIScrollView {
        let tools = try XCTUnwrap(HelperAnchors.shared.rect(HelperAnchor.editorTools))
        func all(_ v: UIView) -> [UIView] { [v] + v.subviews.flatMap(all) }
        let found = all(try XCTUnwrap(window)).compactMap { $0 as? UIScrollView }.filter {
            let r = $0.convert($0.bounds, to: nil)
            return r.height < 90 && tools.insetBy(dx: -2, dy: -10).contains(r)
        }
        return try XCTUnwrap(found.last)
    }

    private func x(_ tool: String) throws -> CGFloat { try XCTUnwrap(HelperAnchors.shared.rect(HelperAnchor.tool(tool)), tool).minX }

    private var project: Project {
        var p = Project(name: "Bar")
        p.clips = [Clip(mediaFile: "a.mov", sourceDuration: 5), Clip(mediaFile: "b.mov", sourceDuration: 5)]
        p.overlays = [Overlay(kind: .text("T"), start: 0, duration: 2),
                      Overlay(kind: .video(file: "v.mov", sourceDuration: 5, inPoint: 0), start: 0, duration: 2)]
        p.audio = [AudioItem(file: "s.m4a", name: "S", sourceDuration: 9, start: 0, duration: 3)]
        return p
    }

    func testSplitStaysAndTheOthersGoUnderIt() async throws {
        let p = project
        let m = try await open(p)
        let picks: [(String, () -> Void)] = [
            ("clip", { m.selectedClipID = p.clips[0].id }), ("text", { m.selectOverlay(p.overlays[0].id) }),
            ("layer", { m.selectOverlay(p.overlays[1].id) }), ("sound", { m.selectAudio(p.audio[0].id) }),
        ]
        for (kind, pick) in picks {
            m.selectOverlay(nil); m.selectAudio(nil); m.selectedClipID = nil
            await settle()
            pick()
            await settle()
            let strip = try bar()
            let split = try XCTUnwrap(HelperAnchors.shared.rect(HelperAnchor.tool("Split")))
            XCTAssertEqual(split.minX, ToolBarSize.pinnedEdge, accuracy: 1, kind)
            XCTAssertEqual(split.width, ToolBarSize.pinned, accuracy: 1, "\(kind): narrow, and still a full size button")
            XCTAssertGreaterThanOrEqual(strip.convert(strip.bounds, to: nil).minX, split.maxX - 1, "\(kind): it is not in the part that scrolls")
            XCTAssertGreaterThan(strip.bounds.width, 265, "\(kind): room for the others on the iPhone SE")
            let bin = try XCTUnwrap(HelperAnchors.shared.rect(HelperAnchor.editorDelete))
            XCTAssertEqual(bin.width, 38, accuracy: 0.5, kind)
            XCTAssertEqual(375 - bin.maxX, 10, accuracy: 1, kind)
            let other = try x(kind != "text" ? "Speed" : "Transform")
            strip.setContentOffset(CGPoint(x: 150, y: 0), animated: false)
            await settle()
            XCTAssertEqual(try x("Split"), split.minX, accuracy: 0.5, "\(kind): it stays")
            XCTAssertEqual(try x(kind != "text" ? "Speed" : "Transform"), other - 150, accuracy: 1, "\(kind): the others move")
        }
    }

    /// The words of every tool that can be on fit on its plate in one line, and Split in its narrow place, in every
    /// language the app has. (With a larger text from Settings they shrink to it, on the small phones it never grows.)
    func testWordsFit() throws {
        let font = UIFont.systemFont(ofSize: 11, weight: .semibold)
        let app = Bundle(for: EditorModel.self)
        let languages = app.localizations.filter { $0 != "Base" }
        XCTAssertTrue(languages.contains("cs"))
        for language in languages {
            let b = app.path(forResource: language, ofType: "lproj").flatMap(Bundle.init(path:)) ?? app
            func width(_ label: String) -> CGFloat {
                NSString(string: b.localizedString(forKey: label, value: label, table: nil)).size(withAttributes: [.font: font]).width
            }
            // (a little smaller letters are fine, tiny ones aren't)
            for label in ["Effects", "AutoZoom", "Chroma Key", "Merge", "BPM", "Fades", "Beats", "Area", "Track", "Audio FX", "Enable", "Layers"] {
                XCTAssertLessThan(width(label) * 0.85, ToolBarSize.plate.width - 4, "\(language) \(label)")
            }
            XCTAssertLessThan(width("Split") * 0.9, ToolBarSize.pinned, language)
        }
    }

    /// The NEW label doesn't lie on the plate of a tool that is on, and the plate stays in the bar.
    func testNewLabelStaysOffThePlate() {
        let label = UIHostingController(rootView: NewLabel()).sizeThatFits(in: CGSize(width: 300, height: 300))
        XCTAssertLessThanOrEqual(ToolBarSize.newOverPlate + label.height, ToolBarSize.plateTop(new: true) + 0.5)
        let above = (ToolBarSize.height - ToolBarSize.tool.height) / 2
        XCTAssertGreaterThanOrEqual(ToolBarSize.newOverPlate, -above)
        XCTAssertLessThanOrEqual(ToolBarSize.plateTop(new: true) + ToolBarSize.plate.height, ToolBarSize.tool.height + above)
        XCTAssertEqual(ToolBarSize.plateTop(new: false), 3)
    }

    /// On is a lighter shade of the tool's own group, never lime; white tools stay white.
    func testOnIsALighterShadeOfItsGroup() {
        func rgb(_ c: Color) -> (CGFloat, CGFloat, CGFloat) {
            var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0
            UIColor(c).getRed(&r, green: &g, blue: &b, alpha: nil)
            return (r, g, b)
        }
        for g in [ToolGroup.look, .frame, .text, .sound] {
            let was = rgb(g.tint ?? .black), lit = rgb(g.lit)
            for (a, b) in [(was.0, lit.0), (was.1, lit.1), (was.2, lit.2)] { XCTAssertEqual(b, a + (1 - a) * 0.55, accuracy: 0.02, "\(g)") }
        }
        for g in [ToolGroup.cut, .rare, .other] { XCTAssertEqual(rgb(g.lit).2, 1, accuracy: 0.01, "\(g)") }
    }

    func testTheBarOpensWhereItWasLeft() async throws {
        let p = project
        let m = try await open(p)
        m.selectedClipID = p.clips[0].id
        await settle()
        try bar().setContentOffset(CGPoint(x: 490, y: 0), animated: false)
        await settle()
        // straight to the other clip
        m.selectedClipID = p.clips[1].id
        await settle()
        XCTAssertEqual(try bar().contentOffset.x, 490, accuracy: 1, "clip to clip")
        // away and back
        m.selectedClipID = nil
        await settle()
        XCTAssertEqual(try bar().contentOffset.x, 0, accuracy: 1, "nothing selected: a bar of its own")
        m.selectedClipID = p.clips[0].id
        await settle()
        XCTAssertEqual(try bar().contentOffset.x, 490, accuracy: 1, "tapped away and back")
        // a text has a place of its own
        m.selectedClipID = nil
        m.selectOverlay(p.overlays[0].id)
        await settle()
        XCTAssertEqual(try bar().contentOffset.x, 0, accuracy: 1, "a text")
        // Bombo still brings a tool into view, next to Split and not under it
        HelperRouter.shared.reveal(HelperAnchor.tool("Track"))
        await settle()
        XCTAssertGreaterThan(try x("Track"), try x("Split") + ToolBarSize.pinned)
        XCTAssertLessThan(try x("Track"), 375 - 66)
    }
}
