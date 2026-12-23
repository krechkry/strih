import SwiftUI
import UIKit

/// Looking closer at the preview (iOS 1.5.2 30): the view's zoom and shift, as the preview applies them (scaled
/// around the canvas middle, then shifted). Only the view, never the edit.
enum ViewZoom {
    static let most: CGFloat = 8

    /// A point on the picture (canvas points) to where it is on screen.
    static func screen(_ q: CGPoint, zoom: CGFloat, offset: CGSize, canvas: CGSize) -> CGPoint {
        let cx = canvas.width / 2, cy = canvas.height / 2
        return CGPoint(x: (q.x - cx) * zoom + cx + offset.width, y: (q.y - cy) * zoom + cy + offset.height)
    }

    /// A point on the screen to the point of the picture shown there.
    static func content(_ p: CGPoint, zoom: CGFloat, offset: CGSize, canvas: CGSize) -> CGPoint {
        let cx = canvas.width / 2, cy = canvas.height / 2
        return CGPoint(x: (p.x - cx - offset.width) / zoom + cx, y: (p.y - cy - offset.height) / zoom + cy)
    }

    /// A point in the whole preview area to canvas points (the canvas stands in its middle).
    static func onCanvas(_ p: CGPoint, canvas: CGSize, area: CGSize) -> CGPoint {
        CGPoint(x: p.x - (area.width - canvas.width) / 2, y: p.y - (area.height - canvas.height) / 2)
    }

    /// The shift kept within the picture's edges: a zoomed picture moves until its edge reaches the preview's
    /// edge, never further (no empty space past the picture); a picture that fits stays in the middle.
    static func clamp(_ o: CGSize, zoom: CGFloat, canvas: CGSize, area: CGSize) -> CGSize {
        let mx = max(0, (zoom * canvas.width - area.width) / 2)
        let my = max(0, (zoom * canvas.height - area.height) / 2)
        return CGSize(width: min(max(o.width, -mx), mx), height: min(max(o.height, -my), my))
    }

    /// Two fingers: they touched at `from` (screen) on a view zoomed `zoom0` and shifted `offset0`, they are now
    /// at `to` and `spread` times as far apart. The picture's point that was under the fingers stays under them:
    /// it zooms around them and follows them, both at once. Never smaller than fit, never past the edges.
    static func pinch(zoom0: CGFloat, offset0: CGSize, from: CGPoint, to: CGPoint, spread: CGFloat,
                      canvas: CGSize, area: CGSize) -> (zoom: CGFloat, offset: CGSize) {
        let zoom = min(max(zoom0 * spread, 1), most)
        let q = content(from, zoom: zoom0, offset: offset0, canvas: canvas)
        let cx = canvas.width / 2, cy = canvas.height / 2
        let o = CGSize(width: to.x - cx - (q.x - cx) * zoom, height: to.y - cy - (q.y - cy) * zoom)
        return (zoom, clamp(o, zoom: zoom, canvas: canvas, area: area))
    }

    /// The fingers' move on screen (g) as a move of the picture under a zoomed view: the same turn and scale,
    /// the shift in picture points. So a selected clip, layer or text follows the fingers one to one, zoomed in
    /// or not.
    static func onPicture(_ g: CGAffineTransform, zoom: CGFloat, offset: CGSize, canvas: CGSize) -> CGAffineTransform {
        let cx = canvas.width / 2, cy = canvas.height / 2
        let toScreen = CGAffineTransform(translationX: -cx, y: -cy)
            .concatenating(CGAffineTransform(scaleX: zoom, y: zoom))
            .concatenating(CGAffineTransform(translationX: cx + offset.width, y: cy + offset.height))
        return toScreen.concatenating(g).concatenating(toScreen.inverted())
    }
}

/// Two fingers on the preview while a panel is open: where they are (the point between them) and how far apart,
/// next to every one-finger tool there (scrubbing, crop points, drawing), which go on as before.
struct TwoFingerView: UIGestureRecognizerRepresentable {
    var enabled: Bool
    /// Where the fingers touched (local points) when two of them are down and start to move.
    var began: (CGPoint) -> Void
    /// Where the point between them is now (local points) and how many times as far apart they are.
    var changed: (CGPoint, CGFloat) -> Void
    var ended: () -> Void

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> TwoFingerRecognizer {
        let g = TwoFingerRecognizer()
        g.delegate = context.coordinator
        g.cancelsTouchesInView = false
        g.delaysTouchesEnded = false
        g.isEnabled = enabled
        return g
    }

    func updateUIGestureRecognizer(_ g: TwoFingerRecognizer, context: Context) {
        if g.isEnabled != enabled { g.isEnabled = enabled }
    }

    func handleUIGestureRecognizerAction(_ g: TwoFingerRecognizer, context: Context) {
        let here = context.converter.localLocation
        switch g.state {
        case .began:
            began(here)
        case .changed:
            changed(here, g.spread)
        default:
            ended()
        }
    }
}

/// Begins once two fingers are down and one of them moves; ends when one lifts. `location(in:)` is the point
/// between the two fingers, `spread` how many times as far apart they are as when it began.
final class TwoFingerRecognizer: UIGestureRecognizer {
    private var fingers: [UITouch] = []
    private var starts: [UITouch: CGPoint] = [:]
    private var startDistance: CGFloat = 1
    private(set) var spread: CGFloat = 1

    private func distance() -> CGFloat {
        guard fingers.count >= 2 else { return 1 }
        let a = fingers[0].location(in: view), b = fingers[1].location(in: view)
        return max(hypot(b.x - a.x, b.y - a.y), 1)
    }

    override func location(in view: UIView?) -> CGPoint {
        let pts = fingers.prefix(2).map { $0.location(in: view) }
        guard !pts.isEmpty else { return super.location(in: view) }
        let n = CGFloat(pts.count)
        return CGPoint(x: pts.map(\.x).reduce(0, +) / n, y: pts.map(\.y).reduce(0, +) / n)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .began || state == .changed {
            // a third finger: ignored
            for t in touches { ignore(t, for: event) }
            return
        }
        for t in touches where fingers.count < 2 {
            fingers.append(t)
            starts[t] = t.location(in: view)
        }
        for t in touches where !fingers.contains(t) { ignore(t, for: event) }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible {
            guard fingers.count == 2 else { return }
            let moved = fingers.contains { t in
                guard let s = starts[t] else { return false }
                let p = t.location(in: view)
                return hypot(p.x - s.x, p.y - s.y) > 4
            }
            guard moved else { return }
            // measured from where the fingers are now, so nothing jumps when it begins
            startDistance = distance()
            spread = 1
            state = .began
        } else if state == .began || state == .changed {
            spread = distance() / startDistance
            state = .changed
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) { lift(touches) }

    private func lift(_ touches: Set<UITouch>) {
        fingers.removeAll { touches.contains($0) }
        for t in touches { starts[t] = nil }
        if state == .began || state == .changed {
            if fingers.count < 2 { state = .ended }
        } else if fingers.isEmpty {
            state = .failed
        }
    }

    override func reset() {
        super.reset()
        fingers = []
        starts = [:]
        spread = 1
        startDistance = 1
    }
}
