import SwiftUI
import UIKit

/// Mac (docs/mac.md "Audit 1.5.2"): the mouse on the timeline the way desktop editors have it. A drag starts as soon as
/// the pointer moves (no holding first), edges can be grabbed without selecting, an empty spot draws a box.

/// A press of the main button that moves: begins after a few points, keeps where it was pressed. A right click (or
/// Control-click) never starts it, a click without moving is left to the tap.
final class MouseDragRecognizer: UIGestureRecognizer {
    /// How far the pointer has to move first (points).
    var slop: CGFloat = 4
    /// Where it was pressed, in the window.
    private(set) var press = CGPoint.zero
    /// Where the pointer is now, in the window.
    private(set) var here = CGPoint.zero
    private var touch: UITouch?

    var moved: CGSize { CGSize(width: here.x - press.x, height: here.y - press.y) }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        guard touch == nil, let t = touches.first else { return }
        if event.buttonMask.contains(.secondary) || event.modifierFlags.contains(.control) { state = .failed; return }
        touch = t
        press = t.location(in: nil)
        here = press
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = touch, touches.contains(t) else { return }
        here = t.location(in: nil)
        if state == .possible {
            if hypot(moved.width, moved.height) >= slop { state = .began }
        } else if state == .began || state == .changed {
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = touch, touches.contains(t) else { return }
        here = t.location(in: nil)
        state = state == .possible ? .failed : .ended
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = touch, touches.contains(t) else { return }
        state = state == .possible ? .failed : .cancelled
    }

    override func reset() {
        super.reset()
        touch = nil
    }
}

/// A drag on the clips' row: where it was pressed (in the row), how far it went and where the pointer is (in the row).
struct MacRowDrag: UIGestureRecognizerRepresentable {
    enum Phase { case began, changed, ended, cancelled }

    var enabled = true
    let changed: (_ phase: Phase, _ press: CGPoint, _ moved: CGSize, _ x: CGFloat) -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var press = CGPoint.zero
        // buttons and taps on the row keep working; the timeline's own scrub asks the model before it starts
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
            !(other is MouseDragRecognizer)
        }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> MouseDragRecognizer {
        let g = MouseDragRecognizer()
        g.cancelsTouchesInView = false
        g.delegate = context.coordinator
        g.isEnabled = enabled
        return g
    }

    func updateUIGestureRecognizer(_ g: MouseDragRecognizer, context: Context) {
        if g.isEnabled != enabled { g.isEnabled = enabled }
    }

    func handleUIGestureRecognizerAction(_ g: MouseDragRecognizer, context: Context) {
        let here = context.converter.localLocation, m = g.moved
        switch g.state {
        case .began:
            context.coordinator.press = CGPoint(x: here.x - m.width, y: here.y - m.height)
            changed(.began, context.coordinator.press, m, here.x)
        case .changed: changed(.changed, context.coordinator.press, m, here.x)
        case .ended: changed(.ended, context.coordinator.press, m, here.x)
        case .cancelled, .failed: changed(.cancelled, context.coordinator.press, m, here.x)
        default: break
        }
    }
}

/// Where the pointer is over the clips' row (a box: moving the pointer redraws nothing).
final class RowPointer {
    var x: CGFloat?
}

/// Mac: the clips' row takes the mouse. iPhone and iPad: nothing.
struct RowMouse: ViewModifier {
    let on: Bool
    let drag: (_ phase: MacRowDrag.Phase, _ press: CGPoint, _ moved: CGSize, _ x: CGFloat) -> Void
    /// Where the pointer is in the row, nil when it left.
    let hover: (CGFloat?) -> Void

    func body(content: Content) -> some View {
        if on {
            content
                .gesture(MacRowDrag(changed: drag))
                .onContinuousHover(coordinateSpace: .local) { phase in
                    if case .active(let p) = phase { hover(p.x) } else { hover(nil) }
                }
        } else {
            content
        }
    }
}

/// Mac: the pointer over a layer, a sound or a line of captions: arrows at its ends, where a drag trims it.
struct EdgePointer: ViewModifier {
    let width: CGFloat

    func body(content: Content) -> some View {
        #if targetEnvironment(macCatalyst)
        content.onContinuousHover(coordinateSpace: .local) { phase in
            guard case .active(let p) = phase else { MacCursor.set("arrowCursor"); return }
            switch LaneDragMode.at(p.x, width: width) {
            case .head: MacCursor.set("resizeRightCursor")
            case .tail: MacCursor.set("resizeLeftCursor")
            case .move: MacCursor.set("arrowCursor")
            }
        }
        #else
        content
        #endif
    }
}

/// Right click on an empty place on the main track.
struct GapContextMenu: View {
    let model: EditorModel
    let id: UUID

    var body: some View {
        Button { model.macClick(id); model.closeSelectedGap() } label: { Label(loc("Close the gap"), systemImage: "arrow.right.and.line.vertical.and.arrow.left") }
        Button { model.closeAllGaps() } label: { Label(loc("Close all gaps"), systemImage: "arrow.right.and.line.vertical.and.arrow.left") }
    }
}

/// An empty place on the main track: a dark tile with a dashed edge, lime when it is selected.
struct GapTile: View {
    let width: CGFloat
    let height: CGFloat
    let selected: Bool

    var body: some View {
        RoundedRectangle(cornerRadius: 6)
            .fill(Color.white.opacity(selected ? 0.12 : 0.03))
            .overlay {
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(selected ? Theme.accent : Color.white.opacity(0.1),
                                  style: StrokeStyle(lineWidth: selected ? 2.5 : 1, dash: selected ? [] : [4, 4]))
            }
            .frame(width: max(1, width), height: height)
            .contentShape(Rectangle())
            .accessibilityLabel(loc("Empty place"))
    }
}

/// The box drawn by dragging on an empty spot.
struct SelectionBox: View {
    let rect: CGRect

    var body: some View {
        Rectangle()
            .fill(Theme.accent.opacity(0.12))
            .overlay { Rectangle().strokeBorder(Theme.accent.opacity(0.9), lineWidth: 1) }
            .frame(width: max(1, rect.width), height: max(1, rect.height))
            .offset(x: rect.minX, y: rect.minY)
            .allowsHitTesting(false)
    }
}

/// The tools of the Mac timeline, on the left of its bar.
struct MacToolPicker: View {
    @ObservedObject var model: EditorModel
    @Environment(\.mac) private var mm

    var body: some View {
        HStack(spacing: mm.pt(2)) {
            ForEach(MacTool.allCases) { t in
                let on = model.macTool == t
                Button { model.macTool = t } label: {
                    Image(systemName: t.icon)
                        .font(.system(size: mm.pt(15), weight: .bold))
                        .foregroundStyle(on ? .black : .white.opacity(0.85))
                        .frame(width: mm.pt(32), height: mm.pt(30))
                        .background(on ? Theme.accent : .clear, in: RoundedRectangle(cornerRadius: 6))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .hoverEffect(.highlight)
                .help(loc(t.title) + " (" + String(t.key).uppercased() + ")")
                .accessibilityLabel(loc(t.title))
                .accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
}
