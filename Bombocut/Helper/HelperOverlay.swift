import SwiftUI

/// Everything the Helper draws, in its own window over the app: the dimmed screen with the ball, the list of
/// guides (with search) and the card for each step.
struct HelperOverlay: View {
    @ObservedObject var helper: Helper
    @State private var ball = HelperBall()
    @State private var dimmer = HelperDimmer()

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                SwiftUI.TimelineView(.animation(paused: !helper.shown)) { tl in
                    SwiftUI.Canvas { ctx, canvasSize in
                        if ball.appearance != helper.appearance {
                            // it always comes out of the help button that was tapped
                            ball.appearance = helper.appearance
                            ball.appear(at: helper.home ?? CGPoint(x: canvasSize.width - 40, y: 80))
                        }
                        ball.step(tl.date, goal: goal(canvasSize))
                        let d = dimmer.step(tl.date, to: helper.active ? 1 : 0)
                        ball.draw(&ctx, in: canvasSize, dim: d, now: tl.date)
                    }
                }
                .allowsHitTesting(false)

                if helper.panelOpen {
                    // a tap next to the list closes it
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { helper.close() }
                    HelperPanel(helper: helper, screen: size, insets: insets)
                        .transition(.scale(scale: 0.9, anchor: .topTrailing).combined(with: .opacity))
                }
                if let g = helper.guide, let s = helper.step {
                    stepCard(g, s, screen: size)
                }
            }
        }
        .ignoresSafeArea()
    }

    private var insets: UIEdgeInsets {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets ?? .zero
    }

    /// Where the ball goes this frame: on the list, around the step's control, or on top of the step card.
    private func goal(_ size: CGSize) -> BallGoal {
        if helper.panelOpen {
            let p = helper.panelRect
            if p.width > 0 { return .ball(CGPoint(x: p.minX + 34, y: p.minY - 4)) }
            return .ball(helper.home ?? CGPoint(x: size.width - 40, y: 80))
        }
        if let s = helper.step {
            if let a = s.anchor, let r = helper.visibleRect(a) { return .outline(r) }
            let c = helper.cardRect
            if c.width > 0 { return .ball(CGPoint(x: c.minX + 34, y: c.minY - 4)) }
            return .ball(CGPoint(x: size.width / 2, y: size.height * 0.45))
        }
        return .gone(helper.home ?? ball.pos)
    }

    // MARK: Step card

    @ViewBuilder
    private func stepCard(_ g: HelperGuide, _ s: HelperStep, screen: CGSize) -> some View {
        let width = min(360, screen.width - 32)
        let card = HelperStepCard(helper: helper, guide: g, step: s, note: note(s))
            .frame(width: width)
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { helper.cardRect = $0 }
            .id(g.id + "\(helper.stepIndex)")
            .transition(.opacity.combined(with: .scale(scale: 0.96)))
        let gap: CGFloat = HelperBall.pad + 18
        switch helper.target {
        case .rect(let r):
            let x = min(max(r.midX, 16 + width / 2), screen.width - 16 - width / 2)
            if r.midY > screen.height * 0.5 {
                // the control is low: the card goes above it
                card.frame(maxWidth: .infinity)
                    .offset(x: x - screen.width / 2)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    .padding(.bottom, max(insets.bottom + 8, screen.height - r.minY + gap))
            } else {
                card.frame(maxWidth: .infinity)
                    .offset(x: x - screen.width / 2)
                    .padding(.top, min(r.maxY + gap, screen.height - 220))
            }
        default:
            card.frame(maxWidth: .infinity, maxHeight: .infinity)
                .offset(y: screen.height * 0.08)
        }
    }

    /// A line under the step when its control can't be pointed at.
    private func note(_ s: HelperStep) -> String? {
        switch helper.target {
        case .offscreen:
            return loc("It's further along the tools: swipe them to find it.")
        case .missing:
            if let m = s.missing { return loc(m) }
            if s.anchor?.hasPrefix("tool.") == true {
                return loc("I can't see this tool here. Some tools only show in Advanced mode (Settings).")
            }
            return loc("I can't see it on this screen.")
        default:
            return nil
        }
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

/// The card under (or over) the outlined control: what to do now, in the style of the app's tips.
struct HelperStepCard: View {
    @ObservedObject var helper: Helper
    let guide: HelperGuide
    let step: HelperStep
    let note: String?

    var body: some View {
        let last = helper.stepIndex + 1 >= guide.steps.count
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Text(loc(guide.title))
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Button { helper.showList() } label: {
                    Image(systemName: "list.bullet").frame(width: 28, height: 24)
                }
                .accessibilityLabel(loc("All guides"))
                Button { helper.close() } label: {
                    Image(systemName: "xmark").frame(width: 28, height: 24)
                }
                .accessibilityLabel(loc("Close"))
            }
            .font(.caption.weight(.bold))
            .tint(.white.opacity(0.75))

            Label {
                Text(step.display).fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: step.icon).foregroundStyle(Theme.accent)
            }
            .font(.footnote.weight(.semibold))
            .foregroundStyle(.white)

            if let note {
                Label(note, systemImage: "eye.slash")
                    .font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 8) {
                Text(verbatim: "\(helper.stepIndex + 1) / \(guide.steps.count)")
                    .font(.caption.monospacedDigit().weight(.semibold)).foregroundStyle(Theme.muted)
                Spacer()
                if helper.stepIndex > 0 {
                    Button { withAnimation(.snappy(duration: 0.3)) { helper.back() } } label: {
                        Text(loc("Back"))
                            .font(.footnote.weight(.bold))
                            .padding(.horizontal, 12).frame(height: 30)
                            .background(Theme.panel, in: Capsule())
                    }
                    .tint(.white)
                }
                Button { withAnimation(.snappy(duration: 0.3)) { helper.next() } } label: {
                    Text(loc(last ? "Done" : "Next"))
                        .font(.footnote.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 14).frame(height: 30)
                        .background(Theme.accent, in: Capsule())
                }
            }
        }
        .buttonStyle(.plain)
        .padding(12)
        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(Theme.line, lineWidth: 1))
        .shadow(color: .black.opacity(0.45), radius: 18, y: 6)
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
            HStack {
                Text(loc("Helper")).font(.title3.weight(.heavy))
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
                        HelperAnswerView(answer: a) { g in helper.start(g) }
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
                            HelperFactCard(entry: e) { g in helper.start(g) }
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
        .frame(maxHeight: min(560, screen.height - insets.top - insets.bottom - 90))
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
                Text(loc(g.title))
                    .font(.subheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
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
