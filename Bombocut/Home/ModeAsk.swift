import SwiftUI

// How much of the editor shows is asked when the first project opens, not before anyone has seen the app
// (Krystof 2026-12-23, iOS 1.5.2 46). And who grows out of Basic hears about Advanced, once.

/// The question over the first project: complete beginner (Basic) or not (Advanced).
enum ModeAsk {
    /// Set when the intro ends: only new people are asked. Who had the app before keeps what they have.
    static let key = "askMode"

    static func afterIntro(_ defaults: UserDefaults) {
        if defaults.object(forKey: UIMode.key) == nil { defaults.set(true, forKey: key) }
    }

    /// `mode`: what is stored. Picked in Settings meanwhile, or came with iCloud: nothing to ask.
    static func due(asked: Bool, mode: String?) -> Bool { asked && mode == nil && Demo.mode == nil }

    static func answer(_ mode: UIMode, _ defaults: UserDefaults = .standard) {
        defaults.set(mode.rawValue, forKey: UIMode.key)
        defaults.set(false, forKey: key)
    }
}

/// Instead of the editor, before the first project opens in it. So nothing can lie over anything else.
struct ModeAskView: View {
    var done: (UIMode) -> Void = { ModeAsk.answer($0) }

    var body: some View {
        FittingPage(looks: [ModeAskLook.big, .small]) { look in
            ModeAskContent(look: look, pick: done)
        } bar: {
            Text(loc("You can switch any time in Settings."))
                .font(.subheadline).fontWeight(.semibold).foregroundStyle(Theme.muted)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity, minHeight: 40)
        }
        // Bombo steps aside while something is being asked
        .helperAnchor(HelperAnchor.homeBusy)
    }
}

struct ModeAskLook {
    let headline: CGFloat
    let picture: CGFloat
    let pad: CGFloat

    static let big = ModeAskLook(headline: 34, picture: 112, pad: 24)
    static let small = ModeAskLook(headline: 28, picture: 88, pad: 14)
}

struct ModeAskContent: View {
    var look: ModeAskLook = .big
    var moving = true
    var pick: (UIMode) -> Void = { _ in }
    @ScaledMetric(relativeTo: .largeTitle) private var headlineScale = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(loc("How are you with editing?"))
                .font(.system(size: look.headline * headlineScale)).fontWeight(.heavy).foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 20)
            VStack(spacing: 14) {
                card(.basic, "I'm just starting", "Only what matters: cutting, text, music and captions.")
                card(.pro, "I've done this before", "All the tools, nothing hidden.")
            }
            Spacer(minLength: 20)
        }
        .padding(.top, 24)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func card(_ mode: UIMode, _ title: String, _ text: String) -> some View {
        Button { pick(mode) } label: {
            HStack(spacing: 16) {
                // the little one is just starting, the big one has seen it all
                Group {
                    if mode == .basic {
                        BomboJrView(moving: moving).padding(look.picture * 0.15)
                    } else if moving {
                        MemeView(meme: .deadpan)
                    } else {
                        MemeFrame(meme: .deadpan, t: 0.3)
                    }
                }
                .frame(width: look.picture, height: look.picture)
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(loc(title)).font(.title2).fontWeight(.bold).foregroundStyle(.white)
                    Text(loc(text)).font(.subheadline).foregroundStyle(.white.opacity(0.65))
                }
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(look.pad)
            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 24))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

/// "You're getting good at this": Advanced for who has made ten projects in Basic. After a finished export, at random,
/// once for good.
enum ModeNudge {
    static let madeKey = "projectsMade"
    static let doneKey = "advancedOffered"
    static let enough = 10
    /// One export in three, so it doesn't come like clockwork with the tenth project.
    static let chance = 1.0 / 3

    static func due(mode: String?, made: Int, offered: Bool, roll: Double) -> Bool {
        mode == UIMode.basic.rawValue && made >= enough && !offered && roll < chance
    }

    /// A new project was just made (deleted ones count too, that's why there is a number).
    static func projectMade(onDevice: Int, _ defaults: UserDefaults = .standard) {
        defaults.set(max(defaults.integer(forKey: madeKey) + 1, onDevice), forKey: madeKey)
    }

    /// (After the 7 days projects only export, there is nothing to switch for.)
    @MainActor static var dueNow: Bool {
        guard Demo.mode == nil, Purchases.shared.access != .expired else { return false }
        let d = UserDefaults.standard
        return due(mode: d.string(forKey: UIMode.key), made: d.integer(forKey: madeKey), offered: d.bool(forKey: doneKey), roll: .random(in: 0..<1))
    }

    static var page: AskPage {
        AskPage(meme: .deadpan, mood: 1, title: loc("You're getting good at this."),
                text: loc("You've made 10 projects and more. Want to try Advanced, with all the tools? You can switch back any time in Settings."),
                button: "Switch to Advanced", second: "Stay in Basic")
    }
}

struct ModeNudgeView: View {
    let close: () -> Void

    var body: some View {
        AskSheet(page: ModeNudge.page, go: {
            UserDefaults.standard.set(UIMode.pro.rawValue, forKey: UIMode.key)
            close()
        }, back: close)
        // shown is enough: whatever they do with it, it never comes again
        .onAppear { if Demo.mode == nil { UserDefaults.standard.set(true, forKey: ModeNudge.doneKey) } }
    }
}
