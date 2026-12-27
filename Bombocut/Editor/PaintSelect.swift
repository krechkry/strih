import SwiftUI

/// Photos-style drag selection: start on an item, move across the scroll direction to begin, then drag
/// over other items and they all get selected (or all unselected, if the first one was selected).
/// A drag along the scroll direction is left to the scroll view: the timeline scrolls while picking just as it
/// does the rest of the time (iOS 1.5.2 33). A SwiftUI DragGesture inside a scroll view stops it from scrolling
/// on iOS 18, so the drag is a UIKit pan that only begins when the finger goes across.
/// Hold, then slide (iOS 1.5.2 33, Krystof: tiny clips are hard to hit one by one): hold a finger on an item until
/// it buzzes, then slide along the list and every item it passes gets picked (a hold never unpicks). Near the
/// screen's edge the list slides on by itself (`finger` tells where the finger is, `scrollX` how far it went).
struct PaintSelect<ID: Hashable>: ViewModifier {
    let ids: [ID]
    @Binding var selection: Set<ID>
    @Binding var painting: Bool
    let axis: Axis                                  // the scroll direction of the list
    let index: (CGPoint) -> Int?                    // item under a point, in the view's own space
    var canSelect: (ID) -> Bool = { _ in true }
    /// How far the list is scrolled along its axis: a held finger stays put on screen while it slides.
    var scrollX: CGFloat = 0
    /// The held finger on screen (window, along the axis), nil when nothing is held.
    var finger: Binding<CGFloat?>? = nil
    /// The hold let go (the tap that ends it must not toggle the item again).
    var onHoldEnd: () -> Void = {}

    @State private var anchor: Int?
    @State private var target = true
    @State private var base: Set<ID> = []
    @State private var holding = false
    @State private var last: (at: CGPoint, scroll: CGFloat)?

    func body(content: Content) -> some View {
        content
            .gesture(PaintPan(axis: axis, enabled: !holding, changed: changed))
            .gesture(HoldPaint(axis: axis, changed: held))
            .onChange(of: scrollX) { _, s in
                // the list slid under a finger that holds still: the item under it changed
                guard holding, let l = last else { return }
                let d = s - l.scroll
                paint(to: axis == .horizontal ? CGPoint(x: l.at.x + d, y: l.at.y) : CGPoint(x: l.at.x, y: l.at.y + d))
            }
    }

    private func changed(_ phase: ClipTile.TrimPhase, start: CGPoint, here: CGPoint) {
        guard !holding else { return }
        switch phase {
        case .began:
            anchor = nil
            guard let i = index(start), i < ids.count, canSelect(ids[i]) else { return }
            anchor = i
            target = !selection.contains(ids[i])
            base = selection
            painting = true
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            paint(to: here)
        case .changed:
            paint(to: here)
        case .ended:
            anchor = nil
            painting = false
        }
    }

    private func held(_ phase: ClipTile.TrimPhase, here: CGPoint, screen: CGFloat) {
        switch phase {
        case .began:
            guard let i = index(here), i < ids.count else { return }
            anchor = i
            target = true
            base = selection
            holding = true
            painting = true
            last = (here, scrollX)
            finger?.wrappedValue = screen
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            paint(to: here)
        case .changed:
            guard holding else { return }
            last = (here, scrollX)
            finger?.wrappedValue = screen
            paint(to: here)
        case .ended:
            guard holding else { return }
            anchor = nil
            holding = false
            painting = false
            last = nil
            finger?.wrappedValue = nil
            onHoldEnd()
        }
    }

    private func paint(to p: CGPoint) {
        guard let a = anchor, let j = index(p), j < ids.count else { return }
        var s = base
        for k in min(a, j)...max(a, j) where canSelect(ids[k]) {
            if target { s.insert(ids[k]) } else { s.remove(ids[k]) }
        }
        if s != selection {
            selection = s
            UISelectionFeedbackGenerator().selectionChanged()
        }
    }
}

/// The hold behind `PaintSelect`: a finger resting on an item for a moment (a quick swipe still scrolls).
struct HoldPaint: UIGestureRecognizerRepresentable {
    let axis: Axis
    let changed: (_ phase: ClipTile.TrimPhase, _ here: CGPoint, _ screen: CGFloat) -> Void

    final class Coordinator {}

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let g = UILongPressGestureRecognizer()
        g.minimumPressDuration = 0.3
        g.allowableMovement = 10
        return g
    }

    func handleUIGestureRecognizerAction(_ g: UILongPressGestureRecognizer, context: Context) {
        let here = context.converter.localLocation
        let w = g.location(in: g.view?.window)
        let screen = axis == .horizontal ? w.x : w.y
        switch g.state {
        case .began: changed(.began, here, screen)
        case .changed: changed(.changed, here, screen)
        case .ended, .cancelled, .failed: changed(.ended, here, screen)
        default: break
        }
    }
}

/// The pan behind `PaintSelect`: it begins only for a move across the scroll direction, so a sideways drag on
/// the timeline (and a tap) never reaches it and the scroll view gets it as usual.
struct PaintPan: UIGestureRecognizerRepresentable {
    let axis: Axis
    /// Off while a hold paints (the hold has the finger).
    var enabled = true
    let changed: (_ phase: ClipTile.TrimPhase, _ start: CGPoint, _ here: CGPoint) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let axis: Axis
        var start = CGPoint.zero
        init(axis: Axis) { self.axis = axis }

        func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
            guard let p = g as? UIPanGestureRecognizer else { return false }
            let v = p.velocity(in: p.view), t = p.translation(in: p.view)
            if axis == .horizontal {
                return abs(v.y) > abs(v.x) * 1.5 && abs(t.y) > abs(t.x) * 1.2
            }
            return abs(v.x) > abs(v.y) * 1.5 && abs(t.x) > abs(t.y) * 1.2
        }

        /// Other drags on the clips (the swipe up that lifts a clip) don't block it; the scroll view's own pan does.
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !(other.view is UIScrollView)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator(axis: axis) }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let g = UIPanGestureRecognizer()
        g.maximumNumberOfTouches = 1
        g.delegate = context.coordinator
        g.isEnabled = enabled
        return g
    }

    func updateUIGestureRecognizer(_ g: UIPanGestureRecognizer, context: Context) {
        if g.isEnabled != enabled { g.isEnabled = enabled }
    }

    func handleUIGestureRecognizerAction(_ g: UIPanGestureRecognizer, context: Context) {
        let here = context.converter.localLocation
        let t = g.translation(in: g.view)
        switch g.state {
        case .began:
            context.coordinator.start = CGPoint(x: here.x - t.x, y: here.y - t.y)
            changed(.began, context.coordinator.start, here)
        case .changed:
            changed(.changed, context.coordinator.start, here)
        default:
            changed(.ended, context.coordinator.start, here)
        }
    }
}

extension View {
    /// Only attached while selecting (nothing extra on the timeline the rest of the time).
    @ViewBuilder
    func paintSelect<ID: Hashable>(enabled: Bool, ids: [ID], selection: Binding<Set<ID>>, painting: Binding<Bool>, axis: Axis,
                                   scrollX: CGFloat = 0, finger: Binding<CGFloat?>? = nil, onHoldEnd: @escaping () -> Void = {},
                                   canSelect: @escaping (ID) -> Bool = { _ in true },
                                   index: @escaping (CGPoint) -> Int?) -> some View {
        if enabled {
            modifier(PaintSelect(ids: ids, selection: selection, painting: painting, axis: axis, index: index, canSelect: canSelect,
                                 scrollX: scrollX, finger: finger, onHoldEnd: onHoldEnd))
        } else {
            self
        }
    }
}

/// A labelled on / off switch in the app's lime.
struct OnOffRow: View {
    let title: String
    var subtitle: String? = nil
    let isOn: Bool
    let set: (Bool) -> Void
    @Environment(\.switchNotes) private var notes

    var body: some View {
        Toggle(isOn: Binding(get: { isOn }, set: set)) {
            VStack(alignment: .leading, spacing: 2) {
                Text(loc(title)).font(.body.weight(.semibold))
                if notes, let subtitle {
                    Text(loc(subtitle)).font(.caption.weight(.semibold)).foregroundStyle(Theme.muted)
                }
            }
        }
        .tint(Theme.accent)
    }
}
