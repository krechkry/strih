import SwiftUI

/// The window with the colors of a drawn GIF (iOS 1.6 14): its name, the muted colors, white and black, and a rainbow
/// for any other color. A tap on a color is the answer. Closing it changes nothing.
struct GifColorSheet: View {
    let sticker: Sticker
    /// Its default color, nil until one was picked.
    let current: RGBA?
    let pick: (RGBA) -> Void

    @Environment(\.dismiss) private var dismiss
    /// The color being mixed in the color menu, nil while the window shows the colors.
    @State private var mixing: RGBA?

    private var height: CGFloat { mixing == nil ? 204 : 470 }

    var body: some View {
        Group {
            if let c = mixing {
                ColorMenu(current: c, set: { mixing = $0 }, live: { mixing = $0 }, offersLime: false)
                    .environment(\.closeMenu, { pick(mixing ?? c) })
            } else {
                colors
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .modifier(PadWindow(height: height))
        .presentationDetents([.height(height)])
        .presentationBackground(Theme.panel)
        .presentationCornerRadius(24)
        .presentationDragIndicator(.visible)
    }

    private var colors: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Text(loc(sticker.name)).font(.title3.weight(.heavy)).lineLimit(1)
                Spacer()
                EndButton(end: .close) { dismiss() }
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 5), spacing: 14) {
                ForEach(GifColors.presets) { s in
                    let on = current?.near(s.color) == true
                    Button { pick(s.color) } label: { bubble(s.color.color, on: on) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(loc(s.name))
                        .accessibilityAddTraits(on ? .isSelected : [])
                }
                any
            }
        }
        .padding(.horizontal, 20)
        .padding(.top, 18)
    }

    /// Any other color: opens the color menu. Its middle shows the default when that is one of those.
    private var any: some View {
        let own = current.flatMap { c in GifColors.presets.contains { $0.color.near(c) } ? nil : c }
        let rainbow = AngularGradient(colors: (0...12).map { Color(hue: Double($0) / 12, saturation: 0.75, brightness: 0.95) },
                                      center: .center)
        return Button { mixing = current ?? GifColors.unpicked(sticker) } label: {
            bubble(rainbow, on: own != nil)
                .overlay { if let own { Circle().fill(own.color).padding(11) } }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(loc("Another color"))
        .accessibilityAddTraits(own != nil ? .isSelected : [])
    }

    private func bubble<S: ShapeStyle>(_ fill: S, on: Bool) -> some View {
        Circle().fill(fill)
            .frame(width: 48, height: 48)
            .overlay(Circle().strokeBorder(on ? Theme.accent : Color.white.opacity(0.25), lineWidth: on ? 3.5 : 1))
            .contentShape(Circle())
    }
}

/// iPad sheets float in the middle and don't know heights: the window is as big as what is in it.
private struct PadWindow: ViewModifier {
    let height: CGFloat

    func body(content: Content) -> some View {
        if Device.pad {
            content.frame(minWidth: 420, idealWidth: 420, maxWidth: .infinity, minHeight: height, idealHeight: height).presentationSizing(.fitted)
        } else {
            content
        }
    }
}
