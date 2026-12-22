import XCTest
@testable import Bombocut

/// The bottom tool bar sorted by the color groups (Krystof 2026-12-05): tools of one color always sit together,
/// the groups in the same order in every state. The lists are the bar of each state as written in EditorView
/// (Pro, every optional tool shown); the sort is the one the bar uses.
final class ToolBarOrderTests: XCTestCase {
    private let groupOrder: [ToolGroup] = [.cut, .text, .frame, .look, .sound, .rare, .other]

    /// Every state of the bar, as written (before sorting).
    private let states: [String: [String]] = [
        "nothing selected": ["Split", "Adjustment", "Text", "Stack", "Overlay", "GIFs", "Add sound", "Sound library", "Voiceover",
                             "Auto Mix", "BPM", "Captions", "Remove silence", "Aspect", "Background"],
        "clip": ["Close stack", "Split", "Captions", "Adjust", "Filters", "Effects", "Unstack", "Speed", "Slip", "Crop",
                 "Transform", "AutoZoom", "Track", "Mask", "Chroma Key", "Stabilize", "Motion blur", "Transition", "Freeze", "Reverse",
                 "Fill", "Reset", "Duplicate", "Copy as overlay", "Sound from video", "Speech", "Volume", "Remove silence", "Disable"],
        "stack": ["Open stack", "Split", "Captions", "Layers", "Adjust", "Filters", "Speed", "Crop", "Transform",
                  "AutoZoom", "Track", "Mask", "Chroma Key", "Stabilize", "Motion blur", "Transition", "Freeze", "Fill", "Reset",
                  "Duplicate", "Sound from video", "Speech", "Volume", "Unstack", "Disable"],
        "text": ["Split", "Edit", "Transition", "Composite", "Adjust", "Transform", "Track", "Duplicate", "Disable"],
        "picture or video layer": ["Split", "Transition", "Composite", "Volume", "Speed", "Slip", "Adjust", "Filters",
                                   "Crop", "Transform", "Mask", "Chroma Key", "Track", "Duplicate", "Disable"],
        "captions": ["Split", "Merge", "Edit text", "Style", "Translate", "Presets", "Regenerate", "Import SRT", "Export",
                     "Reset", "Disable"],
        "sound": ["Split", "Volume", "Fades", "Speed", "Speech", "Beats", "Slip", "Reverse", "Duplicate", "Disable"],
        "adjustment layer": ["Split", "Adjust", "Filters", "Transition", "Opacity", "Duplicate", "Disable"],
    ]

    func testEveryStateKeepsEachColorTogetherInOneOrder() {
        for (state, tools) in states {
            let sorted = ToolGroup.sorted(labels: tools)
            XCTAssertEqual(Set(sorted), Set(tools), state)            // nothing lost, nothing added
            XCTAssertEqual(sorted.count, tools.count, state)
            // the groups appear once each, in the bar's order
            var seen: [ToolGroup] = []
            for g in sorted.map(ToolGroup.of) where seen.last != g { seen.append(g) }
            XCTAssertEqual(seen.count, Set(seen).count, "\(state): a color shows up in two places: \(sorted)")
            XCTAssertEqual(seen, groupOrder.filter(seen.contains), "\(state): groups out of order: \(sorted)")
        }
    }

    func testEachGroupKeepsItsOwnOrder() {
        // (the Mac keeps Freeze, Reverse and Copy as overlay in its Cut category)
        XCTAssertEqual(ToolGroup.sorted(labels: states["sound"]!), Device.mac
                       ? ["Split", "Speed", "Slip", "Reverse", "Duplicate", "Volume", "Fades", "Speech", "Beats", "Disable"]
                       : ["Split", "Speed", "Slip", "Duplicate", "Volume", "Fades", "Speech", "Beats", "Reverse", "Disable"])
        XCTAssertEqual(ToolGroup.sorted(labels: states["nothing selected"]!),
                       ["Split", "Stack", "BPM", "Text", "Captions", "Aspect", "Adjustment", "Overlay", "GIFs", "Background",
                        "Add sound", "Sound library", "Voiceover", "Auto Mix", "Remove silence"])
        XCTAssertEqual(ToolGroup.sorted(labels: states["clip"]!),
                       ["Close stack", "Split", "Unstack", "Speed", "Slip"]
                       + (Device.mac ? ["Freeze", "Reverse", "Duplicate", "Copy as overlay"] : ["Duplicate"]) +
                       ["Captions",
                        "Crop", "Transform", "AutoZoom", "Track", "Fill", "Reset",
                        "Adjust", "Filters", "Effects", "Mask", "Chroma Key", "Stabilize", "Motion blur", "Transition",
                        "Sound from video", "Speech", "Volume", "Remove silence"]
                       // Reverse, Freeze and Copy as overlay at the end, Disable last (Krystof 2026-12-15)
                       + (Device.mac ? [] : ["Freeze", "Reverse", "Copy as overlay"]) + ["Disable"])
    }

    /// Tools that aren't plain ToolButtons, and the ones coming next, are in their color group.
    func testGroupsOfTheOddOnes() {
        XCTAssertEqual(ToolGroup.of("Import SRT"), .text)
        XCTAssertEqual(ToolGroup.of("Export"), .text)
        XCTAssertEqual(ToolGroup.of("Add sound"), .sound)
        XCTAssertEqual(ToolGroup.of("Autotune"), .sound)   // session 29 adds it: it lands with the sounds
        XCTAssertEqual(ToolGroup.of("Disable"), .other)    // always last
        XCTAssertEqual(ToolGroup.of("Enable"), .other)
        XCTAssertEqual(ToolGroup.of("Chroma Key"), .look)   // its own tool since 1.5, next to Mask
    }

    /// Chroma Key is its own tool (Krystof 2026-12-14), not a part of Mask; Magic Mask waits for 1.6.
    func testChromaKeyOwnToolMagicMaskHidden() {
        XCTAssertEqual(QuickAction.chromaKey.title, "Chroma Key")
        XCTAssertTrue(QuickAction.chromaKey.pro)
        XCTAssertTrue(EditorMock.proTools.contains { $0.1 == "Chroma Key" })
        XCTAssertFalse(MagicMask.enabled)
    }

    /// Sound library (Bombo Library) is on in 1.5 (in 1.4 it was hidden), on the Basic / Pro screen too.
    func testSoundLibraryIsOnIn15() {
        XCTAssertTrue(SoundLibraryFeature.on)
        XCTAssertTrue(EditorMock.basicTools.contains { $0.1 == "Sound library" })
        XCTAssertTrue(EditorMock.proTools.contains { $0.1 == "Sound library" })
        XCTAssertTrue(EditorMock.basicTools.contains { $0.1 == "Add sound" })
    }
}
