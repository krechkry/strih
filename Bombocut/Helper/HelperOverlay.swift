import SwiftUI

/// Everything the Helper draws, in its own window over the app: the dimmed screen with the ball, the list of
/// guides (with search) and the speech bubble for each step, always coming out of the ball.
struct HelperOverlay: View {
    @ObservedObject var helper: Helper
    @ObservedObject private var sandbox = HelperSandbox.shared
    @State private var ball = HelperBall()
    @State private var dimmer = HelperDimmer()
    /// The bubble's measured size (its height depends on the text).
    @State private var cardSize = CGSize(width: 340, height: 150)
    /// Where the ball last rested by its bubble (it waits there while a step changes the screen).
    @State private var rest = Rest()
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    final class Rest { var point: CGPoint? }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                // the layout is worked out every frame, from what the Helper sees now (worked out once per redraw it
                // could stay on the step before: the bubble on the old control's side, over the new one)
                SwiftUI.TimelineView(.animation(paused: !helper.shown)) { tl in
                    let lay = layout(size)
                    ZStack(alignment: .topLeading) {
                    SwiftUI.Canvas { ctx, canvasSize in
                        if ball.appearance != helper.appearance {
                            // it always comes out of the help button that was tapped
                            ball.appearance = helper.appearance
                            ball.appear(at: helper.home ?? CGPoint(x: canvasSize.width - 40, y: 80))
                        }
                        if ball.cheered != helper.cheerStart, helper.cheering {
                            ball.cheered = helper.cheerStart
                            ball.hop()
                        }
                        if ball.nudged != helper.nudgedAt {
                            ball.nudged = helper.nudgedAt
                            ball.shake()
                        }
                        let acting = reduceMotion ? nil : mime(tl.date)
                        // Bombo stays by his bubble; fingertips act the swipe or pinch out on the control (the ball
                        // flying onto it and splitting in two read as a broken ball, Krystof 2026-12-16)
                        ball.step(tl.date, goal: goal(canvasSize, lay))
                        ball.happy = helper.cheering || tl.date.timeIntervalSince(helper.cheerStart) < HelperFlow.happyFor
                            || (helper.tucked && helper.played)
                        ball.light(tl.date, around: lit, press: press(tl.date))
                        let d = dimmer.step(tl.date, to: dims ? 1 : 0)
                        // with the list open Bombo sits in its header, so he's drawn over it (below)
                        ball.draw(&ctx, in: canvasSize, dim: d, now: tl.date, ball: !helper.panelOpen)
                        if reduceMotion, let b = still { badge(&ctx, b.gesture, on: b.rect) }
                        if let acting { fingers(&ctx, acting.rect, acting.gesture, acting.pose) }
                    }
                    .allowsHitTesting(false)

                    if sandbox.phase == .on && helper.shown {
                        PracticeFrame(insets: insets, size: size)
                            .transition(.opacity)
                    }
                    if helper.tucked, helper.guide != nil, !helper.systemUp, !helper.panelOpen {
                        tucked(tl.date, size)
                    }
                    if let g = helper.guide, let s = helper.step, !helper.systemUp, let lay {
                        BubbleSlot(lay: lay, key: g.id + "\(helper.stepIndex)" + (helper.paused ? "p" : "") + (helper.played ? "w" : "") + (helper.note(for: s) ?? "")) {
                            bubble(g, s, lay)
                        }
                        .equatable()
                    }
                    }
                }

                if helper.panelOpen {
                    // a tap next to the list closes it
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { helper.close() }
                    HelperPanel(helper: helper, screen: size, insets: insets)
                        .transition(.scale(scale: 0.9, anchor: .topTrailing).combined(with: .opacity))
                    // Bombo himself, in his seat in the list's header
                    SwiftUI.TimelineView(.animation(paused: !helper.shown)) { tl in
                        SwiftUI.Canvas { ctx, canvasSize in
                            ball.draw(&ctx, in: canvasSize, dim: 0, now: tl.date, ball: true, rest: false)
                        }
                    }
                    .allowsHitTesting(false)
                }
                // over everything, the list too; it draws nothing while it's down
                HelperCurtain(sandbox: sandbox, size: size)
            }
        }
        .ignoresSafeArea()
    }

    private var insets: UIEdgeInsets {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets ?? .zero
    }

    /// The control the step shows, outlined (nothing while paused or between screens).
    private var lit: CGRect? {
        guard helper.guide != nil, !helper.panelOpen, !helper.systemUp, !helper.offScreen, !helper.tucked else { return nil }
        switch helper.target {
        case .rect(let r), .covered(let r): return Self.headOf(r)
        default: return nil
        }
    }

    /// A section taller than most of the screen (a long list in Settings on an SE): Bombo shows its top, where
    /// its title is, so the bubble has room below it without covering what he talks about.
    static func headOf(_ r: CGRect) -> CGRect {
        let screen = UIScreen.main.bounds.height
        guard r.height > screen * 0.6 else { return r }
        return CGRect(x: r.minX, y: r.minY, width: r.width, height: min(r.height, max(150, screen * 0.22)))
    }

    /// Where the bubble and the ball go now; nil when no bubble shows (another screen, a system screen).
    private func layout(_ size: CGSize) -> HelperBubbleLayout? {
        guard helper.guide != nil, helper.step != nil, !helper.systemUp, !helper.panelOpen, !helper.tucked else { return nil }
        if helper.offScreen && helper.cheering { return nil }
        let card = CGSize(width: min(340, size.width - 32), height: max(60, cardSize.height))
        let l = HelperBubbleLayout.make(screen: size, safeTop: insets.top, safeBottom: insets.bottom, card: card,
                                        target: lit ?? avoid, keyboardTop: helper.keyboardTop, pointing: lit != nil,
                                        alsoClear: helper.step?.anchor?.hasPrefix("tool.") == true ? helper.visibleRect(HelperAnchor.editorClips) : nil)
        if Demo.mode != nil {
            helper.demoLayout = "screen \(Int(size.width))x\(Int(size.height)) insets \(Int(insets.top))/\(Int(insets.bottom)) card \(Int(card.height)) "
                + "target \(String(describing: (lit ?? avoid).map { $0.integral })) bubble \(l.bubble.integral) tight \(l.tight)"
        }
        return l
    }

    /// Nothing outlined, but the user works on this: the bubble stays off it too (the timeline to swipe to a
    /// clip's edge, the tools the ball swipes along).
    private var avoid: CGRect? {
        guard helper.guide != nil, !helper.panelOpen, !helper.systemUp, !helper.offScreen, let s = helper.step else { return nil }
        if case .offscreen = helper.target { return helper.visibleRect(HelperAnchor.editorTools) }
        return s.seek.flatMap { helper.visibleRect($0) }
    }

    /// The screen dims around what the ball shows (and behind the list, and while a step waits for Next).
    private var dims: Bool {
        if helper.panelOpen { return true }
        guard helper.guide != nil, !helper.systemUp, !helper.tucked else { return false }
        if helper.paused { return true }
        if lit != nil { return true }
        return helper.step.map { !$0.waits } ?? false
    }

    /// A swipe or pinch the ball acts out this frame, on what (`HelperMime`): only while the step's control is in
    /// view (or the tools, for a tool further along the bar), a round at a time, until the user did it.
    private func mime(_ now: Date) -> (rect: CGRect, gesture: HelperGesture, pose: HelperMimePose)? {
        guard let b = still, b.gesture == .swipe || b.gesture == .pinch,
              let pose = HelperMime.round(b.gesture, since: now.timeIntervalSince(helper.stepStart)) else { return nil }
        return (b.rect, b.gesture, pose)
    }

    /// The gesture the step wants and the control it's on, without the timing.
    private var still: (rect: CGRect, gesture: HelperGesture)? {
        guard let s = helper.step, !helper.panelOpen, !helper.cheering, !helper.systemUp, !helper.offScreen,
              !helper.tucked, helper.keyboardTop == nil else { return nil }
        let rect: CGRect
        var off = false
        switch helper.target {
        case .rect(let r): rect = r
        case .offscreen:
            guard let r = helper.visibleRect(HelperAnchor.editorTools) else { return nil }
            rect = r; off = true
        default: return nil
        }
        guard let g = HelperMime.gesture(for: s, offscreen: off, done: helper.gestured) else { return nil }
        return (rect, g)
    }

    /// A tap or hold: the outline presses in, the way a finger would.
    private func press(_ now: Date) -> CGFloat {
        guard !reduceMotion, let b = still, b.gesture == .tap || b.gesture == .hold else { return 0 }
        let t = now.timeIntervalSince(helper.stepStart) - HelperMime.lead
        return HelperMime.pose(b.gesture, at: t).press
    }

    /// A swipe or pinch acted out by fingertips over the control: white dots with a lime ring. A swipe slides
    /// one from right to left with a fading trail; a pinch moves two apart and back along a diagonal.
    private func fingers(_ ctx: inout GraphicsContext, _ r: CGRect, _ g: HelperGesture, _ p: HelperMimePose) {
        let c = CGPoint(x: r.midX, y: r.midY)
        func tip(_ at: CGPoint, _ alpha: Double) {
            let d: CGFloat = 26
            let o = CGRect(x: at.x - d / 2, y: at.y - d / 2, width: d, height: d)
            ctx.fill(Path(ellipseIn: o.insetBy(dx: -7, dy: -7)), with: .color(Theme.accent.opacity(0.22 * alpha)))
            ctx.fill(Path(ellipseIn: o), with: .color(.white.opacity(0.92 * alpha)))
            ctx.stroke(Path(ellipseIn: o), with: .color(Theme.accent.opacity(alpha)), lineWidth: 3)
        }
        switch g {
        case .swipe:
            guard p.lift < 0.5 else { return }   // the finger is up, on its way back
            let span = min(max(r.width - 40, 40), 200)
            let x0 = c.x + span / 2
            let x = x0 - span * p.along
            if p.along > 0.02 {
                var trail = Path()
                trail.move(to: CGPoint(x: x0, y: c.y))
                trail.addLine(to: CGPoint(x: x, y: c.y))
                ctx.stroke(trail, with: .linearGradient(Gradient(colors: [Theme.accent.opacity(0), Theme.accent.opacity(0.7)]),
                                                        startPoint: CGPoint(x: x0, y: c.y), endPoint: CGPoint(x: x, y: c.y)),
                           style: StrokeStyle(lineWidth: 8, lineCap: .round))
            }
            tip(CGPoint(x: x, y: c.y), 1)
        case .pinch:
            let reach = min(max(min(r.width, r.height * 2) * 0.3, 30), 90)
            let gap = 16 + reach * p.split
            let k: CGFloat = 0.7071
            tip(CGPoint(x: c.x - gap * k, y: c.y + gap * k * 0.6), 1)
            tip(CGPoint(x: c.x + gap * k, y: c.y - gap * k * 0.6), 1)
        default: break
        }
    }

    /// Reduce Motion: no acting, a still sign at the control's corner says which gesture it wants.
    private func badge(_ ctx: inout GraphicsContext, _ g: HelperGesture, on r: CGRect) {
        let symbol: String
        switch g {
        case .tap: return   // the outline already says "tap here"
        case .hold: symbol = "hand.tap.fill"
        case .swipe: symbol = "arrow.left.and.right"
        case .pinch: symbol = "arrow.up.left.and.arrow.down.right"
        }
        let c = CGPoint(x: r.maxX + HelperBall.pad - 2, y: r.minY - HelperBall.pad + 2)
        ctx.fill(Path(ellipseIn: CGRect(x: c.x - 14, y: c.y - 14, width: 28, height: 28)), with: .color(Theme.accent))
        var img = ctx.resolve(Image(systemName: symbol))
        img.shading = .color(.black)
        ctx.draw(img, at: c, anchor: .center)
    }

    /// Where the ball goes this frame: on the list, or resting by its bubble.
    private func goal(_ size: CGSize, _ lay: HelperBubbleLayout?) -> BallGoal {
        if helper.panelOpen {
            // Bombo sits in the list's header, in front of his name
            if let seat = helper.panelSeat { return .ball(seat) }
            return .ball(helper.home ?? CGPoint(x: size.width - 40, y: 80))
        }
        if sandbox.phase == .entering || sandbox.phase == .leaving {
            // the big Bombo on the curtain takes over
            return .gone(sandbox.phase == .entering ? sandbox.origin : ball.pos)
        }
        if helper.systemUp, helper.guide != nil {
            // a system screen is on top: the ball waits small at the side, out of the way
            return .gone(CGPoint(x: size.width - 24, y: size.height * 0.5))
        }
        if helper.step != nil {
            if helper.tucked { return .ball(tuckSpot(size)) }
            if let lay {
                rest.point = lay.ball
                return .ball(lay.ball)
            }
            return .ball(rest.point ?? CGPoint(x: size.width / 2, y: size.height * 0.45))
        }
        return .gone(helper.home ?? ball.pos)
    }

    // MARK: Bombo aside

    /// Where Bombo floats while he's aside, never over the video: on an open panel's top edge, between its
    /// grabber and its check, or else over the timeline's right end (not needed while watching).
    private func tuckSpot(_ size: CGSize) -> CGPoint {
        let r = HelperBubbleLayout.radius
        if let p = helper.visibleRect(HelperAnchor.editorPanel) {
            return CGPoint(x: p.maxX - 90, y: p.minY + 20)
        }
        if let t = helper.visibleRect(HelperAnchor.editorTimeline) {
            return CGPoint(x: t.maxX - HelperBubbleLayout.margin - r, y: t.minY + r + 6)
        }
        return CGPoint(x: size.width - HelperBubbleLayout.margin - r, y: size.height - insets.bottom - 60)
    }

    /// The tap spot on Bombo while he's aside, and after Play his line now and then: "tap me when you're done".
    @ViewBuilder
    private func tucked(_ now: Date, _ size: CGSize) -> some View {
        let spot = tuckSpot(size)
        let hit = CGRect(x: spot.x - 28, y: spot.y - 28, width: 56, height: 56)
        let _ = { helper.tuckRect = hit }()
        Color.black.opacity(0.001)
            .frame(width: hit.width, height: hit.height)
            .contentShape(Circle())
            .onTapGesture { helper.untuck() }
            .accessibilityElement()
            .accessibilityLabel(loc("Bombo"))
            .accessibilityHint(loc("Tap me when you're done and we'll carry on."))
            .accessibilityAddTraits(.isButton)
            .position(x: spot.x, y: spot.y)
        if helper.played {
            let a = Self.murmur(now.timeIntervalSince(helper.tuckedAt))
            if a > 0.01 {
                let right = spot.x - HelperBubbleLayout.radius - 8
                let width = max(120, right - HelperBubbleLayout.margin)
                Text(loc("Tap me when you're done and we'll carry on."))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .lineLimit(2).minimumScaleFactor(0.8)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background {
                        Capsule().fill(Theme.panel2).overlay(Capsule().stroke(Theme.accent, lineWidth: 1.5))
                    }
                    .frame(width: width, alignment: .trailing)
                    .opacity(a)
                    .position(x: right - width / 2, y: spot.y)
                    .allowsHitTesting(false)
            }
        }
    }

    /// The line after Play: first after a few seconds, then now and then, fading in and out (0...1).
    static func murmur(_ t: TimeInterval) -> Double {
        guard t > 4 else { return 0 }
        let k = (t - 4).truncatingRemainder(dividingBy: 18)
        let show = 5.0, fade = 0.4
        guard k < show else { return 0 }
        return min(1, k / fade, (show - k) / fade)
    }

    // MARK: The bubble

    private func bubble(_ g: HelperGuide, _ s: HelperStep, _ lay: HelperBubbleLayout) -> some View {
        HelperStepCard(helper: helper, guide: g, step: s, note: helper.paused ? nil : helper.note(for: s),
                       compact: helper.keyboardTop != nil, tailX: lay.tailX, tailTop: lay.ballAbove, tail: !lay.tight)
            .frame(width: lay.bubble.width)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self, of: { $0.size.height }) { h in
                if abs(h - cardSize.height) > 0.5 { cardSize.height = h }
            }
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { helper.cardRect = $0 }
            .id(g.id + "\(helper.stepIndex)" + (helper.paused ? "p" : ""))
            .transition(.opacity.combined(with: .scale(scale: 0.9, anchor: lay.ballAbove ? .top : .bottom)))
            .offset(x: lay.bubble.minX, y: lay.bubble.minY)
            .animation(.snappy(duration: 0.35), value: lay.bubble.origin)
    }
}

/// The dimmed screen fades in and out on its own spring.
final class HelperDimmer {
    private var value: CGFloat = 0
    private var last: Date?

    func step(_ now: Date, to target: CGFloat) -> CGFloat {
        let dt = CGFloat(min(1.0 / 30, max(0, now.timeIntervalSince(last ?? now))))
        last = now
        value += (target - value) * min(1, dt * 9)
        return value
    }
}

/// The speech bubble: what to do now, said by the ball. A step the user does (a tap, a gesture) has no Next:
/// doing it moves the guide on. On another screen it only says how to get back.
struct HelperStepCard: View {
    @ObservedObject var helper: Helper
    let guide: HelperGuide
    let step: HelperStep
    let note: String?
    /// The keyboard is up: just the words, small, so the card covers as little as it can.
    var compact = false
    /// The tail, pointing at the ball.
    var tailX: CGFloat = 40
    var tailTop = true
    /// No tail: the ball sits right on the bubble's corner (short on room).
    var tail = true

    var body: some View {
        let last = helper.stepIndex + 1 >= guide.steps.count
        let paused = helper.paused
        let way = helper.way(for: step)
        VStack(alignment: .leading, spacing: compact ? 6 : 10) {
            HStack(alignment: .top, spacing: 8) {
                Label {
                    Text(paused ? loc(way == nil ? "This step is on another screen. Go back there and we'll carry on."
                                                 : "This step is on another screen. Tap Take me back and we'll carry on.")
                                : helper.played ? loc("Play it again as often as you like. Ready? Tap Next and we'll carry on.")
                                : helper.text(for: step))
                        .fixedSize(horizontal: false, vertical: true)
                } icon: {
                    Image(systemName: paused ? "pause.circle" : helper.icon(for: step)).foregroundStyle(Theme.accent)
                }
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                // leaving the guide is always possible
                Button { helper.close() } label: {
                    Image(systemName: "xmark").font(.caption.weight(.bold)).frame(width: 28, height: 24)
                }
                .tint(.white.opacity(0.75))
                .accessibilityLabel(loc("End the guide"))
            }

            if let note {
                Label(note, systemImage: "hand.point.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if !compact, way != nil {
                // the Helper can open the screen where this step happens (it never edits for the user)
                Button { withAnimation(.snappy(duration: 0.3)) { helper.takeThere() } } label: {
                    Label(loc(paused ? "Take me back" : "Take me there"), systemImage: "arrow.turn.up.right")
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14).frame(height: 30)
                        .background(Theme.accent, in: Capsule())
                }
            }

            if !compact && !paused {
                HStack(spacing: 8) {
                    // the practice project is open already: its "open a project" step doesn't count
                    let skip = guide.practice && guide.steps.first?.anchor == HelperAnchor.homeProjects ? 1 : 0
                    Text(verbatim: "\(helper.stepIndex + 1 - skip) / \(guide.steps.count - skip)")
                        .font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(Theme.muted)
                    if guide.skippable && !last {
                        Button { helper.close() } label: {
                            Text(loc("Skip"))
                                .font(.footnote.weight(.bold)).foregroundStyle(Theme.muted)
                                .padding(.horizontal, 10).frame(height: 30)
                        }
                    }
                    Spacer()
                    if helper.backIndex != nil {
                        Button { withAnimation(.snappy(duration: 0.3)) { helper.back() } } label: {
                            Text(loc("Back"))
                                .font(.footnote.weight(.bold))
                                .padding(.horizontal, 12).frame(height: 30)
                                .background(Theme.panel, in: Capsule())
                        }
                        .tint(.white)
                    }
                    if HelperFlow.showsNext(step, target: helper.target) || helper.played {
                        Button { withAnimation(.snappy(duration: 0.3)) { helper.next() } } label: {
                            Text(loc(last ? "Done" : "Next"))
                                .font(.footnote.weight(.bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 14).frame(height: 30)
                                .background(Theme.accent, in: Capsule())
                        }
                    }
                }
                .frame(minHeight: 30)
            }
        }
        .buttonStyle(.plain)
        .padding(12)
        .background {
            // a comic bubble out of the ball, with a lime outline so it never melts into dark lists
            let shape = HelperBubbleShape(tailX: tailX, tailTop: tailTop, tail: tail ? HelperBubbleLayout.tail : 0)
            shape.fill(Theme.panel2)
                .overlay(shape.stroke(Theme.accent, lineWidth: 2))
                .shadow(color: .black.opacity(0.5), radius: 18, y: 6)
        }
        .disabled(helper.cheering)
    }
}

/// The list of guides that the help button opens, with a search field.
struct HelperPanel: View {
    @ObservedObject var helper: Helper
    @ObservedObject private var voice = HelperVoice.shared
    let screen: CGSize
    let insets: UIEdgeInsets
    @FocusState private var typing: Bool

    var body: some View {
        let searching = !HelperSearch.words(helper.query).isEmpty
        let results = HelperGuides.search(helper.query)
        let facts = HelperKnowledge.search(helper.query)
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                // Bombo's seat: the ball itself flies in here and bounces (drawn over the panel)
                Color.clear
                    .frame(width: 40, height: 40)
                    .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { r in
                        helper.panelSeat = CGPoint(x: r.midX, y: r.midY)
                    }
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(loc("Bombo")).font(.title3.weight(.heavy))
                    Text(loc("Bombo is here to help!")).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                }
                Spacer()
                if helper.brain != .search || voice.ear != .none {
                    // read answers out loud, on or off (remembered)
                    Button { voice.speaks.toggle() } label: {
                        Image(systemName: voice.speaks ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            .font(.footnote.weight(.bold))
                            .foregroundStyle(voice.speaks ? Theme.accent : Theme.muted)
                            .frame(width: 32, height: 32)
                            .background(Theme.panel2, in: Circle())
                            .contentTransition(.symbolEffect(.replace))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(loc("Read answers aloud"))
                    .accessibilityValue(loc(voice.speaks ? "On" : "Off"))
                }
                Button { helper.close() } label: {
                    Image(systemName: "xmark").font(.footnote.weight(.bold)).frame(width: 32, height: 32)
                        .background(Theme.panel2, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc("Close"))
            }
            Text(loc(helper.brain == .model
                     ? "Ask in your own words, or pick what you want to do. I only point, you tap."
                     : "Pick what you want to do and I'll show you, step by step. I only point, you tap."))
                .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if voice.listening {
                    Image(systemName: "waveform")
                        .foregroundStyle(Theme.accent)
                        .symbolEffect(.variableColor.iterative, isActive: true)
                } else {
                    Image(systemName: "magnifyingglass").foregroundStyle(Theme.muted)
                }
                TextField(voice.listening ? loc("Listening...")
                          : loc(helper.brain == .model ? "Ask me anything about BOMBOCUT" : "What do you want to do?"),
                          text: $helper.query)
                    .focused($typing)
                    .submitLabel(helper.brain == .search ? .search : .send)
                    .autocorrectionDisabled(helper.brain != .model)
                    .onSubmit { helper.ask() }
                if voice.listening || voice.preparing {
                    Button { helper.listen() } label: {
                        if voice.preparing {
                            ProgressView().controlSize(.small).tint(Theme.accent)
                        } else {
                            Image(systemName: "stop.circle.fill").font(.title3).foregroundStyle(Theme.accent)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(loc("Stop listening"))
                } else if helper.query.isEmpty, voice.ear != .none {
                    Button { helper.listen() } label: {
                        Image(systemName: "mic.fill")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(helper.thinking ? Theme.muted : Theme.accent)
                            .frame(width: 30, height: 30)
                    }
                    .buttonStyle(.plain)
                    .disabled(helper.thinking)
                    .accessibilityLabel(loc("Ask out loud"))
                } else if !helper.query.isEmpty {
                    Button { helper.query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.muted)
                    }
                    .buttonStyle(.plain)
                    if helper.brain != .search {
                        Button { helper.ask() } label: {
                            Image(systemName: "arrow.up.circle.fill")
                                .font(.title3)
                                .foregroundStyle(helper.thinking ? Theme.muted : Theme.accent)
                        }
                        .buttonStyle(.plain)
                        .disabled(helper.thinking)
                        .accessibilityLabel(loc("Ask"))
                    }
                }
            }
            .font(.subheadline.weight(.semibold))
            .padding(.horizontal, 12).frame(height: 42)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.accent.opacity(voice.listening ? 0.8 : 0), lineWidth: 1.5))
            .animation(.snappy(duration: 0.25), value: voice.listening)

            if let p = voice.problem {
                Label(p, systemImage: "mic.slash")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            ScrollViewReader { scroller in
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    ForEach(helper.answers) { a in
                        HelperAnswerView(answer: a) { g in helper.start(g, practice: false) }
                            .id(a.id)
                            .padding(.bottom, 8)
                    }
                    if searching && (!results.isEmpty || !facts.isEmpty) {
                        if !results.isEmpty { sectionTitle("Step-by-step guides") }
                    }
                    if searching && results.isEmpty && facts.isEmpty {
                        Label(loc("I don't know about that yet. Try other words, or pick one of these."), systemImage: "questionmark.bubble")
                            .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
                            .padding(.bottom, 6)
                    }
                    ForEach(searching && (!results.isEmpty || !facts.isEmpty) ? results : HelperGuides.all) { g in
                        guideRow(g)
                    }
                    if !facts.isEmpty {
                        sectionTitle("From the help")
                        ForEach(facts) { e in
                            HelperFactCard(entry: e) { g in helper.start(g, practice: false) }
                                .padding(.bottom, 6)
                        }
                    }
                }
            }
            .scrollDismissesKeyboard(.immediately)
            .onChange(of: helper.answers.last?.id) { _, id in
                guard let id else { return }
                withAnimation(.snappy(duration: 0.3)) { scroller.scrollTo(id, anchor: .top) }
            }
            }
        }
        .padding(16)
        .frame(width: min(380, screen.width - 24))
        .frame(maxHeight: min(720, screen.height - insets.top - insets.bottom - 90))
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).stroke(Theme.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.5), radius: 24, y: 8)
        .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { helper.panelRect = $0 }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.trailing, 12)
        .padding(.top, insets.top + 58)
    }

    private func sectionTitle(_ key: String) -> some View {
        Text(loc(key))
            .font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
            .textCase(.uppercase)
            .padding(.top, 8).padding(.bottom, 4).padding(.horizontal, 6)
    }

    private func guideRow(_ g: HelperGuide) -> some View {
        Button { helper.start(g) } label: {
            HStack(spacing: 12) {
                Image(systemName: g.icon)
                    .font(.body.weight(.semibold))
                    .foregroundStyle(Theme.accent)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 1) {
                    Text(loc(g.title))
                        .font(.subheadline.weight(.semibold))
                        .multilineTextAlignment(.leading)
                    if g.practice {
                        // it opens Bombo's practice project, not the user's
                        Text(loc("Try it in my practice project"))
                            .font(.caption2.weight(.semibold)).foregroundStyle(Theme.muted)
                    }
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(Theme.muted)
            }
            .padding(.vertical, 11).padding(.horizontal, 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Something the help knows (a tool, a tip, a switch), in the style of the app's tips, with "Show me" when the
/// Helper can point at it.
struct HelperFactCard: View {
    let entry: HelperEntry
    let show: (HelperGuide) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label {
                VStack(alignment: .leading, spacing: 4) {
                    if let t = entry.title {
                        Text(t.current).font(.footnote.weight(.bold)).foregroundStyle(.white)
                    }
                    if !entry.text.current.isEmpty {
                        Text(entry.text.current)
                    }
                    if let w = entry.where {
                        Text(w.current).foregroundStyle(Theme.muted.opacity(0.85))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: entry.icon).foregroundStyle(Theme.accent)
            }
            .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
            if let g = entry.guide {
                Button { show(g) } label: {
                    Label(loc("Show me"), systemImage: "hand.point.up.left")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 12).frame(height: 28)
                        .background(Theme.accent, in: Capsule())
                }
                .buttonStyle(.plain)
                .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
    }
}

/// A question asked in own words and the Helper's answer under it, with "Show me" when it can point the way.
struct HelperAnswerView: View {
    let answer: HelperAnswer
    let show: (HelperGuide) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(answer.question)
                .font(.caption.weight(.semibold)).foregroundStyle(.black)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(Theme.accent, in: RoundedRectangle(cornerRadius: 12))
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.leading, 40)

            VStack(alignment: .leading, spacing: 6) {
                if answer.thinking {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small).tint(Theme.accent)
                        Text(loc("Thinking..."))
                    }
                } else {
                    Label {
                        VStack(alignment: .leading, spacing: 4) {
                            if let t = answer.title {
                                Text(t).font(.footnote.weight(.bold)).foregroundStyle(.white)
                            }
                            Text(answer.text).foregroundStyle(answer.known ? .white.opacity(0.9) : Theme.muted)
                        }
                        .fixedSize(horizontal: false, vertical: true)
                    } icon: {
                        Image(systemName: answer.known ? "sparkles" : "questionmark.bubble").foregroundStyle(Theme.accent)
                    }
                    if let g = answer.guide {
                        Button { show(g) } label: {
                            Label(loc("Show me"), systemImage: "hand.point.up.left")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 12).frame(height: 28)
                                .background(Theme.accent, in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
            .padding(.trailing, 24)
        }
    }
}

/// A soft lime line around the screen while Bombo's practice project is up (the curtain said where you are; a tag
/// on it got in the way of the tools and panels at the bottom, round 2 of the review).
private struct PracticeFrame: View {
    let insets: UIEdgeInsets
    let size: CGSize

    var body: some View {
        // phones with rounded screens get a line that follows the corners
        let corner: CGFloat = insets.bottom > 0 ? 50 : 0
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        ZStack {
            // softer and thinner than the outline around what Bombo shows, so that one still stands out
            shape.inset(by: 4).stroke(Theme.accent.opacity(0.12), lineWidth: 12)
            shape.inset(by: 1.5).stroke(Theme.accent.opacity(0.45), lineWidth: 1.5)
        }
        .frame(width: size.width, height: size.height)
        .allowsHitTesting(false)
        .accessibilityElement()
        .accessibilityLabel(loc("Bombo's practice project"))
    }
}

/// The step's bubble, redrawn only when where it goes or what it says changes (the layout is worked out every
/// frame, the bubble isn't rebuilt every frame).
private struct BubbleSlot<Content: View>: View, Equatable {
    let lay: HelperBubbleLayout
    let key: String
    @ViewBuilder let content: () -> Content

    var body: some View { content() }

    static func == (a: Self, b: Self) -> Bool { a.lay == b.lay && a.key == b.key }
}
