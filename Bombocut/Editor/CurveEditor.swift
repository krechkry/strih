import SwiftUI
import UIKit

// Crop > Curve on the preview (iOS 1.6 13): the finger and what is drawn of the mask. What a touch means is worked out
// in CurveMask / CurveFinger (Model), what it changes in CropShapes.

/// One finger on the curve editor, from the moment it lands. A second one ends it (`CurveFinger.spoil`): two fingers
/// zoom and move the view (`TwoFingerView`), whatever the first one did until then.
struct CurveTouch: UIGestureRecognizerRepresentable {
    enum Phase { case down, moved, up, spoiled }
    /// The finger (local points) and when (seconds, the touch's own time).
    var touch: (Phase, CGPoint, Double) -> Void

    final class Recognizer: UIGestureRecognizer {
        private var finger: UITouch?
        private(set) var time = 0.0
        private(set) var at: CGPoint = .zero   // in the window
        /// Every place the finger went through since the last time it was asked (in the window). When the app is busy
        /// iOS hands over several at once, and a quick stroke would lose its corners.
        private var way: [(CGPoint, Double)] = []

        func takeWay() -> [(CGPoint, Double)] { defer { way = [] }; return way }

        override func location(in view: UIView?) -> CGPoint { view?.convert(at, from: nil) ?? at }

        private func read(_ t: UITouch) { (at, time) = (t.location(in: nil), t.timestamp) }

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
            // (also one put back while the other of the two is still down)
            let down = event.allTouches?.filter { $0.phase != .ended && $0.phase != .cancelled }.count ?? 1
            if finger != nil || down > 1 {
                time = event.timestamp
                state = finger == nil ? .failed : .cancelled
                return
            }
            guard let t = touches.first else { return }
            finger = t
            read(t)
            state = .began
        }

        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let f = finger, touches.contains(f) else { return }
            read(f)
            way += (event.coalescedTouches(for: f) ?? [f]).map { ($0.location(in: nil), $0.timestamp) }
            state = .changed
        }

        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
            guard let f = finger, touches.contains(f) else { return }
            read(f)
            state = .ended
        }

        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
            time = event.timestamp
            state = .cancelled
        }

        override func reset() {
            super.reset()
            finger = nil
            way = []
        }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
    }

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> Recognizer {
        let g = Recognizer()
        g.delegate = context.coordinator
        g.cancelsTouchesInView = false
        g.delaysTouchesEnded = false
        return g
    }

    func handleUIGestureRecognizerAction(_ g: Recognizer, context: Context) {
        let p = context.converter.localLocation, at = g.at
        func moves() { for (q, t) in g.takeWay() { touch(.moved, CGPoint(x: p.x + q.x - at.x, y: p.y + q.y - at.y), t) } }
        switch g.state {
        case .began: touch(.down, p, g.time)
        case .changed: moves()
        case .ended:
            moves()
            touch(.up, p, g.time)
        default: touch(.spoiled, p, g.time)
        }
    }
}

/// The mask over the picture: one line around all of it and the points on that line.
struct CurveMarks: View {
    var shapes: [CurveMask.Shape]
    var choppy: Bool
    var picked: CurveMask.Spot?
    /// Draw: the points are smaller, the finger draws.
    var draws: Bool
    /// The stroke being drawn.
    var stroke: [CGPoint] = []
    /// The preview around the canvas (a zoomed picture reaches past it).
    var room: CGSize = .zero

    /// The picked point. Nothing else on the preview has this color (white points, lime line and closing point), and
    /// its dark and white rings keep it readable on any picture.
    static let pick = Color(red: 1, green: 0.17, blue: 0.5)

    var body: some View {
        SwiftUI.Canvas { g, _ in
            g.translateBy(x: room.width, y: room.height)
            let areas = CurveMask.Areas(shapes, choppy: choppy)
            lines(g, areas)
            points(g, CurveMask.hidden(shapes, areas))
        }
        .padding(.horizontal, -room.width)
        .padding(.vertical, -room.height)
        .allowsHitTesting(false)
    }

    private func lines(_ g: GraphicsContext, _ areas: CurveMask.Areas) {
        let lime = GraphicsContext.Shading.color(Theme.accent)
        // only the line around the mask: where a shape goes on inside another one nothing is drawn
        let parts = areas.parts.map { a -> Path in
            var p = Path(a.outline)
            for h in a.holes { p.addPath(Path(h)) }
            return p
        }
        for (n, p) in parts.enumerated() {
            g.drawLayer { l in
                for (k, other) in parts.enumerated() where k != n { l.clip(to: other, style: FillStyle(eoFill: !areas.parts[k].holes.isEmpty), options: .inverse) }
                l.stroke(p, with: lime, lineWidth: 2.5)
            }
        }
        for s in shapes where s.open && s.points.count >= 2 {
            let p = Path(CropCurve.path(s.points, corners: s.corners, choppy: choppy, open: true))
            g.stroke(p, with: lime, style: StrokeStyle(lineWidth: 2.5, dash: s.drawn ? [] : [6, 4]))
            if s.drawn, let a = s.points.last, let b = s.points.first {
                // where the shape closes: tap the first point to finish it
                var back = Path()
                back.move(to: a)
                back.addLine(to: b)
                g.stroke(back, with: .color(Theme.accent.opacity(0.6)), style: StrokeStyle(lineWidth: 1.5, dash: [4, 5]))
            }
        }
        if stroke.count >= 2 {
            var p = Path()
            p.addLines(stroke)
            g.stroke(p, with: lime, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
        }
    }

    private static func size(_ s: CurveMask.Shape, _ most: CGFloat) -> CGFloat {
        guard s.points.count > 2 else { return most }
        let step = CurveMask.perimeter(s.points) / CGFloat(s.points.count)
        return min(most, max(7, step * 0.55))
    }

    private func points(_ all: GraphicsContext, _ hidden: Set<CurveMask.Spot>) {
        var g = all
        g.opacity = stroke.isEmpty ? 1 : 0.35
        func disc(_ p: CGPoint, _ d: CGFloat, _ c: Color) {
            g.fill(Path(ellipseIn: CGRect(x: p.x - d / 2, y: p.y - d / 2, width: d, height: d)), with: .color(c))
        }
        for (n, s) in shapes.enumerated() {
            // where the points stand close together they are smaller, so the line stays in sight
            let size = Self.size(s, draws ? 9 : 14)
            for (i, p) in s.points.enumerated() {
                let at = CurveMask.Spot(shape: n, index: i)
                if at == picked || hidden.contains(at) { continue }
                if i == 0 && s.open && s.drawn {
                    // the one that closes it
                    disc(p, 34, .black.opacity(0.35))
                    disc(p, 30, Theme.accent.opacity(0.45))
                    disc(p, 22, .black.opacity(0.7))
                    disc(p, 19, Theme.accent)
                } else {
                    disc(p, size + 3, .black.opacity(0.6))
                    disc(p, size, .white)
                }
            }
        }
        if let at = picked, shapes.indices.contains(at.shape), shapes[at.shape].points.indices.contains(at.index) {
            let p = shapes[at.shape].points[at.index]
            disc(p, 31, .black.opacity(0.75))
            disc(p, 28, .white)
            disc(p, 21, Self.pick)
        }
    }
}

/// The picked point of the mask: at most one, only on the screen (never in the project or in Undo). It is gone as soon as
/// the mask has other shapes or points than when it was picked (Undo, Reset, another clip).
struct CurvePick: Equatable {
    var spot: CurveMask.Spot
    var owner: UUID?
    var form: [Int]

    init(_ spot: CurveMask.Spot, _ owner: UUID?, _ c: CropRect) {
        (self.spot, self.owner, form) = (spot, owner, c.shapes.map(\.points.count))
    }

    func here(_ owner: UUID?, _ c: CropRect) -> CurveMask.Spot? {
        self.owner == owner && form == c.shapes.map(\.points.count) ? spot : nil
    }
}

/// What the finger drags on the curve editor.
struct CurveGrab {
    var what: CurveMask.Grab
    /// The mask when it began, and where the finger was.
    var crop: CropRect
    var from: CGPoint
    /// What was picked before.
    var picked: CurvePick?
}
