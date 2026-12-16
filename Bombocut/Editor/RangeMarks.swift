import SwiftUI

/// The marks for the start and the end of the exported part (iOS 1.5): the buttons next to Play and the handles on
/// the ruler use the same one. Only shapes, no app types, so `tools/range-icons.swift` draws the proposal sheet from
/// this very file.
enum RangeMarkStyle: String, CaseIterable {
    case flag          // A: a pole with a swallowtail flag pointing into the part
    case barArrow      // B: an edge with a solid arrow pointing into the part
    case bracketHead   // C: a bracket with a little playhead inside
    case wedge         // D: an edge with a solid triangle at its foot
    case halfPill      // E: the rounded end of a clip
    case chevron       // F: an edge with a thin chevron

    /// The one the app uses.
    static let current: RangeMarkStyle = .barArrow
}

/// A start mark (`end` false) or an end mark (mirrored). Drawn in a 14 x 24 box; the edge it marks is the box's
/// left side (start) or right side (end), its top is the box's top, so on the ruler it hangs from the line.
struct RangeMark: Shape {
    var style: RangeMarkStyle = .current
    var end = false

    static let box = CGSize(width: 14, height: 24)

    func path(in rect: CGRect) -> Path {
        var p = Path()
        let bar = CGRect(x: 0, y: 0, width: 3, height: 24)
        switch style {
        case .flag:
            p.addRoundedRect(in: CGRect(x: 0, y: 0, width: 2.5, height: 24), cornerSize: CGSize(width: 1.2, height: 1.2))
            p.move(to: CGPoint(x: 0, y: 0))
            p.addLine(to: CGPoint(x: 14, y: 0))
            p.addLine(to: CGPoint(x: 10, y: 5))
            p.addLine(to: CGPoint(x: 14, y: 10))
            p.addLine(to: CGPoint(x: 0, y: 10))
            p.closeSubpath()
        case .barArrow:
            p.addRoundedRect(in: bar, cornerSize: CGSize(width: 1.2, height: 1.2))
            p.move(to: CGPoint(x: 5.5, y: 5))
            p.addLine(to: CGPoint(x: 14, y: 12))
            p.addLine(to: CGPoint(x: 5.5, y: 19))
            p.closeSubpath()
        case .bracketHead:
            p.addRect(bar)
            p.addRect(CGRect(x: 0, y: 0, width: 11, height: 3))
            p.addRect(CGRect(x: 0, y: 21, width: 11, height: 3))
            p.move(to: CGPoint(x: 6, y: 8.5))
            p.addLine(to: CGPoint(x: 13, y: 8.5))
            p.addLine(to: CGPoint(x: 9.5, y: 14.5))
            p.closeSubpath()
        case .wedge:
            p.addRoundedRect(in: bar, cornerSize: CGSize(width: 1.2, height: 1.2))
            p.move(to: CGPoint(x: 0, y: 11))
            p.addLine(to: CGPoint(x: 14, y: 24))
            p.addLine(to: CGPoint(x: 0, y: 24))
            p.closeSubpath()
        case .halfPill:
            var s = Path()
            s.move(to: CGPoint(x: 13.5, y: 1.5))
            s.addLine(to: CGPoint(x: 8, y: 1.5))
            s.addArc(center: CGPoint(x: 8, y: 8), radius: 6.5, startAngle: .degrees(-90), endAngle: .degrees(180), clockwise: true)
            s.addLine(to: CGPoint(x: 1.5, y: 16))
            s.addArc(center: CGPoint(x: 8, y: 16), radius: 6.5, startAngle: .degrees(180), endAngle: .degrees(90), clockwise: true)
            s.addLine(to: CGPoint(x: 13.5, y: 22.5))
            p.addPath(s.strokedPath(StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round)))
            p.addEllipse(in: CGRect(x: 7, y: 9.5, width: 5, height: 5))
        case .chevron:
            p.addRoundedRect(in: bar, cornerSize: CGSize(width: 1.2, height: 1.2))
            var s = Path()
            s.move(to: CGPoint(x: 7, y: 6.5))
            s.addLine(to: CGPoint(x: 12.5, y: 12))
            s.addLine(to: CGPoint(x: 7, y: 17.5))
            p.addPath(s.strokedPath(StrokeStyle(lineWidth: 2.6, lineCap: .round, lineJoin: .round)))
        }
        // the end mark is the start mark mirrored; then fitted to the rect
        var t = CGAffineTransform.identity
        if end { t = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: Self.box.width, ty: 0) }
        let fit = CGAffineTransform(scaleX: rect.width / Self.box.width, y: rect.height / Self.box.height)
            .concatenating(CGAffineTransform(translationX: rect.minX, y: rect.minY))
        return p.applying(t.concatenating(fit))
    }
}
