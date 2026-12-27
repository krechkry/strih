import SwiftUI
import UIKit

extension RGBA {
    var color: Color { Color(red: r, green: g, blue: b) }

    /// Hue, saturation, brightness (0...1) to a color.
    static func hsb(_ h: Double, _ s: Double, _ v: Double) -> RGBA {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        UIColor(hue: CGFloat(min(max(h, 0), 0.9999)), saturation: CGFloat(s), brightness: CGFloat(v), alpha: 1)
            .getRed(&r, green: &g, blue: &b, alpha: &a)
        return RGBA(r: Double(r), g: Double(g), b: Double(b))
    }

    var hsbValues: (h: Double, s: Double, b: Double) {
        var h: CGFloat = 0, s: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        UIColor(red: r, green: g, blue: b, alpha: 1).getHue(&h, saturation: &s, brightness: &v, alpha: &a)
        return (Double(h), Double(s), Double(v))
    }

    var hex: String {
        func c(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "#%02X%02X%02X", c(r), c(g), c(b))
    }

    /// "#RRGGBB", "RRGGBB" or "#RGB".
    init?(hex: String) {
        var t = hex.trimmingCharacters(in: .whitespaces).uppercased()
        if t.hasPrefix("#") { t.removeFirst() }
        if t.count == 3 { t = t.map { "\($0)\($0)" }.joined() }
        guard t.count == 6, let v = Int(t, radix: 16) else { return nil }
        self.init(r: Double((v >> 16) & 0xFF) / 255, g: Double((v >> 8) & 0xFF) / 255, b: Double(v & 0xFF) / 255)
    }
}

/// Starts picking a color off the video in the preview (set by the editor; nil where there is no preview).
struct StartEyedropperKey: EnvironmentKey {
    static let defaultValue: ((@escaping (RGBA) -> Void) -> Void)? = nil
}

extension EnvironmentValues {
    var startEyedropper: ((@escaping (RGBA) -> Void) -> Void)? {
        get { self[StartEyedropperKey.self] }
        set { self[StartEyedropperKey.self] = newValue }
    }
}

/// How tall the panel a menu opens from is (color and font menus never reach higher, so the video stays in view).
struct PanelHeightKey: EnvironmentKey {
    static let defaultValue: CGFloat = 470
}

extension EnvironmentValues {
    var panelHeight: CGFloat {
        get { self[PanelHeightKey.self] }
        set { self[PanelHeightKey.self] = newValue }
    }
}

/// Your colors, shared by every color control (newest first). They start as the quick colors.
enum FavoriteColors {
    static let key = "favoriteColors"
    static let most = 18
    static var startRaw: String { encode(RGBA.palette) }

    static func decode(_ raw: String) -> [RGBA] {
        raw.split(separator: ";").compactMap { RGBA(hex: String($0)) }
    }

    /// `had`: how many there were (two devices' colors together can be over the limit, those stay).
    static func encode(_ colors: [RGBA], had: Int = 0) -> String { colors.prefix(max(most, had)).map(\.hex).joined(separator: ";") }
}

/// Every color control in the app: the color you have as a bubble (tap it for the color menu), the eyedropper,
/// and your colors to pick with one tap.
struct ColorControl: View {
    let current: RGBA
    /// Offered instead of your colors (the drawn GIFs, iOS 1.6 14). The color menu keeps your colors, without lime.
    var swatches: [GifSwatch]? = nil
    /// A color picked (one undo step).
    let set: (RGBA) -> Void
    /// While a slider in the color menu moves (optional: without it the color is set when the slider is let go).
    var began: (() -> Void)? = nil
    var live: ((RGBA) -> Void)? = nil
    var ended: (() -> Void)? = nil

    @Environment(\.startEyedropper) private var startEyedropper
    @Environment(\.panelHeight) private var panelHeight
    @AppStorage(FavoriteColors.key) private var favoritesRaw = FavoriteColors.startRaw
    @State private var menu = false

    var body: some View {
        HStack(spacing: 10) {
            Button { menu = true } label: {
                Circle().fill(current.color)
                    .frame(width: 40, height: 40)
                    .overlay(Circle().strokeBorder(.white.opacity(0.9), lineWidth: 2.5))
                    .padding(3)
                    .overlay(Circle().strokeBorder(.white.opacity(0.2), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(loc("Color"))
            if let start = startEyedropper {
                Button { start { c in set(c) } } label: { EyedropperIcon() }
                    .buttonStyle(.plain)
                    .accessibilityLabel(loc("Pick a color from the video"))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    if let swatches {
                        ForEach(swatches) { s in
                            quick(s.color)
                                .accessibilityLabel(loc(s.name))
                                .accessibilityAddTraits(s.color.near(current) ? .isSelected : [])
                        }
                    } else {
                        ForEach(FavoriteColors.decode(favoritesRaw), id: \.hex) { c in quick(c) }
                    }
                }
                .padding(.vertical, 4)
                .padding(.leading, 4)
            }
        }
        .panelMenu(isPresented: $menu, height: panelHeight) {
            ColorMenu(current: current, set: set, began: began, live: live, ended: ended, eyedropper: eyedropperAction,
                      offersLime: swatches == nil)
        }
    }

    /// A color to pick with one tap.
    private func quick(_ c: RGBA) -> some View {
        let on = c.near(current)
        return Button { set(c) } label: {
            Circle().fill(c.color)
                .frame(width: 30, height: 30)
                .overlay(Circle().strokeBorder(on ? Theme.accent : Color.white.opacity(0.25), lineWidth: on ? 3 : 1))
        }
        .buttonStyle(.plain)
    }

    /// Closes the menu, then picks off the video.
    private var eyedropperAction: (() -> Void)? {
        guard let start = startEyedropper else { return nil }
        let set = self.set
        return {
            menu = false
            start { c in set(c) }
        }
    }
}

/// The eyedropper in its round button, as everywhere in the app.
struct EyedropperIcon: View {
    var size: CGFloat = 40

    var body: some View {
        Image(systemName: "eyedropper")
            .font(.system(size: size * 0.42, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Theme.panel2, in: Circle())
    }
}

/// The color menu: the hex code with the color you have in a big pill and the eyedropper, your colors (+ saves
/// the color you have, hold one to remove it), and hue, saturation and brightness on the app's sliders, each
/// track showing what every position gives.
struct ColorMenu: View {
    let current: RGBA
    let set: (RGBA) -> Void
    var began: (() -> Void)?
    var live: ((RGBA) -> Void)?
    var ended: (() -> Void)?
    /// Closes the menu and picks a color off the video (nil without a preview).
    var eyedropper: (() -> Void)?
    /// The drawn GIFs don't offer lime (iOS 1.6 14).
    var offersLime = true

    @Environment(\.dismiss) private var dismiss
    @Environment(\.closeMenu) private var closeMenu
    @AppStorage(FavoriteColors.key) private var favoritesRaw = FavoriteColors.startRaw
    @State private var h = 0.0
    @State private var s = 0.0
    @State private var b = 1.0
    @State private var hexText = ""
    @State private var sliding = false
    @FocusState private var hexFocused: Bool

    private var color: RGBA { RGBA.hsb(h, s, b) }
    private var favorites: [RGBA] { FavoriteColors.decode(favoritesRaw) }
    private var shown: [RGBA] { offersLime ? favorites : favorites.filter { !$0.near(.lime) } }

    var body: some View {
        ScrollView {
            PanelStack(spacing: 16, span: 1) {
                HStack(spacing: 10) {
                    Text("Color").font(.title3.weight(.heavy))
                    Spacer()
                    EndButton(end: .done) { if let closeMenu { closeMenu() } else { dismiss() } }
                }
                HStack(spacing: 10) {
                    TextField("#FFFFFF", text: $hexText)
                        .font(.body.weight(.semibold))
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .focused($hexFocused)
                        .submitLabel(.done)
                        .onSubmit(applyHex)
                        .padding(.horizontal, 14).frame(height: 46)
                        .background(Theme.panel2, in: RoundedRectangle(cornerRadius: 12))
                    // the color you have, big
                    RoundedRectangle(cornerRadius: 14).fill(color.color)
                        .frame(width: 76, height: 46)
                        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.white.opacity(0.85), lineWidth: 2))
                    if let eyedropper {
                        Button(action: eyedropper) { EyedropperIcon(size: 46) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(loc("Pick a color from the video"))
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text("My colors").font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
                    HStack(spacing: 8) {
                        Button(action: saveCurrent) {
                            Image(systemName: "plus").font(.system(size: 20, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(loc("Save this color"))
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(shown, id: \.hex) { c in
                                    bubble(c)
                                        .contextMenu {
                                            Button(role: .destructive) { remove(c) } label: { Label("Remove", systemImage: "trash") }
                                        }
                                }
                            }
                            .padding(.vertical, 4)
                        }
                    }
                }
                PanelBreak()
                slider("Hue", value: $h,
                       track: (0...12).map { Color(hue: min(Double($0) / 12, 0.999), saturation: 1, brightness: 1) })
                slider("Saturation", value: $s, track: [RGBA.hsb(h, 0, b).color, RGBA.hsb(h, 1, b).color])
                slider("Brightness", value: $b, track: [.black, RGBA.hsb(h, s, 1).color])
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { load(current) }
        .onChange(of: current) { _, c in if !sliding && !c.near(color) { load(c) } }
    }

    private func load(_ c: RGBA) {
        let v = c.hsbValues
        // a gray has no hue of its own: keep the one the slider had
        if v.s > 0.001 && v.b > 0.001 { h = v.h }
        s = v.s
        b = v.b
        hexText = c.hex
    }

    private func bubble(_ c: RGBA) -> some View {
        let on = c.near(current)
        return Button { pick(c) } label: {
            Circle().fill(c.color)
                .frame(width: 32, height: 32)
                .overlay(Circle().strokeBorder(on ? Theme.accent : Color.white.opacity(0.25), lineWidth: on ? 3 : 1))
        }
        .buttonStyle(.plain)
    }

    private func pick(_ c: RGBA) {
        load(c)
        set(c)
    }

    private func applyHex() {
        if let c = RGBA(hex: hexText) {
            pick(c)
        } else {
            hexText = color.hex
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        }
    }

    private func saveCurrent() {
        var f = favorites
        f.removeAll { $0.near(current) }
        f.insert(current, at: 0)
        favoritesRaw = FavoriteColors.encode(f, had: favorites.count)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func remove(_ c: RGBA) {
        favoritesRaw = FavoriteColors.encode(favorites.filter { !$0.near(c) }, had: favorites.count)
    }

    /// The app's own slider, its track showing the color each position gives.
    private func slider(_ title: String, value: Binding<Double>, track: [Color]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(loc(title)).font(.subheadline.weight(.bold)).foregroundStyle(Theme.muted)
            BSlider(value: Binding(get: { value.wrappedValue }, set: { v in
                value.wrappedValue = v
                hexText = color.hex
                live?(color)
            }), in: 0...1, onEditingChanged: { editing in
                if editing {
                    sliding = true
                    began?()
                } else {
                    sliding = false
                    if live != nil { ended?() } else { set(color) }
                }
            })
            .track(track)
        }
    }
}
