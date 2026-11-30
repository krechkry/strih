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

    private var window: HelperWindow?
    private var poll: Task<Void, Never>?
    private var hide: Task<Void, Never>?

    var active: Bool { panelOpen || guide != nil }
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
        guide = g
        stepIndex = 0
        withAnimation(.snappy(duration: 0.35)) { panelOpen = false }
        refresh()
    }

    func next() {
        guard let g = guide else { return }
        if stepIndex + 1 >= g.steps.count { close(); return }
        stepIndex += 1
        refresh()
    }

    func back() {
        guard stepIndex > 0 else { return }
        stepIndex -= 1
        // going back over steps that are already done would only skip forward again
        while stepIndex > 0, let u = step?.until, visibleRect(u) != nil { stepIndex -= 1 }
        refresh(skipDone: false)
    }

    /// Back to the list of guides.
    func showList() {
        guide = nil
        withAnimation(.snappy(duration: 0.35)) { panelOpen = true }
    }

    func close() {
        HelperVoice.shared.quiet()
        endEditing()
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

    /// The overlay window takes a touch only on its own cards; the dimmed rest stays the app's.
    func takesTouch(at p: CGPoint) -> Bool {
        if panelOpen { return true }
        if guide != nil { return cardRect.insetBy(dx: -6, dy: -6).contains(p) }
        return false
    }

    // MARK: Following the screen

    /// The anchor's rect when it's on screen (at least mostly; tools scrolled out of the bar don't count).
    func visibleRect(_ id: String) -> CGRect? {
        guard let r = HelperAnchors.shared.rect(id), r.width > 1, r.height > 1 else { return nil }
        let screen = window?.bounds ?? UIScreen.main.bounds
        let inside = r.intersection(screen)
        guard !inside.isNull else { return nil }
        if id.hasPrefix("tool.") {
            // a tool scrolled mostly out of the bar: the user has to swipe to it
            return inside.width >= r.width * 0.6 && inside.height >= r.height * 0.6 ? r : nil
        }
        // big areas (the timeline, a list) only get outlined where they're on screen
        return inside.width >= 30 && inside.height >= 30 ? inside : nil
    }

    /// Moves past steps the user has already done, then works out where to point.
    private func refresh(skipDone: Bool = true) {
        guard let g = guide else {
            if target != .none { target = .none }
            return
        }
        if skipDone {
            var i = stepIndex
            while i < g.steps.count, let u = g.steps[i].until, visibleRect(u) != nil { i += 1 }
            if i >= g.steps.count { close(); return }
            if i != stepIndex { stepIndex = i }
        }
        let s = g.steps[stepIndex]
        let new: HelperTarget
        if let a = s.anchor {
            if let r = visibleRect(a) {
                new = .rect(r)
            } else if HelperAnchors.shared.rect(a) != nil {
                new = .offscreen
            } else {
                new = .missing
            }
        } else {
            new = .none
        }
        if !new.same(as: target) { withAnimation(.snappy(duration: 0.35)) { target = new } }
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

/// What the current step points at.
enum HelperTarget: Equatable {
    case none
    /// On screen, here.
    case rect(CGRect)
    /// There, but scrolled out of view (a tool further along the bar).
    case offscreen
    /// Not on this screen.
    case missing

    /// Small moves (a scroll settling) don't count as a new place.
    func same(as o: HelperTarget) -> Bool {
        switch (self, o) {
        case (.rect(let a), .rect(let b)):
            return abs(a.minX - b.minX) < 2 && abs(a.minY - b.minY) < 2 && abs(a.width - b.width) < 2 && abs(a.height - b.height) < 2
        default: return self == o
        }
    }
}

/// A see-through window: touches go through to the app except where the Helper's cards are.
final class HelperWindow: UIWindow {
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        let takes = MainActor.assumeIsolated { Helper.shared.takesTouch(at: point) }
        guard takes else { return nil }
        return super.hitTest(point, with: event)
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
