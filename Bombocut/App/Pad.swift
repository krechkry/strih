import SwiftUI
import UIKit

/// Something with a keyboard of its own is up over a panel: a Files picker, or the search in Fonts. That keyboard isn't
/// the panel's, so the panel doesn't shrink for it.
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
    /// `tall`: the menu can be pulled up to nearly the whole screen by its handle and title (Fonts), and is while true.
    func panelMenu<M: View>(isPresented: Binding<Bool>, height: CGFloat, tall: Binding<Bool>? = nil,
                            @ViewBuilder menu: @escaping () -> M) -> some View {
        modifier(PanelMenu(isPresented: isPresented, height: height, tall: tall, menu: menu))
    }
}

private struct PanelMenu<M: View>: ViewModifier {
    @Binding var isPresented: Bool
    let height: CGFloat
    let tall: Binding<Bool>?
    let menu: () -> M

    func body(content: Content) -> some View {
        if Device.pad {
            // iPad: the menu covers the panel it opened from (the bottom half, like the iPhone sheet), drawn by the
            // panel itself (`panelMenuHost`); an iPad sheet would float in the middle, over the video
            content.preference(key: PanelMenuKey.self, value: isPresented ? PanelMenuItem(view: AnyView(
                menu().environment(\.closeMenu, { isPresented = false })
            ), tall: tall, close: { isPresented = false }) : nil)
        } else {
            content.sheet(isPresented: $isPresented) { sheetStyle(menu()) }
        }
    }

    @ViewBuilder
    private func sheetStyle<V: View>(_ v: V) -> some View {
        let small = PresentationDetent.height(height)
        Group {
            if let tall {
                v.presentationDetents([small, .large], selection: Binding(
                    get: { tall.wrappedValue ? .large : small }, set: { tall.wrappedValue = $0 == .large }))
                    // the list scrolls in both sizes, the handle and the title pull the window
                    .presentationContentInteraction(.scrolls)
            } else {
                v.presentationDetents([small])
            }
        }
            .presentationBackgroundInteraction(.enabled(upThrough: .height(height)))
            .presentationBackground(Theme.panel)
            .presentationCornerRadius(24)
            .presentationDragIndicator(.visible)
    }
}

/// An open menu (iPad), handed up to the panel that shows it.
struct PanelMenuItem: Equatable {
    let view: AnyView
    var tall: Binding<Bool>?
    var close: () -> Void = {}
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
                Group {
                    if let tall = item.tall {
                        TallMenu(view: item.view, tall: tall, close: item.close)
                    } else {
                        item.view
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                            .menuBackground()
                    }
                }
                .transition(.move(edge: .bottom))
            }
        }
    }

    fileprivate func menuBackground() -> some View {
        background(
            UnevenRoundedRectangle(topLeadingRadius: 24, topTrailingRadius: 24)
                .fill(Theme.panel)
                .shadow(color: .black.opacity(0.45), radius: 16, y: -2)
                .ignoresSafeArea(.container, edges: .bottom)
        )
    }

    /// Pulls the menu it is in up and down (iPad; on iPhone the sheet does that by itself).
    func pullsMenu() -> some View { modifier(PullsMenu()) }
}

/// What a pull on a menu's handle or title does.
struct MenuPull {
    let moved: (CGFloat) -> Void
    let ended: (CGFloat, CGFloat) -> Void

    enum End: Equatable { case tall, small, close }

    /// Where a menu ends up after a pull (down is positive), `flung` with the speed it was let go at.
    static func end(tall: Bool, moved: CGFloat, flung: CGFloat) -> End {
        if tall { return moved > 60 || flung > 150 ? .small : .tall }
        if moved < -50 || flung < -120 { return .tall }
        return moved > 60 || flung > 150 ? .close : .small
    }
}

private struct MenuPullKey: EnvironmentKey {
    static let defaultValue: MenuPull? = nil
}

extension EnvironmentValues {
    fileprivate var menuPull: MenuPull? {
        get { self[MenuPullKey.self] }
        set { self[MenuPullKey.self] = newValue }
    }
}

private struct PullsMenu: ViewModifier {
    @Environment(\.menuPull) private var pull

    func body(content: Content) -> some View {
        content
            .contentShape(Rectangle())
            // global space: the menu moves under the finger
            .gesture(DragGesture(minimumDistance: 6, coordinateSpace: .global)
                .onChanged { pull?.moved($0.translation.height) }
                .onEnded { pull?.ended($0.translation.height, $0.predictedEndTranslation.height) },
                     including: pull == nil ? .subviews : .all)
    }
}

/// iPad: a menu over its panel that can be pulled up over the video, like a sheet with two sizes on iPhone.
private struct TallMenu: View {
    let view: AnyView
    @Binding var tall: Bool
    let close: () -> Void
    @State private var pulled: CGFloat = 0

    var body: some View {
        GeometryReader { g in
            let small = g.size.height
            let big = max(small, (Device.window.height * 0.92).rounded())
            let base = tall ? big : small
            let height = min(max(base - pulled, small), big)
            view
                .environment(\.menuPull, pull)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                .overlay(alignment: .top) { handle }
                .frame(width: g.size.width, height: height)
                .menuBackground()
                // from the panel's bottom up; pulled under its small size it goes down with the finger
                .offset(y: small - height + max(0, pulled - (base - small)))
        }
    }

    private var pull: MenuPull {
        MenuPull(moved: { pulled = $0 }, ended: { moved, flung in
            let end = MenuPull.end(tall: tall, moved: moved, flung: flung)
            withAnimation(.spring(duration: 0.32, bounce: 0.08)) {
                pulled = 0
                if end == .close { close() } else { tall = end == .tall }
            }
        })
    }

    private var handle: some View {
        Capsule().fill(.white.opacity(0.3)).frame(width: 38, height: 5)
            .frame(width: 160, height: 20)
            .pullsMenu()
            .environment(\.menuPull, pull)
            .accessibilityElement()
            .accessibilityLabel(loc("Window size"))
            .accessibilityValue(loc(tall ? "Large" : "Small"))
            .accessibilityAdjustableAction { way in
                withAnimation(.spring(duration: 0.32, bounce: 0.08)) { tall = way == .increment }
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
        for r in 0..<head {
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
