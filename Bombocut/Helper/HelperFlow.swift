import CoreGraphics
import Foundation

/// How a guide moves on: the rules without the screen, so tests can run them. The Helper feeds them what is on
/// screen now (`sees`) and what the user just tapped.
enum HelperFlow {
    enum Move: Equatable {
        /// Nothing new.
        case stay
        /// The user did this step: a little cheer, then the next one.
        case done
        /// The user undid an earlier step (let go of the clip, left the editor): back to that step.
        case back(Int)
    }

    /// The part of a control that's on screen, nil when it isn't (enough of it).
    static func visiblePart(of r: CGRect, on screen: CGRect, tool: Bool) -> CGRect? {
        let inside = r.intersection(screen)
        guard !inside.isNull else { return nil }
        if tool {
            // a tool scrolled mostly out of the bar: the user has to swipe to it
            return inside.width >= r.width * 0.6 && inside.height >= r.height * 0.6 ? r : nil
        }
        // big areas (the timeline, a list) only get outlined where they're on screen; small buttons (Export is
        // 28 points tall) count when most of them is
        let w = min(30, r.width * 0.6), h = min(30, r.height * 0.6)
        return inside.width >= w && inside.height >= h ? inside : nil
    }

    /// Where a guide really starts: steps the user has already done are skipped, quietly.
    /// `steps.count` means everything is done already.
    static func catchUp(_ steps: [HelperStep], from i: Int, sees: (String) -> Bool) -> Int {
        var i = i
        while i < steps.count, skips(steps[i], sees: sees) { i += 1 }
        return i
    }

    /// Already done (its `until` is there), or an optional step with nothing to show here.
    static func skips(_ s: HelperStep, sees: (String) -> Bool) -> Bool {
        if let u = s.until, sees(u) { return true }
        if s.optional, let a = s.anchor, !sees(a) { return true }
        return false
    }

    // MARK: Opening screens (the Helper may open a screen, never edit)

    /// The screen the Helper can open to get the user to this step, nil when it can't (or needn't).
    /// From the editor, home-screen things go home first (the arrow at the top left); the step's own screen
    /// (Settings, Export, a panel) opens from where it lives.
    static func way(for step: HelperStep, on screen: Screen) -> HelperGo? {
        let a = step.anchor ?? ""
        guard !screen.keyboard, !screen.underAnotherScreen else { return nil }
        let homeThing = a.hasPrefix("home.") || (step.go?.fromHome ?? false)
        if homeThing && screen.editor { return .home }
        guard let g = step.go else { return nil }
        return g.fromHome == !screen.editor ? g : nil
    }

    /// The Helper opens the step's screen by itself: once per step, after the ball has shown the button for a
    /// moment (so the user learns where it is), only when the button is right there and nothing is in the way.
    static let goAfter: TimeInterval = 2.0

    static func opensNow(_ step: HelperStep, on screen: Screen, pointing: Bool, waited: TimeInterval, already: Bool) -> Bool {
        guard let g = step.go, !already, pointing, waited >= goAfter else { return false }
        return way(for: step, on: screen) == g
    }

    /// What happens on the current step now. `tapped`: the user tapped one of the step's controls.
    /// `pointable`: the step's control is on screen (when it isn't, an earlier step may have come undone).
    /// `aheadAtStart`: the next step was already done when this one began (then getting there doesn't count).
    static func check(_ steps: [HelperStep], at i: Int, sees: (String) -> Bool, tapped: Bool, pointable: Bool,
                      aheadAtStart: Bool = true) -> Move {
        guard i < steps.count else { return .stay }
        let s = steps[i]
        if tapped && !s.tapTargets.isEmpty { return .done }
        if let u = s.until, sees(u) { return .done }
        // the user got past this step another way (the control is gone, and what the next step waits for is
        // there): it counts as done
        if !pointable, !aheadAtStart, i + 1 < steps.count, let u = steps[i + 1].until, sees(u) { return .done }
        if !pointable {
            for j in 0..<i {
                if let u = steps[j].until, !sees(u) { return .back(j) }
            }
        }
        return .stay
    }

    /// The line under the step when its control can't be pointed at: what to do to get there, never a guess.
    struct Screen {
        /// The editor is open (its timeline is there).
        var editor = false
        /// The keyboard is up (the user is typing something).
        var keyboard = false
        /// Advanced mode is on.
        var pro = true
        /// The control is there, but another screen (a sheet, a picker) is on top of it.
        var underAnotherScreen = false
    }

    static func missingNote(for step: HelperStep, on screen: Screen) -> String {
        if screen.keyboard { return "Finish typing first, I'll wait right here." }
        if screen.underAnotherScreen { return "Close this screen first, then I'll carry on." }
        let a = step.anchor ?? ""
        if (a.hasPrefix("home.") || a.hasPrefix("settings.") || a.hasPrefix("storage.")) && screen.editor {
            return "That's on the home screen: tap the arrow at the top left to get back to your projects."
        }
        if (a.hasPrefix("editor.") || a.hasPrefix("tool.") || a.hasPrefix("export.")) && !screen.editor {
            return "That's in the editor: open a project first."
        }
        if let m = step.missing { return m }
        if a.hasPrefix("tool.") {
            let entry = HelperKnowledge.entries.first { $0.kind == "tool" && $0.anchor == a }
            if entry?.pro == true && !screen.pro {
                return "This tool only shows in Advanced mode (Settings)."
            }
            switch entry?.context {
            case "clip": return "Select a clip first: tap it on the timeline."
            case "none": return "Tap an empty spot on the timeline first, so nothing is selected."
            case "layer": return "Select a text, picture or video first: tap it above your clips."
            case "captions": return "Select the captions first: tap them on the timeline."
            case "sound": return "Select a sound first: tap it on the timeline."
            case "stack": return "Select a Stack first: tap it on the timeline."
            case "adjustment": return "Select an adjustment layer first: tap it on the timeline."
            default: return "I can't see this tool right now."
            }
        }
        return "I can't see it on this screen."
    }
}
