import CoreGraphics
import Foundation

/// How a guide moves on: the rules without the screen, so tests can run them. The Helper feeds them what is on
/// screen now (`sees`) and what the user just tapped.
enum HelperFlow {
    /// After a done step: the hop starts at once, the next step comes this soon, and the hop goes on while the
    /// ball flies there (side by side, not one after the other). Krystof 2026-12-05: the wait felt long.
    static let cheerPause: Double = 0.15
    /// How long the next step takes to slide in.
    static let stepSlide: Double = 0.25
    /// The whole wait from the right tap to the next step's card (under half a second).
    static var cheerWait: Double { cheerPause + stepSlide }
    /// The happy eyes (^ ^) stay a little longer than the wait, while the ball still hops.
    static let happyFor: Double = 0.6
    /// A step that changes the screen (tapping a project opens the editor): the next step waits this long for
    /// the new screen before the guide says it's on another one.
    static let settle: Double = 0.8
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
    /// `steps.count` means everything is done already. `has`: the control is there at all (a tool further
    /// along the bar counts), defaults to `sees`.
    static func catchUp(_ steps: [HelperStep], from i: Int, sees: (String) -> Bool, has: ((String) -> Bool)? = nil) -> Int {
        var i = i
        while i < steps.count, has.map({ skips(steps[i], sees: sees, has: $0) }) ?? skips(steps[i], sees: sees) { i += 1 }
        return i
    }

    /// Already done (its `until` is there), an optional step with nothing to show here, or a step that only
    /// runs on a screen that isn't there (`when`).
    static func skips(_ s: HelperStep, sees: (String) -> Bool) -> Bool { skips(s, sees: sees, has: sees) }

    static func skips(_ s: HelperStep, sees: (String) -> Bool, has: (String) -> Bool) -> Bool {
        if let u = s.until, present(u, sees: sees, has: has) { return true }
        if let w = s.when, !sees(w) { return true }
        if s.optional, let a = s.anchor, !has(a) { return true }
        return false
    }

    /// What a step waits for (`until`) is there: on screen, or a tool only scrolled along the bar. A clip is
    /// still selected when the tool bar is scrolled to its end and Filters is out of view; going by the view
    /// alone sent guides back to "select a clip" over and over (Krystof, 2026-12-04).
    static func present(_ id: String, sees: (String) -> Bool, has: (String) -> Bool) -> Bool {
        sees(id) || (id.hasPrefix("tool.") && has(id))
    }

    static func present(_ id: String, sees: (String) -> Bool, has: ((String) -> Bool)?) -> Bool {
        guard let has else { return sees(id) }
        return present(id, sees: sees, has: has)
    }

    // MARK: Opening screens (the Helper may open a screen, never edit)

    /// The screen "Take me there" opens to get the user to this step, nil when it can't (or needn't).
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

    /// The guide is paused (the user is on another screen than the step's): the way back to the step's
    /// screen, nil when the Helper can't take them there.
    static func wayBack(to step: HelperStep, from here: HelperPlace) -> HelperGo? {
        let want = step.place
        guard want != .anywhere, want != here else { return nil }
        // another screen over home or the editor: close it first
        if here.isSheet { return .closeSheet }
        switch (here, want) {
        case (.editor, .home), (.editor, .settings), (.editor, .storage): return .home
        case (.home, .settings): return .settings
        case (.home, .storage): return .storage
        case (.editor, .export): return .export
        default: return nil
        }
    }

    // MARK: The lock (where touches may go while a step runs)

    /// What the app may get while a step runs: touches inside `open`, or everything when `free`.
    struct Lock: Equatable {
        var open: CGRect? = nil
        var free = false
    }

    /// Only an action step lets its control be touched (and the area to get to it, `seek`, while it's not on
    /// screen); a step to look at catches everything; a step the user does on their own lets everything
    /// through. Paused on another screen: everything is caught when the card can lead back, else the user
    /// finds the way.
    static func lock(for s: HelperStep, target: HelperTarget, paused: Bool, canLeadBack: Bool,
                     seek: CGRect? = nil, tools: CGRect? = nil) -> Lock {
        if paused { return Lock(free: !canLeadBack) }
        if s.anchor == nil { return Lock(free: true) }
        switch target {
        // the area to get to it stays open too: a timeline still gliding must not carry the control away
        // where the user can't stop it or swipe back (Krystof 2026-12-19, the round transition button)
        case .rect(let r): return Lock(open: s.waits || s.tryIt ? (s.waits ? seek.map { r.union($0) } ?? r : r) : nil)
        // an open panel covers the control: its cross or check closes it
        case .covered(let d): return Lock(open: d)
        case .offscreen where s.waits: return Lock(open: tools)
        default: return Lock(open: s.waits ? seek : nil)
        }
    }

    /// The Helper catches this touch (it never reaches the app).
    static func catches(_ p: CGPoint, _ lock: Lock) -> Bool {
        if let o = lock.open, o.insetBy(dx: -8, dy: -8).contains(p) { return false }
        return !lock.free
    }

    /// What happens on the current step now. `tapped`: the user tapped one of the step's controls.
    /// `pointable`: the step's control is on screen (when it isn't, an earlier step may have come undone).
    /// `aheadAtStart`: the next step was already done when this one began (then getting there doesn't count).
    /// `has`: the control is there at all (for `untilGone`), defaults to `sees`.
    static func check(_ steps: [HelperStep], at i: Int, sees: (String) -> Bool, tapped: Bool, pointable: Bool,
                      aheadAtStart: Bool = true, has: ((String) -> Bool)? = nil) -> Move {
        guard i < steps.count else { return .stay }
        let s = steps[i]
        if tapped && !s.tapTargets.isEmpty { return .done }
        if let u = s.until, present(u, sees: sees, has: has) { return .done }
        if let g = s.untilGone, !(has?(g) ?? sees(g)) { return .done }
        // the user got past this step another way (the control is gone, and what the next step waits for is
        // there): it counts as done
        if !pointable, !aheadAtStart, i + 1 < steps.count, let u = steps[i + 1].until,
           present(u, sees: sees, has: has) { return .done }
        // in an open panel the user is where the step wants them, whatever is missing there
        let inOpenPanel = s.anchor?.hasPrefix("panel.") == true && sees(HelperAnchor.editorPanel)
        // while a clip is being tracked the picking is over: nothing came undone (inbox 2026-12-23)
        let working = has?(HelperAnchor.editorWorking) ?? sees(HelperAnchor.editorWorking)
        if !pointable, !inOpenPanel, !working {
            // something done earlier on this same screen came undone (the clip isn't selected any more, the
            // editor closed): back to that step. Steps of other screens (Storage, closed long ago) don't count.
            // the latest such step, and the ones right before it that came undone too (left the editor: back
            // to opening a project, not only to selecting a clip)
            // what a later step closed on purpose (the panel's check, moving off a keyframe) isn't undone: the last
            // step of Transitions went back to the round button (inbox 2026-12-23)
            func closedLater(_ j: Int, _ u: String) -> Bool {
                steps[(j + 1)..<i].contains { $0.untilGone == u || ($0.untilGone == HelperAnchor.editorPanel && u.hasPrefix("panel.")) }
            }
            func undone(_ j: Int) -> Bool {
                // a swipe or pinch did the step, with or without its `until`
                guard !steps[j].optional, !steps[j].gestureAction, let u = steps[j].until, !closedLater(j, u) else { return false }
                return !present(u, sees: sees, has: has) && HelperPlace.of(u) == s.place
            }
            if var j = (0..<i).last(where: undone) {
                while j > 0, undone(j - 1) { j -= 1 }
                return .back(j)
            }
        }
        return .stay
    }

    /// An info step shows Next only while its control is really in front of the user: not while another screen
    /// or a panel covers it (the card then says "close this first", and Next would skip what it wants to show).
    static func showsNext(_ s: HelperStep, target: HelperTarget) -> Bool {
        if s.waits { return false }
        switch target {
        case .covered, .hidden: return false
        default: return true
        }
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
            case "gap": return "Select an empty place first: tap it on the timeline."
            case "adjustment": return "Select an adjustment layer first: tap it on the timeline."
            default: return "I can't see this tool right now."
            }
        }
        return "I can't see it on this screen."
    }
}
