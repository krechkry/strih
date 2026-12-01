import SwiftUI
import UIKit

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
    /// The list card while the panel is open (the ball sits on it).
    var panelRect: CGRect = .zero
    /// Where the ball came from and goes back to (the help button that opened it).
    var home: CGPoint?
    /// Goes up each time the Helper comes on screen, so the ball knows to start again from the button.
    private(set) var appearance = 0

    /// The user just did the step: the ball does a little happy hop, then the guide moves on by itself.
    @Published private(set) var cheering = false
    /// Where the hop happens and when it started.
    private(set) var cheerPoint: CGPoint?
    private(set) var cheerStart = Date.distantPast
    /// A tap the Helper didn't let through (not what it shows): the ball shakes its head.
    private(set) var nudgedAt = Date.distantPast
    /// Top of the keyboard while it's up (window points): the card stays above it.
    @Published private(set) var keyboardTop: CGFloat?
    /// A system screen is on top (an alert, the system Photos picker, Files, sharing): the Helper steps aside.
    @Published private(set) var systemUp = false

    /// Where touches may go to the app while a guide runs (what the ball shows); nil: anywhere.
    private var allowedRect: CGRect?
    /// Taps here do the current step.
    private var tapRects: [CGRect] = []
    /// Since when the step's `redo` control has been back on screen.
    private var redoSince: Date?
    /// The next step was already done when this one began (`HelperFlow.check`).
    private var aheadAtStart = true
    /// When the current step began (the Helper opens a step's screen after a moment, `HelperFlow.goAfter`).
    private(set) var stepStart = Date()
    /// The user already did the step's swipe, pinch or hold: the ball stops acting it out.
    private(set) var gestured = false
    /// Steps whose screen the Helper already opened in this guide: it doesn't open it again when the user
    /// closes it (then the card offers "Take me there").
    private var opened: Set<Int> = []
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

    func start(_ g: HelperGuide) {
        HelperVoice.shared.quiet()
        show()
        query = ""
        endEditing()
        cheerTask?.cancel()
        cheering = false
        guide = g
        stepIndex = 0
        opened = []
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
        guard let g = guide, !cheering else { return }
        // back to the last step that isn't done already (going back to a done one would only skip forward again)
        var j = stepIndex - 1
        while j >= 0, HelperFlow.skips(g.steps[j], sees: sees) { j -= 1 }
        guard j >= 0 else { return }
        stepIndex = j
        began()
        refresh()
    }

    /// Goes to step `i`, quietly past the ones the user has already done; past the end the guide is finished.
    private func enter(_ i: Int) {
        guard let g = guide else { return }
        let j = HelperFlow.catchUp(g.steps, from: i, sees: sees)
        if j >= g.steps.count { close(); return }
        stepIndex = j
        began()
        refresh()
    }

    /// A step begins: remember what's already done after it.
    private func began() {
        redoSince = nil
        stepStart = Date()
        gestured = false
        guard let g = guide, stepIndex + 1 < g.steps.count, let u = g.steps[stepIndex + 1].until else {
            aheadAtStart = true
            return
        }
        aheadAtStart = sees(u)
    }

    /// The user did the step: the ball hops for joy, and half a second later the guide moves on.
    private func complete() {
        guard let g = guide, !cheering else { return }
        cheerPoint = {
            if case .rect(let r) = target { return CGPoint(x: r.midX, y: r.midY) }
            if cardRect.width > 0 { return CGPoint(x: cardRect.minX + 34, y: cardRect.minY - 4) }
            return nil
        }()
        cheerStart = Date()
        cheering = true
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        let from = stepIndex
        cheerTask?.cancel()
        cheerTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(560))
            guard let self, !Task.isCancelled, self.guide?.id == g.id, self.stepIndex == from else { return }
            self.cheering = false
            withAnimation(.snappy(duration: 0.3)) { self.enter(from + 1) }
        }
    }

    /// A tap somewhere in the app (seen, never taken): when it's on what the step asks for, the step is done.
    func tapped(at p: CGPoint) {
        guard guide != nil, !cheering, !systemUp else { return }
        if tapRects.contains(where: { $0.insetBy(dx: -6, dy: -6).contains(p) }) { complete() }
    }

    /// A swipe, pinch or hold in the app (seen, never taken): on what the ball shows, it stops acting it out.
    func gestured(_ g: HelperGesture, at p: CGPoint) {
        guard guide != nil, !gestured, let s = step, let allowed = allowedRect,
              allowed.insetBy(dx: -8, dy: -8).contains(p) else { return }
        var off = false
        if case .offscreen = target { off = true }
        if HelperMime.gesture(for: s, offscreen: off, done: false) == g { gestured = true }
    }

    func close() {
        HelperVoice.shared.quiet()
        endEditing()
        cheerTask?.cancel()
        cheering = false
        stopWatchingTaps()
        allowedRect = nil
        tapRects = []
        withAnimation(.snappy(duration: 0.3)) {
            panelOpen = false
            guide = nil
            target = .none
        }
        query = ""
        answers = []
        hide?.cancel()
        hide = Task { [weak self] in
            // the ball flies home and fades first
            try? await Task.sleep(for: .milliseconds(700))
            guard let self, !Task.isCancelled, !self.active else { return }
            self.shown = false
            self.poll?.cancel()
            self.window?.isHidden = true
            self.giveBackKeyboard()
        }
    }

    // MARK: Touches

    /// The overlay window takes a touch on its own cards. While a guide runs, only what the ball shows goes
    /// through to the app (plus anything, when there's nothing to show on this screen); other taps are caught,
    /// so a stray tap can't change the screen under the guide.
    func takesTouch(at p: CGPoint, touch: Bool) -> Bool {
        if panelOpen { return true }
        guard guide != nil, !systemUp else { return false }
        if cardRect.insetBy(dx: -6, dy: -6).contains(p) { return true }
        if cheering { return true }
        guard let allowed = allowedRect else { return false }
        if allowed.insetBy(dx: -8, dy: -8).contains(p) { return false }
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
        guard let r = HelperAnchors.shared.rect(id), r.width > 1, r.height > 1 else { return nil }
        return HelperFlow.visiblePart(of: r, on: window?.bounds ?? UIScreen.main.bounds, tool: id.hasPrefix("tool."))
    }

    /// On screen now (for `until`: what the user did shows, even under a panel).
    private func sees(_ id: String) -> Bool { visibleRect(id) != nil }

    /// Where the step's control is for the user: on top, under an editor panel, under another screen, or not here.
    private func pointing(_ s: HelperStep) -> HelperTarget {
        guard let a = s.anchor else { return .none }
        let panel = visibleRect(HelperAnchor.editorPanel)
        let raw = HelperAnchors.shared.rect(a)
        let sheet = HelperAnchor.onSheet(a)
        if !sheet, let panel, let raw, a != HelperAnchor.editorPanelDone, a != HelperAnchor.editorPanel,
           a.hasPrefix("tool.") || raw.maxY > panel.minY + 4 {
            // an open panel covers the tools and the timeline: first close it (its check)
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
    /// earlier step.
    private func refresh() {
        guard let g = guide, stepIndex < g.steps.count else {
            if target != .none { target = .none }
            allowedRect = nil; tapRects = []
            return
        }
        // a system screen on top, or clips coming in: the Helper steps aside and waits
        let up = HelperScreen.systemOnTop(appWindow) || sees(HelperAnchor.homeBusy)
        if up != systemUp { withAnimation(.snappy(duration: 0.3)) { systemUp = up } }
        if cheering { return }
        watchTaps()   // a window that came later (rare) gets watched too

        var s = g.steps[stepIndex]
        var new = pointing(s)
        let pointable: Bool
        switch new {
        case .rect, .covered, .none: pointable = true
        default: pointable = false
        }
        switch HelperFlow.check(g.steps, at: stepIndex, sees: sees, tapped: false, pointable: pointable, aheadAtStart: aheadAtStart) {
        case .done:
            complete()
            return
        case .back(let j):
            stepIndex = j
            began()
            s = g.steps[j]
            new = pointing(s)
        case .stay:
            break
        }
        // the user cancelled what the step before started (closed the picker): back to it after a moment
        if let r = s.redo, stepIndex > 0, !up, keyboardTop == nil, visibleRect(r) != nil, HelperScreen.mainOnTop(appWindow) {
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

        switch new {
        case .rect(let r):
            allowedRect = r
            tapRects = s.tapTargets.compactMap { $0 == s.anchor ? r : visibleRect($0) }
        case .covered(let d):
            allowedRect = d
            tapRects = []
        case .offscreen:
            allowedRect = visibleRect(HelperAnchor.editorTools)
            tapRects = []
        default:
            allowedRect = nil
            tapRects = []
        }
        if !new.same(as: target) { withAnimation(.snappy(duration: 0.35)) { target = new } }

        // the step happens on another screen (Settings, Export, a panel): the ball has shown where it opens,
        // now the Helper opens it (once; it only opens screens, never edits)
        var pointingHere = false
        if case .rect = new { pointingHere = true }
        if !up, HelperFlow.opensNow(s, on: screenNow(), pointing: pointingHere,
                                    waited: Date().timeIntervalSince(stepStart), already: opened.contains(stepIndex)),
           let g = s.go {
            opened.insert(stepIndex)
            HelperRouter.shared.go(g)
        }
    }

    /// What the rules need to know about the screen now.
    private func screenNow(underAnotherScreen: Bool = false) -> HelperFlow.Screen {
        HelperFlow.Screen(editor: HelperAnchors.shared.rect(HelperAnchor.editorTimeline) != nil,
                          keyboard: keyboardTop != nil,
                          pro: UIMode.isPro,
                          underAnotherScreen: underAnotherScreen)
    }

    /// "Take me there" on the card: the screen the Helper can open when the step's control isn't here.
    func way(for s: HelperStep) -> HelperGo? {
        switch target {
        case .missing, .offscreen: return HelperFlow.way(for: s, on: screenNow())
        default: return nil
        }
    }

    func takeThere() {
        guard let s = step, let g = way(for: s), !cheering else { return }
        opened.insert(stepIndex)
        HelperRouter.shared.go(g)
    }

    // MARK: The first time

    /// The first time the app opens (and once after the update that brought the Helper, for everyone), the
    /// home screen tour starts by itself. Waits until nothing is open over home (the iCloud page, a sheet).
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

    /// The line under the step when the ball can't point at its control.
    func note(for s: HelperStep) -> String? {
        switch target {
        case .offscreen:
            return loc("It's further along the tools: swipe them to find it.")
        case .covered:
            return loc("First close this panel: tap the check.")
        case .hidden, .missing:
            return loc(HelperFlow.missingNote(for: s, on: screenNow(underAnotherScreen: target == .hidden)))
        default:
            return nil
        }
    }

    /// The app's own window (not the Helper's, not the keyboard's).
    private var appWindow: UIWindow? {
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
        let host = UIHostingController(rootView: HelperOverlay(helper: self).preferredColorScheme(.dark).tint(Theme.accent))
        host.view.backgroundColor = .clear
        w.rootViewController = host
        window = w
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
    /// Under an open editor panel: the ball shows the panel's check (here) instead.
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

/// The help button at the top right (home and editor): opens the Helper, and the ball comes out of it.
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
            if compact {
                Image(systemName: "questionmark.circle")
            } else {
                Image(systemName: "questionmark")
                    .font(.footnote.weight(.bold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 34, height: 28)
                    .background(Theme.panel2, in: Capsule())
                    .contentShape(Capsule())
            }
        }
        .accessibilityLabel(loc("Help"))
        .helperAnchor(anchor)
    }
}
