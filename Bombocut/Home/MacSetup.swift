import SwiftUI

/// Mac only: the first-launch screens (welcome, Basic / Advanced, iCloud, languages, the trial) as a small window,
/// like a setup or update window in a desktop app: the step's content, and a bar at the bottom with the step dots
/// and Back on the left, Later and the main lime button on the right. Return presses the main button, Esc is
/// Later or Back. iPhone and iPad keep their own screens.
///
/// Sizes are in the app's own points (the Mac shows the iPad layout at 77 %). They belong in `MacMetrics` once
/// that exists (block 19a), see docs/decisions.md.
enum MacSetup {
    /// The setup window on the Mac's screen: 720 x 560 points.
    static let window = CGSize(width: 720, height: 560)
    /// The same in the app's points, for the card in a big window (minus the title bar).
    static let card = CGSize(width: 935, height: 690)
    static let pad: CGFloat = 28
    static let bar: CGFloat = 72
    static let button: CGFloat = 40
    static let header: CGFloat = 300
    /// Steps with dots: welcome, Basic / Advanced, iCloud, languages, the trial.
    static let steps = 5
}

/// A button in the setup bar. `title` is already in the app's language.
struct MacSetupButton {
    let title: String
    var disabled = false
    let action: () -> Void
}

/// One setup step: its content, then the bar.
struct MacSetupPage<Content: View, Leading: View>: View {
    var step: Int? = nil
    var back: (() -> Void)? = nil
    var secondary: MacSetupButton? = nil
    /// Esc presses the secondary button (Later). Off where the secondary one buys something.
    var escSecondary = true
    let primary: MacSetupButton
    @ViewBuilder var leading: Leading
    @ViewBuilder var content: Content

    var body: some View {
        VStack(spacing: 0) {
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            HStack(spacing: 12) {
                if let back {
                    Button(action: back) {
                        Label(loc("Back"), systemImage: "chevron.left")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.white.opacity(0.8))
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(Theme.panel2, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .keyboardShortcut(secondary == nil || !escSecondary ? .cancelAction : nil)
                }
                if let step { dots(step) }
                leading
                Spacer(minLength: 12)
                if let secondary {
                    Button(action: secondary.action) {
                        Text(verbatim: secondary.title)
                            .font(.headline.weight(.bold))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .padding(.horizontal, 20).frame(minWidth: 120, minHeight: MacSetup.button)
                            .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .buttonStyle(.plain)
                    .disabled(secondary.disabled)
                    .keyboardShortcut(escSecondary ? .cancelAction : nil)
                }
                Button(action: primary.action) {
                    Text(verbatim: primary.title)
                        .font(.headline.weight(.bold))
                        .foregroundStyle(.black)
                        .lineLimit(1)
                        .padding(.horizontal, 24).frame(minWidth: 150, minHeight: MacSetup.button)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 10))
                }
                .buttonStyle(.plain)
                .disabled(primary.disabled)
                .macDefaultAction()
            }
            .padding(.horizontal, MacSetup.pad)
            .frame(height: MacSetup.bar)
            .background(Theme.panel)
            .overlay(alignment: .top) { Theme.line.frame(height: 1) }
        }
        .background(Theme.bg)
    }

    private func dots(_ step: Int) -> some View {
        HStack(spacing: 7) {
            ForEach(0..<MacSetup.steps, id: \.self) { i in
                Capsule()
                    .fill(i == step ? Theme.accent : .white.opacity(i < step ? 0.45 : 0.18))
                    .frame(width: i == step ? 18 : 7, height: 7)
            }
        }
        .padding(.leading, 4)
        .accessibilityHidden(true)
    }
}

extension MacSetupPage where Leading == EmptyView {
    init(step: Int? = nil, back: (() -> Void)? = nil, secondary: MacSetupButton? = nil, escSecondary: Bool = true,
         primary: MacSetupButton, @ViewBuilder content: () -> Content) {
        self.init(step: step, back: back, secondary: secondary, escSecondary: escSecondary, primary: primary,
                  leading: { EmptyView() }, content: content)
    }
}

/// The step's title and one line under it.
struct MacSetupTitle: View {
    let title: String
    var subtitle: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title).font(.system(size: 28, weight: .heavy))
            if let subtitle {
                Text(verbatim: subtitle)
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

/// The header art, live: BOMBOCUT in lime and the meme cast in a row under it, cut off at the bottom
/// (the same cast as the store header, drawn by `MemeView`, so nothing new and it moves).
struct MacHeaderArt: View {
    private let cast: [(Meme, CGFloat)] = [
        (.suspicious, 150), (.smugCat, 170), (.absoluteCinema, 170), (.cameraGrin, 215),
        (.explosionCat, 170), (.thumbsUpCat, 170), (.deadpan, 150),
    ]

    var body: some View {
        // the row is wider than the window: an overlay, so it never widens the page, cut off at the sides
        Theme.bg
            .frame(maxWidth: .infinity)
            .frame(height: MacSetup.header)
            .overlay(alignment: .top) {
                Text(verbatim: "BOMBOCUT")
                    .font(.system(size: 84, weight: .black))
                    .foregroundStyle(Theme.accent)
                    .padding(.top, 22)
            }
            .overlay(alignment: .bottom) {
                HStack(alignment: .bottom, spacing: -14) {
                    ForEach(cast, id: \.0) { m in
                        MemeView(meme: m.0).frame(width: m.1, height: m.1)
                    }
                }
                .fixedSize()
                .offset(y: 30)
            }
            .clipped()
        .accessibilityHidden(true)
    }
}

/// Basic / Advanced as two cards side by side, each with a little tool bar: a few big tools against a lot of
/// small ones. A click picks one.
struct MacModeCards: View {
    @Binding var mode: String

    var body: some View {
        // as tall as the taller card, both the same
        HStack(spacing: 18) {
            card(.basic)
            card(.pro)
        }
        .fixedSize(horizontal: false, vertical: true)
    }

    private func card(_ m: UIMode) -> some View {
        let on = (UIMode(rawValue: mode) ?? .basic) == m
        return Button { withAnimation(.snappy) { mode = m.rawValue } } label: {
            VStack(alignment: .leading, spacing: 14) {
                bar(m)
                    .frame(maxWidth: .infinity)
                    .frame(height: 120)
                    .background(Theme.bg, in: RoundedRectangle(cornerRadius: 12))
                HStack(spacing: 8) {
                    Image(systemName: m == .basic ? "square.grid.2x2" : "slider.horizontal.3")
                    Text(verbatim: loc(m.title))
                    Spacer()
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(on ? Theme.accent : Theme.muted)
                }
                .font(.title3.weight(.heavy))
                Text(verbatim: loc(m.summary))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .foregroundStyle(.white)
            .padding(18)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.panel, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(on ? Theme.accent : Theme.line, lineWidth: on ? 2.5 : 1))
            .contentShape(RoundedRectangle(cornerRadius: 16))
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func bar(_ m: UIMode) -> some View {
        if m == .basic {
            HStack(spacing: 0) {
                ForEach(EditorMock.basicTools, id: \.1) { tool($0, icon: 22, label: 10).frame(maxWidth: .infinity) }
            }
            .padding(.horizontal, 8)
        } else {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 7), spacing: 8) {
                ForEach(EditorMock.proTools, id: \.1) { tool($0, icon: 13, label: 7.5) }
            }
            .padding(.horizontal, 8)
        }
    }

    private func tool(_ t: (String, String), icon: CGFloat, label: CGFloat) -> some View {
        VStack(spacing: 4) {
            Image(systemName: t.0).font(.system(size: icon, weight: .semibold)).frame(height: icon + 2)
            Text(verbatim: loc(t.1)).font(.system(size: label, weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
        }
        .foregroundStyle(.white.opacity(0.9))
    }
}

extension View {
    /// Mac: a setup screen shown inside the big window (the trial at its end, the iCloud question after an
    /// update) sits as a card of the setup window's size in the middle. iPhone and iPad: no change.
    @ViewBuilder
    func macSetupCard() -> some View {
        if Device.mac {
            ZStack {
                Theme.bg.ignoresSafeArea()
                self
                    .frame(width: MacSetup.card.width, height: MacSetup.card.height)
                    .clipShape(RoundedRectangle(cornerRadius: 18))
                    .overlay(RoundedRectangle(cornerRadius: 18).strokeBorder(Theme.line, lineWidth: 1))
                    .shadow(color: .black.opacity(0.5), radius: 30, y: 10)
            }
        } else {
            self
        }
    }

    /// Mac: a sheet as big as its content (the setup card), not the iPad form sheet. iPhone and iPad: no change.
    @ViewBuilder
    func macFittedSheet() -> some View {
        if Device.mac {
            frame(width: MacSetup.card.width, height: MacSetup.card.height).presentationSizing(.fitted)
        } else {
            self
        }
    }
}
