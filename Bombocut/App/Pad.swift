import SwiftUI
import UIKit

/// A Files picker opened from inside a panel is up (its search keyboard isn't the panel's).
enum FilesPicker {
    static var open = false
}

/// iPad: the same layout as on iPhone (portrait first), with a few things sized for the bigger screen.
@MainActor
enum Device {
    static let pad = UIDevice.current.userInterfaceIdiom == .pad
    /// The Mac (Mac Catalyst). `pad` is true there too: the Mac runs the iPad layout, plus what's Mac-only.
    static let mac: Bool = {
        #if targetEnvironment(macCatalyst)
        return true
        #else
        return false
        #endif
    }()

    /// The app window's size (on iPad it can be smaller than the screen: Split View, Stage Manager, windows).
    static var window: CGSize {
        let scenes: [UIWindowScene] = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let active: UIWindowScene? = scenes.first { $0.activationState == .foregroundActive }
        guard let scene = active ?? scenes.first else { return CGSize(width: 393, height: 852) }
        let key: UIWindow? = scene.windows.first { $0.isKeyWindow }
        guard let w = key ?? scene.windows.first else { return scene.screen.bounds.size }
        return w.bounds.size
    }

    /// Grid columns: `count` across on iPhone; on iPad as many as fit at about `padMin` points each, so tiles
    /// keep their size on the wide screen.
    static func grid(_ count: Int, spacing: CGFloat, padMin: CGFloat) -> [GridItem] {
        if pad { return [GridItem(.adaptive(minimum: padMin), spacing: spacing)] }
        return Array(repeating: GridItem(.flexible(), spacing: spacing), count: count)
    }

    /// How much of the app window the keyboard covers (its frame comes in screen coordinates).
    static func keyboardOverlap(_ frame: CGRect) -> CGFloat {
        let scene = UIApplication.shared.connectedScenes.first as? UIWindowScene
        guard let w = scene?.windows.first(where: { $0.isKeyWindow }) ?? scene?.windows.first else {
            let h = scene?.screen.bounds.height ?? frame.maxY
            return max(0, h - frame.minY)
        }
        let inScreen = w.convert(w.bounds, to: w.screen.coordinateSpace)
        return max(0, inScreen.maxY - frame.minY)
    }
}

/// iPhone SE and mini (375 points wide, or 320 with Display Zoom): with a larger text size from Settings the
/// editor's top bar, tool labels and panel tabs got cut off. There the app's text stops growing at the standard
/// size (smaller sizes still apply). Bigger iPhones and iPad keep the user's text size exactly as before.
private struct SmallScreenText: ViewModifier {
    @State private var small = false

    func body(content: Content) -> some View {
        let pad = Device.pad
        return content
            .dynamicTypeSize(small ? DynamicTypeSize.xSmall...DynamicTypeSize.large
                                   : DynamicTypeSize.xSmall...DynamicTypeSize.accessibility5)
            .onGeometryChange(for: Bool.self, of: { g in
                // the whole window (safe areas included), so a big iPhone turned sideways doesn't count as small
                let w = g.size.width + g.safeAreaInsets.leading + g.safeAreaInsets.trailing
                let h = g.size.height + g.safeAreaInsets.top + g.safeAreaInsets.bottom
                return !pad && min(w, h) > 0 && min(w, h) < 380
            }) { small = $0 }
    }
}

extension View {
    /// Text on the smallest iPhones stays at the standard size at most, so everything fits (see SmallScreenText).
    func smallScreenText() -> some View { modifier(SmallScreenText()) }

    /// Lists and text pages keep a comfortable width on a wide iPad screen (no change on iPhone).
    func readableWidth(_ most: CGFloat = 680) -> some View {
        frame(maxWidth: most).frame(maxWidth: .infinity)
    }

    /// A menu that opens from a panel (color, fonts). iPhone: a sheet exactly as tall as the panel, so the video
    /// stays in view. iPad: a popover of that height next to what opened it (a narrow iPad window gets the sheet).
    func panelMenu<M: View>(isPresented: Binding<Bool>, height: CGFloat, @ViewBuilder menu: @escaping () -> M) -> some View {
        modifier(PanelMenu(isPresented: isPresented, height: height, menu: menu))
    }
}

private struct PanelMenu<M: View>: ViewModifier {
    @Binding var isPresented: Bool
    let height: CGFloat
    let menu: () -> M

    func body(content: Content) -> some View {
        if Device.pad {
            // iPad: the menu covers the panel it opened from (the bottom half, like the iPhone sheet), drawn by the
            // panel itself (`panelMenuHost`); an iPad sheet would float in the middle, over the video
            content.preference(key: PanelMenuKey.self, value: isPresented ? PanelMenuItem(view: AnyView(
                menu().environment(\.closeMenu, { isPresented = false })
            )) : nil)
        } else {
            content.sheet(isPresented: $isPresented) { sheetStyle(menu()) }
        }
    }

    private func sheetStyle<V: View>(_ v: V) -> some View {
        v.presentationDetents([.height(height)])
            .presentationBackgroundInteraction(.enabled(upThrough: .height(height)))
            .presentationBackground(Theme.panel)
            .presentationCornerRadius(24)
            .presentationDragIndicator(.visible)
    }
}

/// An open menu (iPad), handed up to the panel that shows it.
struct PanelMenuItem: Equatable {
    let view: AnyView
    // a new value every time the menu's content changes, so the panel always shows the current one
    private let stamp = UUID()
    static func == (a: Self, b: Self) -> Bool { a.stamp == b.stamp }
}

struct PanelMenuKey: PreferenceKey {
    static let defaultValue: PanelMenuItem? = nil
    static func reduce(value: inout PanelMenuItem?, nextValue: () -> PanelMenuItem?) {
        if value == nil { value = nextValue() }
    }
}

private struct CloseMenuKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    /// Closes a menu shown inside its panel (iPad). Nil in a real sheet, which closes with `dismiss`.
    var closeMenu: (() -> Void)? {
        get { self[CloseMenuKey.self] }
        set { self[CloseMenuKey.self] = newValue }
    }
}

extension View {
    /// The panel shows a menu opened from inside it (iPad), covering the panel from edge to edge.
    func panelMenuHost() -> some View {
        overlayPreferenceValue(PanelMenuKey.self) { item in
            if let item {
                item.view
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .background(
                        UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                            .fill(Theme.panel)
                            .shadow(color: .black.opacity(0.45), radius: 16, y: -2)
                            .ignoresSafeArea(.container, edges: .bottom)
                    )
                    .transition(.move(edge: .bottom))
            }
        }
    }
}

/// A panel's rows. In a wide iPad window (landscape) they split into two columns, so long panels need no
/// scrolling; everywhere else they stack like a VStack (leading). The first `span` rows (tabs, a title) stay
/// across the full width. Where the columns split is fixed by the panel: rows after a `PanelBreak()` go to the
/// right column, so a row appearing or growing (an outline width, a shadow turned on) only grows its own column and
/// nothing jumps across. Without a break the rows are balanced by height (a column never ends on a short label).
struct PanelStack: Layout {
    var spacing: CGFloat = 16
    var span = 0
    var gap: CGFloat = 36
    /// Room needed for two columns (an iPad in landscape; never an iPhone or a portrait iPad).
    static let wide: CGFloat = 1000

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w: CGFloat = proposal.width ?? 360
        return arrange(w, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let a = arrange(bounds.width, subviews)
        for (i, f) in a.frames.enumerated() {
            let at = CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY)
            subviews[i].place(at: at, anchor: .topLeading, proposal: ProposedViewSize(width: f.width, height: f.height))
        }
    }

    private func height(_ v: LayoutSubview, _ w: CGFloat) -> CGFloat {
        v.sizeThatFits(ProposedViewSize(width: w, height: nil)).height
    }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        var frames = [CGRect](repeating: .zero, count: subviews.count)
        // the rows (a break takes no room and splits the columns)
        var rows: [Int] = []
        var breakAt: Int?
        for i in subviews.indices {
            if subviews[i][PanelBreakKey.self] {
                if breakAt == nil { breakAt = rows.count }
            } else {
                rows.append(i)
            }
        }
        var y: CGFloat = 0
        let n = rows.count
        let head = width >= Self.wide ? min(span, n) : n
        // Mac (block 30, 25b P-1): two slider rows one under the other always get the same small gap, so rows
        // sit 28 + 4 points apart in every panel, whatever the panel's own spacing is
        let sizeFactor = MacSize(rawValue: UserDefaults.standard.string(forKey: MacSize.key) ?? "")?.factor ?? 1
        let tight: CGFloat = Device.mac ? (4 * MacMetrics.toCode * sizeFactor).rounded() : spacing
        for r in 0..<head {
            if r > 0 && subviews[rows[r]][MacRowKey.self] && subviews[rows[r - 1]][MacRowKey.self] {
                y += tight - spacing
            }
            let h = height(subviews[rows[r]], width)
            frames[rows[r]] = CGRect(x: 0, y: y, width: width, height: h)
            y += h + spacing
        }
        if head == n {
            let total: CGFloat = n > 0 ? y - spacing : 0
            return (frames, CGSize(width: width, height: max(0, total)))
        }
        let cw: CGFloat = (width - gap) / 2
        let hs: [CGFloat] = (head..<n).map { height(subviews[rows[$0]], cw) }
        let m = hs.count
        let split = breakAt.map { min(max($0 - head, 0), m) } ?? balanced(hs)
        var ly = y
        var ry = y
        let rx: CGFloat = cw + gap
        for j in 0..<m {
            if j < split {
                frames[rows[head + j]] = CGRect(x: 0, y: ly, width: cw, height: hs[j])
                ly += hs[j] + spacing
            } else {
                frames[rows[head + j]] = CGRect(x: rx, y: ry, width: cw, height: hs[j])
                ry += hs[j] + spacing
            }
        }
        let bottom: CGFloat = max(ly, ry) - spacing
        return (frames, CGSize(width: width, height: max(0, bottom)))
    }

    /// No break: split where the taller column is shortest.
    private func balanced(_ hs: [CGFloat]) -> Int {
        let m = hs.count
        var best = m
        var bestH = CGFloat.infinity
        for k in 1...m {
            if k < m && hs[k - 1] < 28 { continue }           // keep a label with the row it labels
            let left: CGFloat = hs[0..<k].reduce(0, +) + spacing * CGFloat(k - 1)
            let right: CGFloat = k < m ? hs[k...].reduce(0, +) + spacing * CGFloat(m - k - 1) : 0
            let tallest: CGFloat = max(left, right)
            if tallest < bestH { bestH = tallest; best = k }
        }
        return best
    }
}

/// In a `PanelStack`: the rows after it go to the right column on a wide iPad. Takes no room anywhere.
struct PanelBreak: View {
    var body: some View {
        Color.clear.frame(width: 0, height: 0).layoutValue(key: PanelBreakKey.self, value: true)
    }
}

private struct PanelBreakKey: LayoutValueKey {
    static let defaultValue = false
}

/// Mac: a slider row (`MacSliderRow`), so `PanelStack` puts the next one right under it.
struct MacRowKey: LayoutValueKey {
    static let defaultValue = false
}

/// iPhone stays in portrait; full screen playback of a horizontal video may turn sideways with the phone, and
/// leaving full screen turns it back. iPad: every orientation, always.
@MainActor
enum Orientation {
    static private(set) var mask: UIInterfaceOrientationMask = Device.pad ? .all : .portrait

    static func allowLandscape(_ on: Bool) {
        guard !Device.pad else { return }
        let new: UIInterfaceOrientationMask = on ? [.portrait, .landscapeLeft, .landscapeRight] : .portrait
        guard new != mask else { return }
        mask = new
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        scene?.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        if !on { scene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait)) { _ in } }
    }
}

// MARK: The Mac's tall side panel

private struct PanelSideKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// Mac: the panel is the tall one beside the video. Panels show more at once there (what were tabs as headed
    /// sections one under the other, presets as a grid across the width, pills wrapping instead of a sideways
    /// strip). Always false on iPhone and iPad.
    var panelSide: Bool {
        get { self[PanelSideKey.self] }
        set { self[PanelSideKey.self] = newValue }
    }
}

extension Device {
    /// Grid columns in a panel: `sideCount` across the Mac's side panel, else the usual `grid`.
    static func panelGrid(_ count: Int, spacing: CGFloat, padMin: CGFloat, side: Bool, sideCount: Int) -> [GridItem] {
        if side { return Array(repeating: GridItem(.flexible(), spacing: spacing), count: sideCount) }
        return grid(count, spacing: spacing, padMin: padMin)
    }
}

/// One headed part of the Mac's side panel (what was a tab), with a quiet line above it. The heading is the one
/// every panel uses (block 25b, R-33): 13 points bold, a low row, Reset on the right when the section has one.
struct SideSection<Content: View>: View {
    let title: String
    var line = true
    var reset: (() -> Void)? = nil
    var canReset = true
    @ViewBuilder let content: () -> Content
    @Environment(\.mac) private var mac

    var body: some View {
        VStack(alignment: .leading, spacing: Device.mac ? mac.pt(6) : 14) {
            if line { Rectangle().fill(Theme.line).frame(height: 1).padding(.bottom, Device.mac ? mac.pt(2) : 4) }
            if Device.mac {
                MacSectionHeader(title: title, reset: reset, canReset: canReset)
            } else {
                Text(loc(title)).font(.pHeadline.weight(.heavy))
            }
            content()
        }
    }
}

/// Pills or tiles in a row: a sideways strip on iPhone and iPad, wrapping onto more lines on the Mac's side panel
/// so all of them are in view.
struct PillRow<Content: View>: View {
    var spacing: CGFloat = 8
    /// Room above and below the pills inside the strip (for a pill that grows a little).
    var inset: CGFloat = 0
    @ViewBuilder let content: () -> Content
    @Environment(\.panelSide) private var side

    var body: some View {
        if side {
            WrapStack(spacing: spacing) { content() }.padding(.vertical, inset)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: spacing) { content() }.padding(.vertical, inset)
            }
        }
    }
}

/// Views left to right, onto the next line when the width runs out (leading).
struct WrapStack: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(proposal.width ?? 360, subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let a = arrange(bounds.width, subviews)
        for (i, p) in a.points.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + p.x, y: bounds.minY + p.y), anchor: .topLeading,
                              proposal: .unspecified)
        }
    }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> (points: [CGPoint], size: CGSize) {
        var points: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, lineH: CGFloat = 0, widest: CGFloat = 0
        let gapY: CGFloat = lineSpacing ?? spacing
        for v in subviews {
            let s = v.sizeThatFits(.unspecified)
            if x > 0 && x + s.width > width {
                x = 0
                y += lineH + gapY
                lineH = 0
            }
            points.append(CGPoint(x: x, y: y))
            x += s.width + spacing
            lineH = max(lineH, s.height)
            widest = max(widest, x - spacing)
        }
        return (points, CGSize(width: min(widest, width), height: subviews.isEmpty ? 0 : y + lineH))
    }
}

/// Mac: Return (Enter) presses this button, the main one of a dialog, sheet or panel. Only on the Mac: on iPhone
/// and iPad a default button in an alert would also turn bold, and the look stays as it is there.
private struct MacDefaultAction: ViewModifier {
    func body(content: Content) -> some View {
        if Device.mac {
            content.keyboardShortcut(.defaultAction)
        } else {
            content
        }
    }
}

extension View {
    func macDefaultAction() -> some View { modifier(MacDefaultAction()) }
}
