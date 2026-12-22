import SwiftUI
import UIKit

/// The screenshot robot for Bombo (`-demo bombo:<guide id>`, `-demo bombo:panel`): walks through every step of
/// a guide, sets the screen up the way the step expects it (a clip selected, a panel open...), holds the guide
/// there and asks for a screenshot. Only in Xcode and simulator screenshot builds (`Demo.mode`).
///
/// The screenshot itself comes from outside (`.github/workflows/bombo-shots.yml`): the robot writes the shot's
/// name into `Documents/bombo-shots/want` and waits until the workflow took it and removed the file. Next to the
/// shots, `report.txt` lists each step's control, the bubble and whether the bubble covers the control.
@MainActor
enum HelperDemo {
    private static var folder: URL { Paths.docs.appendingPathComponent("bombo-shots", isDirectory: true) }
    private static var lines: [String] = []

    static func run(_ mode: String) async {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let what = mode.split(separator: ":").dropFirst().first.map(String.init) ?? "panel"
        try? await Task.sleep(for: .seconds(3))
        let helper = Helper.shared
        if what == "panel" {
            helper.open(from: HelperAnchor.homeHelp)
            try? await Task.sleep(for: .seconds(1.6))
            await shot("panel")
            helper.query = loc("Captions")
            try? await Task.sleep(for: .seconds(1))
            await shot("panel-search")
            helper.close()
            finish()
            return
        }
        guard let g = HelperGuides.all.first(where: { $0.id == what }) else { finish(); return }
        helper.open(from: HelperAnchor.homeHelp)
        try? await Task.sleep(for: .seconds(1.2))
        helper.start(g)
        if g.practice {
            try? await Task.sleep(for: .seconds(1.2))
            await shot("curtain-in")
            for _ in 0..<60 where HelperSandbox.shared.phase != .on || helper.guide == nil {
                try? await Task.sleep(for: .milliseconds(200))
            }
            try? await Task.sleep(for: .seconds(1.2))
        } else {
            try? await Task.sleep(for: .seconds(1.2))
        }
        for (i, s) in g.steps.enumerated() {
            await prepare(g, i)
            if let w = s.when, HelperAnchors.shared.rect(w) == nil { note(i, s, "skipped (when)"); continue }
            if s.optional, let a = s.anchor, HelperAnchors.shared.rect(a) == nil { note(i, s, "skipped (optional, not here)"); continue }
            // already done, like the guide itself skips it (opening a project while the editor is open)
            if let u = s.until, HelperFlow.present(u, sees: has, has: has) { note(i, s, "skipped (already done)"); continue }
            helper.demoJump(i)
            try? await Task.sleep(for: .seconds(1.7))
            report(i, s)
            await shot(String(format: "%02d", i + 1))
            if s.reward || s.inPanel {
                // Bombo aside: after Play (his line comes after a few seconds), or after a touch in the panel
                helper.demoTuck(played: s.reward)
                try? await Task.sleep(for: .seconds(s.reward ? 6 : 1.4))
                let spot = helper.tuckRect
                let video = HelperAnchors.shared.rect(HelperAnchor.editorPreview) ?? .zero
                let panel = HelperAnchors.shared.rect(HelperAnchor.editorPanel)
                // the panel may sit over the preview's own frame: only the part of the video above it counts
                let seen = panel.map { CGRect(x: video.minX, y: video.minY, width: video.width, height: max(0, $0.minY - video.minY)) } ?? video
                let cut = spot.insetBy(dx: 12, dy: 12).intersection(seen)
                note(i, s, "tucked at " + String(format: "%.0f,%.0f", spot.midX, spot.midY) + " | over video " + (cut.isNull ? "0" : String(format: "%.0f", cut.width * cut.height)))
                await shot(String(format: "%02db", i + 1))
            }
        }
        helper.close(finished: true)
        if g.practice {
            try? await Task.sleep(for: .seconds(0.8))
            await shot("curtain-out")
        }
        try? await Task.sleep(for: .seconds(4))
        finish()
    }

    // MARK: Setting the screen up for a step

    private static func has(_ id: String) -> Bool { HelperAnchors.shared.rect(id) != nil }

    private static func prepare(_ g: HelperGuide, _ i: Int) async {
        let s = g.steps[i]
        guard let a = s.anchor else { return }
        let router = HelperRouter.shared
        if a.hasPrefix("settings.") || a.hasPrefix("storage.") {
            let settings = a.hasPrefix("settings.")
            if !has(settings ? HelperAnchor.settingsDone : HelperAnchor.storageDone) {
                dismissTop()
                try? await Task.sleep(for: .seconds(0.8))
                router.go(settings ? .settings : .storage)
                try? await Task.sleep(for: .seconds(1.2))
            }
            router.reveal(a)
            try? await Task.sleep(for: .seconds(0.6))
            return
        }
        if a.hasPrefix("home.") {
            if dismissTop() { try? await Task.sleep(for: .seconds(1)) }
            return
        }
        if a.hasPrefix("export.") {
            if !has(HelperAnchor.exportStart) {
                router.go(.export)
                try? await Task.sleep(for: .seconds(1.4))
            }
            return
        }
        guard let m = HelperSandbox.shared.model else { return }
        // an editor step: the export screen goes, and an open panel closes unless the step is about it
        if has(HelperAnchor.exportStart) { dismissTop(); try? await Task.sleep(for: .seconds(0.8)) }
        let clips = m.project.clips
        // inside an open panel: the panel the steps before opened, then the state the step wants
        let inPanel = a.hasPrefix("panel.") || a == HelperAnchor.editorPanelDone
        if a == HelperAnchor.editorPanel || (inPanel && !has(a)) {
            await openPanel(g, i, m)
            if a == HelperAnchor.editorPanel { return }
        }
        if inPanel {
            stage(s, m)
            await track(s, m)
            try? await Task.sleep(for: .seconds(1.0))
            return
        }
        if has(HelperAnchor.editorPanel) {
            router.go(.closePanel)
            try? await Task.sleep(for: .seconds(0.8))
        }
        if needsLayer(g, i) { selectLayer(m) }
        switch a {
        case HelperAnchor.editorPreview where s.until == HelperAnchor.panelTrackReady:
            // the subject pick on the video (a text's own point when a text is selected)
            if m.selectedOverlayIndex != nil { m.startPinPick() } else { if !clips.isEmpty { m.selectedClipID = clips[0].id }; m.startTrackPick() }
        case HelperAnchor.editorKey:
            if !needsLayer(g, i), !clips.isEmpty, m.selectedIndex == nil { m.selectedClipID = clips[0].id }
            m.scrub(to: 0.5)
        case HelperAnchor.editorTimeline where s.untilGone == HelperAnchor.editorKeyHere:
            if !needsLayer(g, i), !clips.isEmpty, m.selectedIndex == nil { m.selectedClipID = clips[0].id }
            if !m.keyHere { m.toggleAnyKeyframe() }
        case HelperAnchor.editorPreview where s.until == HelperAnchor.editorKeyTwo:
            if !needsLayer(g, i), !clips.isEmpty, m.selectedIndex == nil { m.selectedClipID = clips[0].id }
            if !m.keyHere { m.toggleAnyKeyframe() }
            m.scrub(to: m.currentTime + 1.2)
        case HelperAnchor.editorClips where s.until == HelperAnchor.tool("Filters"):
            deselect(m)
        case HelperAnchor.editorTimeline where s.until == HelperAnchor.tool("Text"):
            if clips.count > 1 { m.selectedClipID = clips[1].id }
        case HelperAnchor.editorTrim:
            if !clips.isEmpty {
                m.selectedClipID = clips[0].id
                m.pxPerSec = 50
                m.scrub(to: max(0, m.project.clipStarts.count > 1 ? m.project.clipStarts[1] - 0.6 : 1))
            }
        case HelperAnchor.editorDelete:
            if clips.count > 1 { m.selectedClipID = clips[1].id }
        case HelperAnchor.editorCut, HelperAnchor.editorSounds:
            deselect(m)
            if a == HelperAnchor.editorCut, m.project.clipStarts.count > 1 { m.scrub(to: m.project.clipStarts[1]) }
        case HelperAnchor.editorFadeIn:
            deselect(m)
            m.scrub(to: 0.3)
        default:
            if a.hasPrefix("tool.") {
                // what the guide had the user select last (a clip, a sound, nothing), else what the tool needs
                let last = g.steps[..<i].last { [HelperAnchor.tool("Filters"), HelperAnchor.tool("Text"), HelperAnchor.tool("Fades"),
                                                 HelperAnchor.tool("Composite")].contains($0.until ?? "") }
                switch last?.until {
                case HelperAnchor.tool("Composite")?: selectLayer(m)
                case HelperAnchor.tool("Filters")?: if !clips.isEmpty { m.selectedClipID = clips[0].id }
                case HelperAnchor.tool("Text")?: deselect(m)
                case HelperAnchor.tool("Fades")?: m.selectedAudioID = m.project.audio.first?.id
                default: select(m, for: a, clips: clips)
                }
            }
        }
        if a.hasPrefix("tool.") { router.reveal(a) }
        try? await Task.sleep(for: .seconds(0.9))
    }

    /// The panel the steps before this one opened: its tool (or the round button on a cut) does it.
    private static func openPanel(_ g: HelperGuide, _ i: Int, _ m: EditorModel) async {
        let router = HelperRouter.shared
        let clips = m.project.clips
        let tool = g.steps[..<i].last(where: { $0.anchor?.hasPrefix("tool.") == true || $0.anchor == HelperAnchor.editorCut })?.anchor ?? ""
        if has(HelperAnchor.editorPanel) {
            router.go(.closePanel)
            try? await Task.sleep(for: .seconds(0.8))
        }
        switch tool {
        case HelperAnchor.editorCut: m.openTransition(cut: 0)
        case "tool.Text": m.addText()
        case "tool.Track":
            if needsLayer(g, i) {
                selectLayer(m)
                try? await Task.sleep(for: .seconds(0.5))
                router.go(.panel("overlayTrack", tool: "Track"))
            } else {
                if !clips.isEmpty { m.selectedClipID = clips[0].id }
                m.startTrackPick()
            }
        default:
            let sheets = ["tool.Speed": "speed", "tool.Captions": "captions", "tool.Filters": "filters", "tool.Effects": "fx",
                          "tool.Adjust": "adjust"]
            if let sheet = sheets[tool] {
                if tool == "tool.Captions" { deselect(m) } else if m.selectedIndex == nil { select(m, for: tool, clips: clips) }
                try? await Task.sleep(for: .seconds(0.5))
                router.go(.panel(sheet, tool: String(tool.dropFirst(5))))
            }
        }
        try? await Task.sleep(for: .seconds(1.2))
    }

    /// What a step inside a panel shows needs to be there: a transition on the cut, the right Adjust tab,
    /// a keyframe under the playhead.
    private static func stage(_ s: HelperStep, _ m: EditorModel) {
        switch s.anchor {
        case HelperAnchor.panelTransitionLength?:
            if m.project.clips.count > 1, m.project.clips[1].cut == nil { m.setCutTransition(.fade) }
        case HelperAnchor.panelTransitions? where s.tryIt:
            if m.project.clips.count > 1, m.project.clips[1].cut == nil { m.setCutTransition(.fade) }
        case HelperAnchor.panelAdjustAdvanced?:
            UserDefaults.standard.set(1, forKey: "adjustTab")
        case HelperAnchor.panelAdjustParams?, HelperAnchor.panelAdjustSlider?:
            UserDefaults.standard.set(s.text.hasPrefix("Effects") ? 2 : 0, forKey: "adjustTab")
        case HelperAnchor.panelKeyHere?:
            if !m.keyHere { m.toggleAnyKeyframe() }
        default: break
        }
    }

    /// A tracked clip or a stuck text: the robot really tracks, like the user would (a box round the bottom
    /// half, where the ball bounces), and waits for it to finish. Tells how long it took in the report.
    private static func track(_ s: HelperStep, _ m: EditorModel) async {
        guard let a = s.anchor, a == HelperAnchor.panelTrackFollow || a == HelperAnchor.panelPinFollow, !has(a) else { return }
        if !has(HelperAnchor.panelTrackStart) {
            if a == HelperAnchor.panelPinFollow { m.startPinPick() } else { m.startTrackPick() }
            try? await Task.sleep(for: .seconds(1.2))
        }
        let c = m.pickCanvas
        guard c.width > 0 else { lines.append("track: no canvas"); return }
        m.pickPhase = .adjust
        m.pickRect = CGRect(x: c.width * 0.1, y: c.height * 0.45, width: c.width * 0.8, height: c.height * 0.32)
        let start = Date()
        m.trackPicked()
        for _ in 0..<300 where !has(a) { try? await Task.sleep(for: .milliseconds(200)) }
        lines.append(String(format: "track: %@ after %.1f s", has(a) ? "done" : "NOT DONE", Date().timeIntervalSince(start)))
    }

    /// The step comes after the guide had the user select their text (Keyframes and Tracking, second part).
    private static func needsLayer(_ g: HelperGuide, _ i: Int) -> Bool {
        g.steps[..<i].contains { $0.until == HelperAnchor.tool("Composite") }
    }

    /// Selects the practice project's text (makes one when there's none yet).
    private static func selectLayer(_ m: EditorModel) {
        if let o = m.project.overlays.first {
            if m.selectedOverlayIndex == nil { m.selectOverlay(o.id) }
        } else {
            m.addText(loc("Bombo"))
        }
    }

    /// Selects what the tool needs (from the knowledge: a clip, a sound, nothing).
    private static func select(_ m: EditorModel, for tool: String, clips: [Clip]) {
        let context = HelperKnowledge.entries.first { $0.kind == "tool" && $0.anchor == tool }?.context
        switch context {
        case "clip": if !clips.isEmpty { m.selectedClipID = clips[0].id }
        case "sound": m.selectedAudioID = m.project.audio.first?.id
        case "none": deselect(m)
        default: break
        }
    }

    private static func deselect(_ m: EditorModel) {
        m.selectedClipID = nil
        m.selectedAudioID = nil
        m.selectOverlay(nil)
    }

    /// Closes the screen open over home or the editor (Settings, Storage, Export). true when there was one.
    @discardableResult
    private static func dismissTop() -> Bool {
        let w = HelperSandbox.shared.appWindow ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows).first { !($0 is HelperWindow) && $0.windowLevel == .normal && !$0.isHidden }
        guard let root = w?.rootViewController, let top = HelperScreen.top(w), top !== root else { return false }
        top.dismiss(animated: true)
        return true
    }

    // MARK: Shots and the report

    private static func note(_ i: Int, _ s: HelperStep, _ text: String) {
        lines.append(String(format: "%02d", i + 1) + " | " + (s.anchor ?? "-") + " | " + text)
    }

    private static func report(_ i: Int, _ s: HelperStep) {
        let h = Helper.shared
        let t = h.demoTarget
        let card = h.cardRect
        func f(_ r: CGRect?) -> String { r.map { String(format: "%.0f,%.0f %.0fx%.0f", $0.minX, $0.minY, $0.width, $0.height) } ?? "-" }
        var covers = "-"
        if let t, card.width > 0 {
            let cut = card.intersection(HelperBubbleLayout.keepClear(t))
            covers = cut.isNull ? "0" : String(format: "%.0f", cut.width * cut.height)
        }
        lines.append(String(format: "%02d", i + 1) + " | " + (s.anchor ?? "-") + " | target " + f(t) + " | bubble " + f(card)
                     + " | covers " + covers + " | " + String(describing: h.target).prefix(12) + " | " + h.demoLayout)
    }

    private static func shot(_ name: String) async {
        let want = folder.appendingPathComponent("want")
        try? name.write(to: want, atomically: true, encoding: .utf8)
        // the workflow takes it and removes the file (alone, nobody does: go on after a while)
        for _ in 0..<75 {
            try? await Task.sleep(for: .milliseconds(200))
            if !FileManager.default.fileExists(atPath: want.path) { break }
        }
    }

    private static func finish() {
        try? lines.joined(separator: "\n").write(to: folder.appendingPathComponent("report.txt"), atomically: true, encoding: .utf8)
        try? "done".write(to: folder.appendingPathComponent("done"), atomically: true, encoding: .utf8)
    }
}
