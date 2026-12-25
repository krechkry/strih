import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass

/// The Helper: the help button opens it, it walks the user through a task step by step and points at the
/// real controls with a little lime ball. It only shows, it never taps for the user.
/// Lives in its own see-through window above the app, so it works over the editor and its panels too.
@MainActor
final class Helper: ObservableObject {
    static let shared = Helper()

    /// The list of guides with the search field.
    @Published private(set) var panelOpen = false
    @Published private(set) var guide: HelperGuide?
    @Published private(set) var stepIndex = 0
    /// Where the current step points (nil: nothing to point at on this screen), refreshed a few times a second.
    @Published private(set) var target: HelperTarget = .none
    /// The overlay is on screen (stays a moment after closing, while the ball flies off).
    @Published private(set) var shown = false
    @Published var query = ""
    /// Questions asked in own words and their answers, oldest first (cleared when the Helper closes).
    @Published private(set) var answers: [HelperAnswer] = []
    /// How questions get answered on this iPhone, checked each time the Helper opens.
    @Published private(set) var brain: HelperBrain = .search

    /// Screen rects that take touches while a guide runs (the step card). Everything else goes to the app.
    var cardRect: CGRect = .zero
    /// The list card while the panel is open.
    var panelRect: CGRect = .zero
    /// Bombo's seat in the list's header (the ball sits there, bouncing, while the list is open).
    var panelSeat: CGPoint?
    /// Where the ball came from and goes back to (the help button that opened it).
    var home: CGPoint?
    /// Goes up each time the Helper comes on screen, so the ball knows to start again from the button.
    private(set) var appearance = 0

    /// The user just did the step: the ball does a little happy hop, then the guide moves on by itself.
    @Published private(set) var cheering = false
    /// When the hop started.
    private(set) var cheerStart = Date.distantPast
    /// A tap the Helper didn't let through (not what it shows): the ball shakes its head.
    private(set) var nudgedAt = Date.distantPast
    /// Top of the keyboard while it's up (window points): the card stays above it.
    @Published private(set) var keyboardTop: CGFloat?
    /// A system screen is on top (an alert, the system Photos picker, Files, sharing): the Helper steps aside.
    @Published private(set) var systemUp = false
    /// The user is on another screen than the step's (the step's card never shows there).
    @Published private(set) var offScreen = false
    /// Which screen the user is on now.
    @Published private(set) var place: HelperPlace = .home
    /// The open panel closes with a cross, not a check (`PanelEnd.close`): the bubble says which one to tap.
    @Published private(set) var panelCross = false
    /// Bombo stepped aside: no bubble, no dimming, he floats out of the video's way. After Play the user watches
    /// what they made, as often as they like; in a panel the user picks and tries things with the video in view
    /// (Krystof 2026-12-18: Play is the reward, the bubble must not cover the player). A tap on him brings the
    /// bubble back.
    @Published private(set) var tucked = false
    /// When he stepped aside (after Play his "tap me when you're done" line comes now and then).
    private(set) var tuckedAt = Date.distantPast
    /// The user played the video on a Play step: its bubble now has Next (playing doesn't move on by itself).
    @Published private(set) var played = false
    /// Where Bombo floats while tucked (window points): a tap there brings the bubble back.
    var tuckRect: CGRect = .zero
    /// After Play, with Bombo aside: the whole editor is the user's (scrub the timeline, play again, look
    /// around) until they tap him (Krystof 2026-12-19: the timeline was locked, only Play and Bombo worked).
    var roaming: Bool { tucked && played }

    /// The guide waits on another screen (not while cheering, when the screen changes by the step itself).
    var paused: Bool { offScreen && !cheering }

    /// Where touches may go to the app while a guide runs (the control of an action step); nil: nowhere.
    private var allowedRect: CGRect?
    /// Everything goes to the app (a step the user does on their own, a pause the Helper can't lead back from).
    private var free = false
    /// When the Helper last asked a list to scroll to the step's control.
    private var revealedAt = Date.distantPast
    /// Taps here do the current step.
    private var tapRects: [CGRect] = []
    /// Since when the step's `redo` control has been back on screen.
    private var redoSince: Date?
    /// The next step was already done when this one began (`HelperFlow.check`).
    private var aheadAtStart = true
    /// Since when an earlier step has looked undone (`HelperFlow.check` said back).
    private var undoneSince: Date?
    /// When the current step began.
    private(set) var stepStart = Date()
    /// The user already did the step's swipe, pinch or hold: the ball stops acting it out.
    private(set) var gestured = false
    private var cheerTask: Task<Void, Never>?
    private var tapWatchers: [(window: UIWindow, recognizers: [UIGestureRecognizer])] = []
    private let tapWatcher = HelperTapWatcher()

    private var window: HelperWindow?
    private var poll: Task<Void, Never>?
    private var hide: Task<Void, Never>?

    var active: Bool { panelOpen || guide != nil }

    init() {
        let nc = NotificationCenter.default
        nc.addObserver(forName: UIResponder.keyboardWillChangeFrameNotification, object: nil, queue: .main) { n in
            let end = (n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue
            MainActor.assumeIsolated { Helper.shared.keyboardMoved(end) }
        }
        nc.addObserver(forName: UIResponder.keyboardWillHideNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated { Helper.shared.keyboardMoved(nil) }
        }
    }

    private func keyboardMoved(_ end: CGRect?) {
        let screen = window?.bounds ?? UIScreen.main.bounds
        let top = end.flatMap { $0.minY < screen.height - 1 && $0.height > 0 ? $0.minY : nil }
        if top != keyboardTop { withAnimation(.snappy(duration: 0.3)) { keyboardTop = top } }
    }
    var step: HelperStep? { guide.flatMap { stepIndex < $0.steps.count ? $0.steps[stepIndex] : nil } }

    // MARK: Opening and closing

    func open(from anchor: String? = nil) {
        home = anchor.flatMap { HelperAnchors.shared.rect($0) }.map { CGPoint(x: $0.midX, y: $0.midY) }
        show()
        guide = nil
        brain = HelperAsk.brain
        HelperAsk.prewarm()
        Task { await HelperVoice.shared.check() }
        withAnimation(.snappy(duration: 0.35)) { panelOpen = true }
    }

    /// The question in the field, answered in own words (Apple Intelligence) or with the ready-made answer.
    /// Older iPhones only search what's typed; a question asked out loud still gets the ready-made answer, so
    /// there is something to read back. The answer is read out loud when that's on.
    func ask(spoken: Bool = false) {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty, brain != .search || spoken, !thinking else { return }
        query = ""
        if brain != .model {
            let a = HelperAsk.prepared(q)
            withAnimation(.snappy(duration: 0.3)) { remember(a) }
            HelperVoice.shared.say(a)
            return
        }
        let pending = HelperAnswer(question: q, thinking: true)
        withAnimation(.snappy(duration: 0.3)) { remember(pending) }
        Task { [weak self] in
            let a = await HelperAsk.answer(q)
            guard let self, let i = self.answers.firstIndex(where: { $0.id == pending.id }) else { return }
            withAnimation(.snappy(duration: 0.3)) { self.answers[i] = a }
            if self.panelOpen { HelperVoice.shared.say(a) }
        }
    }

    /// The mic button: listens, the words show in the field as they come, and after a pause the question goes
    /// the same way as a typed one. Tapped while listening: sends what was heard.
    func listen() {
        let voice = HelperVoice.shared
        if voice.listening || voice.preparing {
            voice.stopListening(send: true)
            return
        }
        guard !thinking else { return }
        endEditing()
        voice.listen(heard: { [weak self] text in
            self?.query = text
        }, done: { [weak self] text in
            guard let self, self.panelOpen else { return }
            self.query = text
            self.ask(spoken: true)
        })
    }

    var thinking: Bool { answers.contains { $0.thinking } }

    private func remember(_ a: HelperAnswer) {
        answers.append(a)
        if answers.count > 6 { answers.removeFirst(answers.count - 6) }
    }

    /// Starts a guide. A hands-on one (`HelperGuide.practice`) runs in Bombo's practice project, so it never
    /// gets stuck on what the user's project lacks; `practice: false` keeps it in the user's own project
    /// ("Show me" from a question or the help, which only shows where something is).
    func start(_ g: HelperGuide, practice: Bool = true) {
        HelperVoice.shared.quiet()
        show()
        query = ""
        endEditing()
        cheerTask?.cancel()
        cheering = false
        let sandbox = HelperSandbox.shared
        if g.practice && practice && sandbox.phase != .on {
            // the list goes, a lime curtain grows out of Bombo, and the guide begins in the practice project
            let from = panelOpen ? (panelSeat ?? home) : home
            guide = nil
            withAnimation(.snappy(duration: 0.3)) { panelOpen = false }
            sandbox.enter(from: from) { [weak self] in self?.begin(g) }
            return
        }
        if !(g.practice && practice) && sandbox.active {
            // a guide for the user's own project: out of the practice first
            guide = nil
            withAnimation(.snappy(duration: 0.3)) { panelOpen = false }
            sandbox.leave()
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(1.4))
                self?.begin(g)
            }
            return
        }
        begin(g)
    }

    private func begin(_ g: HelperGuide) {
        show()
        cheerTask?.cancel()
        cheering = false
        guide = g
        stepIndex = 0
        demoHold = false
        HelperLock.shared.on = true
        withAnimation(.snappy(duration: 0.35)) { panelOpen = false }
        watchTaps()
        enter(0)
    }

    /// Next on the card (steps the user only looks at).
    func next() {
        guard guide != nil, !cheering else { return }
        enter(stepIndex + 1)
    }

    func back() {
        guard let j = backIndex, !cheering else { return }
        stepIndex = j
        began()
        refresh()
    }

    /// Back goes to the step before when it's one to look at on this same screen (an action can't be undone
    /// by going back, and the card never leads to another screen).
    var backIndex: Int? {
        guard let g = guide, let s = step else { return nil }
        var j = stepIndex - 1
        while j >= 0, HelperFlow.skips(g.steps[j], sees: sees, has: has) { j -= 1 }
        guard j >= 0, !g.steps[j].waits, g.steps[j].place == s.place else { return nil }
        return j
    }

    /// Goes to step `i`, quietly past the ones the user has already done; past the end the guide is finished.
    private func enter(_ i: Int) {
        guard let g = guide else { return }
        let j = HelperFlow.catchUp(g.steps, from: i, sees: sees, has: has)
        if j >= g.steps.count { close(finished: true); return }
        stepIndex = j
        began()
        refresh()
    }

    /// A step begins: remember what's already done after it.
    private func began() {
        gestureDone = nil
        redoSince = nil
        undoneSince = nil
        stepStart = Date()
        gestured = false
        played = false
        if tucked { withAnimation(.snappy(duration: 0.3)) { tucked = false } }
        guard let g = guide, stepIndex + 1 < g.steps.count, let u = g.steps[stepIndex + 1].until else {
            aheadAtStart = true
            return
        }
        aheadAtStart = HelperFlow.present(u, sees: sees, has: has)
    }

    /// The user did the step: the ball hops for joy and the guide moves on right away, the hop goes on while
    /// the ball flies to the next step (`HelperFlow.cheerWait`, under half a second, Reduce Motion too).
    private func complete() {
        guard let g = guide, !cheering else { return }
        cheerStart = Date()
        cheering = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let from = stepIndex
        cheerTask?.cancel()
        cheerTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(HelperFlow.cheerPause))
            guard let self, !Task.isCancelled, self.guide?.id == g.id, self.stepIndex == from else { return }
            self.cheering = false
            self.settleUntil = Date().addingTimeInterval(HelperFlow.settle)
            withAnimation(.snappy(duration: HelperFlow.stepSlide)) { self.enter(from + 1) }
        }
    }

    /// Right after a done step the screen may still be changing (the editor sliding in): until then the guide
    /// doesn't call the new step "on another screen".
    private var settleUntil = Date.distantPast
    private var settling: Bool { Date() < settleUntil }

    /// A tap somewhere in the app (seen, never taken): when it's on what the step asks for, the step is done.
    func tapped(at p: CGPoint) {
        guard guide != nil, !cheering, !systemUp, let s = step else { return }
        if tapRects.contains(where: { $0.insetBy(dx: -6, dy: -6).contains(p) }) {
            // Play is the reward: Bombo steps aside and lets the user watch, the guide waits for a tap on him
            if s.reward {
                played = true
                tuck()
                return
            }
            complete()
            return
        }
        worked(at: p)
    }

    /// The user works in the panel the step shows (picks a filter, drags a slider): Bombo steps aside so the
    /// video stays in view. The step still moves on the usual way when it's done.
    private func worked(at p: CGPoint) {
        guard !tucked, let s = step, s.inPanel, let open = allowedRect, open.insetBy(dx: -8, dy: -8).contains(p),
              visibleRect(HelperAnchor.editorPanel) != nil else { return }
        tuck()
    }

    private func tuck() {
        tuckedAt = Date()
        withAnimation(.snappy(duration: 0.35)) { tucked = true }
    }

    /// A tap on Bombo while he's aside: the bubble comes back (after Play, with Next).
    func untuck() {
        guard tucked else { return }
        withAnimation(.snappy(duration: 0.35)) { tucked = false }
    }

    /// A swipe, pinch or hold in the app (seen, never taken): on what the ball shows, it stops acting it out.
    /// When that gesture is what the step asks for, the step is done.
    func gestured(_ g: HelperGesture, at p: CGPoint) {
        if guide != nil, !cheering { worked(at: p) }
        // on the control itself (the lock may open more: the timeline around a clip's edge)
        var on = allowedRect
        if case .rect(let r) = target { on = r }
        guard guide != nil, !gestured, !cheering, let s = step, let on,
              on.insetBy(dx: -8, dy: -8).contains(p) else { return }
        var off = false
        if case .offscreen = target { off = true }
        guard HelperMime.gesture(for: s, offscreen: off, done: false) == g else { return }
        gestured = true
        if !off, s.gestureAction, case .rect = target {
            // done once the fingers come off the screen, not mid-gesture
            if tapWatcher.touching { gestureDone = stepIndex } else { complete() }
        }
    }

    /// The step whose gesture the user did, done once they let go.
    private var gestureDone: Int?

    /// The last finger came off the screen: a gesture step done meanwhile moves on now, and the screen is
    /// checked again right away (what the drag made counts now).
    func released() {
        guard guide != nil, !cheering else { gestureDone = nil; return }
        if let i = gestureDone {
            gestureDone = nil
            if i == stepIndex { complete(); return }
        }
        refresh()
    }

    /// `finished`: the guide got to its end (the practice says well done on the way out).
    func close(finished: Bool = false) {
        let practising = HelperSandbox.shared.active
        if practising { HelperSandbox.shared.leave(done: finished) }
        demoHold = false
        HelperVoice.shared.quiet()
        endEditing()
        cheerTask?.cancel()
        cheering = false
        stopWatchingTaps()
        allowedRect = nil
        free = false
        tapRects = []
        HelperLock.shared.on = false
        offScreen = false
        withAnimation(.snappy(duration: 0.3)) {
            panelOpen = false
            guide = nil
            target = .none
        }
        query = ""
        answers = []
        hide?.cancel()
        hide = Task { [weak self] in
            // the ball flies home and fades first (the practice's curtain goes first)
            try? await Task.sleep(for: .milliseconds(practising ? (Demo.mode == nil ? 2300 : 4800) : 700))
            guard let self, !Task.isCancelled, !self.active else { return }
            self.shown = false
            self.poll?.cancel()
            self.window?.isHidden = true
            self.giveBackKeyboard()
        }
    }

    // MARK: Touches

    /// The overlay window takes a touch on its own cards. While a guide runs, only the control of an action step
    /// goes through to the app; every other touch is caught (taps, swipes, the swipe back, pulling a screen
    /// down), so nothing can change the screen under the guide. A step the user does on their own (picking
    /// clips) lets everything through, and so does a pause the Helper can't lead back from.
    func takesTouch(at p: CGPoint, touch: Bool) -> Bool {
        if panelOpen { return true }
        // the curtain in or out of the practice project: nothing gets through
        let practice = HelperSandbox.shared.phase
        if practice == .entering || practice == .leaving { return true }
        guard guide != nil, !systemUp else { return false }
        // tucked, there's no bubble (its old rect must not catch the panel under it), only Bombo to tap
        if tucked { if tuckRect.insetBy(dx: -10, dy: -10).contains(p) { return true } }
        else if cardRect.insetBy(dx: -6, dy: -6).contains(p) { return true }
        // cheering, or waiting for the screen the step just opened: nothing gets through, no head shake
        if cheering || (settling && allowedRect == nil && !free) { return true }
        guard HelperFlow.catches(p, HelperFlow.Lock(open: allowedRect, free: free)) else { return false }
        if touch, Date().timeIntervalSince(nudgedAt) > 0.5 {
            nudgedAt = Date()
            UIImpactFeedbackGenerator(style: .soft).impactOccurred()
        }
        return true
    }

    /// Watches taps in the app's windows, without taking them (the step is done when its control is tapped).
    private func watchTaps() {
        guard let scene else { return }
        for w in scene.windows where !(w is HelperWindow) && !tapWatchers.contains(where: { $0.window === w }) {
            let hold = UILongPressGestureRecognizer(target: tapWatcher, action: #selector(HelperTapWatcher.hold(_:)))
            hold.minimumPressDuration = 0.45
            let all: [UIGestureRecognizer] = [
                UITapGestureRecognizer(target: tapWatcher, action: #selector(HelperTapWatcher.tap(_:))),
                UIPanGestureRecognizer(target: tapWatcher, action: #selector(HelperTapWatcher.pan(_:))),
                UIPinchGestureRecognizer(target: tapWatcher, action: #selector(HelperTapWatcher.pinch(_:))),
                hold,
                HelperFingers(),
            ]
            for g in all {
                g.cancelsTouchesInView = false
                g.delaysTouchesBegan = false
                g.delaysTouchesEnded = false
                g.delegate = tapWatcher
                w.addGestureRecognizer(g)
            }
            tapWatchers.append((w, all))
        }
    }

    private func stopWatchingTaps() {
        for t in tapWatchers { t.recognizers.forEach(t.window.removeGestureRecognizer) }
        tapWatchers = []
    }

    // MARK: Following the screen

    /// The anchor's rect when it's on screen (at least mostly; tools scrolled out of the bar don't count).
    func visibleRect(_ id: String) -> CGRect? {
        guard var r = HelperAnchors.shared.rect(id), r.width > 1, r.height > 1 else { return nil }
        // clips and sounds scrolled under the add column on the left: outline only the part you see
        if id == HelperAnchor.editorClips || id == HelperAnchor.editorSounds,
           let add = HelperAnchors.shared.rect(HelperAnchor.editorAdd), r.minX < add.maxX, r.maxX > add.maxX + 40 {
            r = CGRect(x: add.maxX, y: r.minY, width: r.maxX - add.maxX, height: r.height)
        }
        // a control inside a panel that's scrolled out of the panel (under the video) isn't in view: the panel
        // scrolls to it (the keyframe bar floats above the panel, it's no part of it)
        if id.hasPrefix("panel."), id != HelperAnchor.panelKeys, id != HelperAnchor.panelKeyHere,
           let panel = HelperAnchors.shared.rect(HelperAnchor.editorPanel) {
            let inside = r.intersection(panel)
            guard !inside.isNull, inside.height >= min(20, r.height * 0.6) else { return nil }
            r = inside
        }
        let tool = id.hasPrefix("tool.")
        // a tool under the red bin at the bar's right end isn't really in view (the bar scrolls it out)
        if tool, let bin = HelperAnchors.shared.rect(HelperAnchor.editorDelete) {
            let under = r.intersection(bin)
            if !under.isNull, under.width * under.height > r.width * r.height * 0.3 { return nil }
        }
        // nor is one that went under Split, which stays on the bar's left end
        if tool, id != HelperAnchor.tool("Split"), let split = HelperAnchors.shared.rect(HelperAnchor.tool("Split")) {
            let under = r.intersection(split)
            if !under.isNull, under.width * under.height > r.width * r.height * 0.3 { return nil }
        }
        return HelperFlow.visiblePart(of: r, on: window?.bounds ?? UIScreen.main.bounds, tool: tool)
    }

    /// On screen now (for `until`: what the user did shows, even under a panel).
    private func sees(_ id: String) -> Bool { visibleRect(id) != nil }

    /// There at all, maybe scrolled out of view (a tool further along the bar, a row further down Settings).
    private func has(_ id: String) -> Bool { HelperAnchors.shared.rect(id) != nil }

    /// Which screen the user is on: home, the editor, or one of the screens over them.
    private func placeNow() -> HelperPlace {
        let w = appWindow
        if HelperScreen.mainOnTop(w) { return has(HelperAnchor.editorTimeline) ? .editor : .home }
        if HelperScreen.sheetOnTop(w) {
            if has(HelperAnchor.settingsDone) { return .settings }
            if has(HelperAnchor.storageDone) { return .storage }
            if has(HelperAnchor.exportStart) { return .export }
        }
        return .other
    }

    /// Where the step's control is for the user: on top, under an editor panel, under another screen, or not here.
    private func pointing(_ s: HelperStep) -> HelperTarget {
        guard let a = s.anchor else { return .none }
        let panel = visibleRect(HelperAnchor.editorPanel)
        let raw = HelperAnchors.shared.rect(a)
        let sheet = HelperAnchor.onSheet(a)
        if !sheet, let panel, let raw, a != HelperAnchor.editorPanelDone, a != HelperAnchor.editorPanel,
           !a.hasPrefix("panel."), a.hasPrefix("tool.") || raw.maxY > panel.minY + 4 {
            // an open panel covers the tools and the timeline: first close it (its cross or check)
            if let d = visibleRect(HelperAnchor.editorPanelDone) { return .covered(d) }
            return .hidden
        }
        guard let r = visibleRect(a) else {
            return a.hasPrefix("tool.") && raw != nil ? .offscreen : .missing
        }
        if sheet { return HelperScreen.sheetOnTop(appWindow) ? .rect(r) : .hidden }
        return HelperScreen.mainOnTop(appWindow) ? .rect(r) : .hidden
    }

    /// Follows the screen a few times a second: what the step shows, whether the user did it, or undid an
    /// earlier step, and whether the user is still on the step's screen.
    private func refresh() {
        guard let g = guide, stepIndex < g.steps.count else {
            if target != .none { target = .none }
            allowedRect = nil; tapRects = []; free = false
            return
        }
        // a system screen on top, or clips coming in: the Helper steps aside and waits
        let up = HelperScreen.systemOnTop(appWindow) || sees(HelperAnchor.homeBusy)
        if up != systemUp { withAnimation(.snappy(duration: 0.3)) { systemUp = up } }
        let here = placeNow()
        if here != place { place = here }
        let cross = has(HelperAnchor.editorPanelCross)
        if cross != panelCross { panelCross = cross }
        if cheering {
            // the step itself may change the screen (tapping a project opens the editor): its card goes
            let off = g.steps[stepIndex].place != .anywhere && g.steps[stepIndex].place != here
            if off != offScreen { withAnimation(.snappy(duration: 0.25)) { offScreen = off } }
            return
        }
        watchTaps()   // a window that came later (rare) gets watched too

        var s = g.steps[stepIndex]
        var new = pointing(s)
        let pointable: Bool
        switch new {
        case .rect, .covered, .none: pointable = true
        default: pointable = false
        }
        switch demoHold || roaming ? .stay : HelperFlow.check(g.steps, at: stepIndex, sees: sees, tapped: false, pointable: pointable,
                                                   aheadAtStart: aheadAtStart, has: has) {
        case .done:
            // a drag or pinch on the video makes what the step waits for while the fingers are still down:
            // the next step comes once the user lets go (Krystof 2026-12-19: Bombo jumped on mid-drag)
            if tapWatcher.touching { break }
            complete()
            return
        case .back(let j):
            // only when it stays undone for a moment: a tool bar redrawing, a drag in progress or a panel
            // sliding away must not throw the guide back (and then forward, round and round)
            let since = undoneSince ?? Date()
            undoneSince = since
            if Date().timeIntervalSince(since) > 1.5 {
                undoneSince = nil
                stepIndex = j
                began()
                s = g.steps[j]
                new = pointing(s)
            }
        case .stay:
            undoneSince = nil
        }
        // the user cancelled what the step before started (closed the picker): back to it after a moment
        if !demoHold, !roaming, let r = s.redo, stepIndex > 0, !up, keyboardTop == nil, visibleRect(r) != nil, HelperScreen.mainOnTop(appWindow) {
            if let since = redoSince {
                if Date().timeIntervalSince(since) > 1.2 {
                    stepIndex -= 1
                    began()
                    refresh()
                    return
                }
            } else {
                redoSince = Date()
            }
        } else {
            redoSince = nil
        }

        // the step belongs to another screen: the guide pauses (no card of another screen, ever)
        let off = s.place != .anywhere && s.place != here
        // the step itself is still changing the screen: wait for it a moment, no "another screen" bubble
        if off, !offScreen, settling {
            if target != .none { target = .none }
            allowedRect = nil; free = false; tapRects = []
            return
        }
        if off != offScreen { withAnimation(.snappy(duration: 0.3)) { offScreen = off } }
        if off {
            // the card leads back when it can; when it can't, the user finds the way and the guide goes on there
            let lock = HelperFlow.lock(for: s, target: .none, paused: true, canLeadBack: HelperFlow.wayBack(to: s, from: here) != nil)
            allowedRect = lock.open
            free = lock.free
            tapRects = []
            if target != .none { withAnimation(.snappy(duration: 0.35)) { target = .none } }
            return
        }

        // a control further along the bar or down the list (or scrolled out of a panel): it scrolls to it
        if let a = s.anchor, has(a) {
            switch new {
            case .missing, .offscreen:
                if Date().timeIntervalSince(revealedAt) > 0.8 {
                    revealedAt = Date()
                    HelperRouter.shared.reveal(a)
                }
            default: break
            }
        }

        let lock = HelperFlow.lock(for: s, target: new, paused: false, canLeadBack: false,
                                   seek: s.seek.flatMap(visibleRect), tools: visibleRect(HelperAnchor.editorTools))
        allowedRect = lock.open
        free = lock.free || roaming
        if case .rect(let r) = new {
            tapRects = s.tapTargets.compactMap { $0 == s.anchor ? r : visibleRect($0) }
        } else {
            tapRects = []
        }
        if !new.same(as: target) { withAnimation(.snappy(duration: 0.35)) { target = new } }
    }

    /// The robot: Bombo aside as after Play (`played`) or after a touch in the panel.
    func demoTuck(played p: Bool) {
        played = p
        tuck()
    }

    /// What the rules need to know about the screen now.
    private func screenNow(underAnotherScreen: Bool = false) -> HelperFlow.Screen {
        HelperFlow.Screen(editor: HelperAnchors.shared.rect(HelperAnchor.editorTimeline) != nil,
                          keyboard: keyboardTop != nil,
                          pro: UIMode.isPro,
                          underAnotherScreen: underAnotherScreen)
    }

    /// "Take me there" on the card: the screen the Helper can open when the step's control isn't here, or the
    /// way back to the step's screen while the guide is paused.
    func way(for s: HelperStep) -> HelperGo? {
        if offScreen { return HelperFlow.wayBack(to: s, from: place) }
        switch target {
        case .missing, .offscreen: return HelperFlow.way(for: s, on: screenNow())
        default: return nil
        }
    }

    func takeThere() {
        guard let s = step, let g = way(for: s), !cheering else { return }
        if g == .closeSheet {
            // like the screen's own Done: the screen on top closes
            HelperScreen.top(appWindow)?.dismiss(animated: true)
            return
        }
        HelperRouter.shared.go(g)
    }

    // MARK: The screenshot robot (`HelperDemo`, Xcode and simulator screenshot builds only)

    /// The robot holds the guide on the step it shows (no moving on, no going back).
    private(set) var demoHold = false
    /// The last bubble layout and what went into it (only written for the robot).
    var demoLayout = ""

    /// Shows step `i` as it is, whatever the screen says (the robot set the screen up for it).
    func demoJump(_ i: Int) {
        guard let g = guide, i < g.steps.count else { return }
        cheerTask?.cancel()
        cheering = false
        demoHold = true
        stepIndex = i
        began()
        refresh()
    }

    /// The anchor and the bubble on screen now, for the robot's report.
    var demoTarget: CGRect? {
        switch target {
        case .rect(let r), .covered(let r): return r
        default: return nil
        }
    }

    // MARK: The first time

    /// The first time the app opens (and once after the update that brought the Helper, for everyone), the
    /// home screen tour starts by itself. Waits until nothing is open over home (a sheet).
    func welcomeIfDue() async {
        guard HelperWelcome.due, Demo.mode == nil else { return }
        try? await Task.sleep(for: .seconds(1.2))
        for _ in 0..<240 {
            guard HelperWelcome.due, !Task.isCancelled else { return }
            if !active, appClear, HelperAnchors.shared.rect(HelperAnchor.homeNew) != nil,
               HelperAnchors.shared.rect(HelperAnchor.homeBusy) == nil,
               let g = HelperGuides.all.first(where: { $0.id == HelperWelcome.guide }) {
                HelperWelcome.done()
                home = HelperAnchors.shared.rect(HelperAnchor.homeHelp).map { CGPoint(x: $0.midX, y: $0.midY) }
                start(g)
                return
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }

    /// Nothing is open over the app's main screen, and no system screen either.
    private var appClear: Bool { HelperScreen.mainOnTop(appWindow) && keyboardTop == nil }

    /// The step as the bubble says it. Closing a panel goes by the button that panel shows right now: the captions
    /// panel has a cross again once the user taps Generate again.
    func text(for s: HelperStep) -> String { crosses(s) ? loc("Tap the cross to close the panel.") : s.display }
    func icon(for s: HelperStep) -> String { crosses(s) ? PanelEnd.close.icon : s.icon }
    private func crosses(_ s: HelperStep) -> Bool { panelCross && s.anchor == HelperAnchor.editorPanelDone }

    /// The line under the step when the ball can't point at its control.
    func note(for s: HelperStep) -> String? {
        switch target {
        case .offscreen:
            return loc("It's further along the tools: swipe them to find it.")
        case .covered:
            return loc(panelCross ? "First close this panel: tap the cross." : "First close this panel: tap the check.")
        case .hidden, .missing:
            // it's being tracked: no card asking to open a panel that comes back by itself
            if has(HelperAnchor.editorWorking) { return nil }
            // only scrolled out of view: the list is on its way to it
            if let a = s.anchor, has(a), ["tool.", "settings.", "storage."].contains(where: { a.hasPrefix($0) }),
               !HelperAnchor.onSheet(a) || HelperScreen.sheetOnTop(appWindow) { return nil }
            return loc(HelperFlow.missingNote(for: s, on: screenNow(underAnotherScreen: target == .hidden)))
        default:
            return nil
        }
    }

    /// The app's own window (not the Helper's, not the keyboard's); Bombo's practice editor while it's up.
    private var appWindow: UIWindow? {
        if let w = HelperSandbox.shared.appWindow { return w }
        guard let scene else { return nil }
        let app = scene.windows.filter { !($0 is HelperWindow) && !$0.isHidden && $0.windowLevel == .normal }
        return app.first { $0.isKeyWindow } ?? app.first
    }

    // MARK: The window

    private func show() {
        hide?.cancel()
        attach()
        window?.isHidden = false
        if !shown { appearance += 1 }
        shown = true
        if poll == nil || poll?.isCancelled == true {
            poll = Task { [weak self] in
                while !Task.isCancelled {
                    try? await Task.sleep(for: .milliseconds(150))
                    self?.refresh()
                }
            }
        }
    }

    private var scene: UIWindowScene? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
    }

    private func attach() {
        guard let scene else { return }
        if let w = window, w.windowScene === scene { return }
        let w = HelperWindow(windowScene: scene)
        w.windowLevel = .normal + 1
        w.backgroundColor = .clear
        let host = HelperHost(rootView: AnyView(HelperOverlay(helper: self).preferredColorScheme(.dark).tint(Theme.accent)))
        host.view.backgroundColor = .clear
        w.rootViewController = host
        window = w
    }

    /// The lime curtain of the practice project is up: dark status bar on it.
    func statusBarDark(_ dark: Bool) {
        (window?.rootViewController as? HelperHost)?.dark = dark
    }

    private func endEditing() {
        window?.endEditing(true)
    }

    /// The search field made the Helper's window the key one: give the keyboard back to the app.
    private func giveBackKeyboard() {
        scene?.windows.first { !($0 is HelperWindow) && !$0.isHidden }?.makeKey()
    }
}

/// The first time: the home screen tour opens by itself once, for new users and, in the update that brought
/// the Helper, for everyone who had the app already.
enum HelperWelcome {
    static let key = "helper.welcomed"
    static let guide = "welcome"
    static var due: Bool { !UserDefaults.standard.bool(forKey: key) }
    static func done() { UserDefaults.standard.set(true, forKey: key) }
    /// Xcode builds show it again after each build, like the first-launch screens (`FirstLaunch`).
    static func reset() { UserDefaults.standard.set(false, forKey: key) }
}

/// What the current step points at.
enum HelperTarget: Equatable {
    case none
    /// On screen, here.
    case rect(CGRect)
    /// There, but scrolled out of view (a tool further along the bar).
    case offscreen
    /// Under an open editor panel: the ball shows the panel's closing button (here) instead.
    case covered(CGRect)
    /// There, but another screen is on top of it (a sheet, a picker).
    case hidden
    /// Not on this screen.
    case missing

    /// Small moves (a scroll settling) don't count as a new place.
    func same(as o: HelperTarget) -> Bool {
        switch (self, o) {
        case (.rect(let a), .rect(let b)), (.covered(let a), .covered(let b)):
            return abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2 && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
        default: return self == o
        }
    }
}

/// A see-through window: touches go through to the app except where the Helper's cards are.
/// Bombo's window: it takes over the status bar only while the lime curtain is up (dark on lime).
final class HelperHost: UIHostingController<AnyView> {
    var dark = false { didSet { setNeedsStatusBarAppearanceUpdate() } }
    override var preferredStatusBarStyle: UIStatusBarStyle { dark ? .darkContent : .lightContent }
}

final class HelperWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let touch = event?.type == .touches
        let takes = MainActor.assumeIsolated { Helper.shared.takesTouch(at: point, touch: touch) }
        guard takes else { return nil }
        // a caught tap lands on the see-through view and goes no further
        return super.hitTest(point, with: event) ?? rootViewController?.view
    }
}

/// Sees taps, swipes, pinches and holds in the app's windows without taking them (`Helper.tapped`,
/// `Helper.gestured`).
final class HelperTapWatcher: NSObject, UIGestureRecognizerDelegate {
    /// A finger is on the screen now (any of the app's windows).
    var touching: Bool { HelperFingers.down > 0 }

    @objc func tap(_ g: UITapGestureRecognizer) {
        guard g.state == .ended, let w = g.view else { return }
        let p = g.location(in: w)
        MainActor.assumeIsolated { Helper.shared.tapped(at: p) }
    }

    @objc func pan(_ g: UIPanGestureRecognizer) {
        guard g.state == .changed, let w = g.view else { return }
        let t = g.translation(in: w)
        guard hypot(t.x, t.y) > 24 else { return }
        let p = g.location(in: w)
        MainActor.assumeIsolated { Helper.shared.gestured(.swipe, at: p) }
    }

    @objc func pinch(_ g: UIPinchGestureRecognizer) {
        guard g.state == .changed, abs(g.scale - 1) > 0.12, let w = g.view else { return }
        let p = g.location(in: w)
        MainActor.assumeIsolated { Helper.shared.gestured(.pinch, at: p) }
    }

    @objc func hold(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let w = g.view else { return }
        let p = g.location(in: w)
        MainActor.assumeIsolated { Helper.shared.gestured(.hold, at: p) }
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

/// Counts fingers on the app's windows without taking them: a gesture step moves on only once the user lets go.
final class HelperFingers: UIGestureRecognizer {
    /// Fingers down, all the app's windows together.
    private(set) static var down = 0
    /// Fingers down on this window.
    private var mine = 0

    init() {
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesBegan = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) { count(touches.count) }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches.count) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches.count) }

    private func count(_ n: Int) {
        mine += n
        Self.down += n
    }

    private func lift(_ n: Int) {
        count(-min(n, mine))
        guard mine == 0 else { return }
        state = .failed   // never recognizes; failing resets it for the next touch
        if Self.down == 0 { Helper.shared.released() }
    }

    override func reset() {
        super.reset()
        count(-mine)
    }
}

/// What's on top in the app's window, from UIKit's side (SwiftUI can't tell whether a view is covered).
@MainActor
enum HelperScreen {
    /// The screen on top: the last presented one that isn't on its way out.
    static func top(_ w: UIWindow?) -> UIViewController? {
        guard var top = w?.rootViewController else { return nil }
        while let p = top.presentedViewController, !p.isBeingDismissed { top = p }
        return top
    }

    /// A system screen is on top (an alert, the system Photos picker, Files, sharing): not one of the app's.
    static func systemOnTop(_ w: UIWindow?) -> Bool {
        guard let root = w?.rootViewController, let top = top(w), top !== root else { return false }
        return !String(describing: type(of: top)).contains("Hosting")
    }

    /// Nothing is open over the app's main screen (home, or the editor pushed onto it). Every control the
    /// Helper points at lives there; a sheet, a picker or an alert on top covers them.
    static func mainOnTop(_ w: UIWindow?) -> Bool {
        guard let w, let root = w.rootViewController else { return true }
        return top(w) === root
    }

    /// One of the app's own screens is open right over the main one (Settings, Storage, Export), nothing on it.
    static func sheetOnTop(_ w: UIWindow?) -> Bool {
        guard let root = w?.rootViewController, let top = top(w), top !== root else { return false }
        return root.presentedViewController === top && !systemOnTop(w)
    }

}

/// Bombo's button at the top right (home and editor): opens the Helper, and the ball comes out of it.
struct HelperButton: View {
    let anchor: String
    /// A plain icon for the navigation bar (home); the editor's is a small capsule like its neighbours.
    var compact = false
    var before: () -> Void = {}

    var body: some View {
        Button {
            before()
            Helper.shared.open(from: anchor)
        } label: {
            // a magnifying glass, not Bombo's face (Krystof 2026-12-15)
            if compact {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: HomeBarIcon.glyph, weight: HomeBarIcon.weight))
                    .offset(x: 0.5, y: 0.5)   // the lens sits top left in the symbol: nudged to the optical centre
                    .frame(width: HomeBarIcon.box, height: HomeBarIcon.box)
                    .contentShape(Rectangle())
            } else {
                Image(systemName: "magnifyingglass")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 34, height: 28)
                    .background(Theme.panel2, in: Capsule())
                    .contentShape(Capsule())
            }
        }
        .accessibilityLabel(loc("Bombo"))
        .accessibilityHint(loc("Bombo is here to help!"))
        .helperAnchor(anchor)
    }
}

/// A guide is running: screens turn off what could carry the user away from it (holding a project for its
/// menu). Its own small object, so the home screen doesn't redraw with every move of the Helper.
@MainActor
final class HelperLock: ObservableObject {
    static let shared = HelperLock()
    @Published var on = false
}
