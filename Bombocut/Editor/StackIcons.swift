import SwiftUI

/// Icons of a Stack's tools that Apple has no symbol for (Krystof 2026-12-24: Open stack and Layers sit next to each
/// other and looked the same). Made to the measures of Apple's own stack symbols, so they fit in with the rest.

/// Layers: the three layers with a small plus at the top right, a layer goes into the Stack here.
struct LayersPlusIcon: View {
    /// Size and weight of the symbols around it.
    var size: CGFloat = 20
    var weight: Font.Weight = .medium

    var body: some View {
        Image(systemName: "square.3.layers.3d").font(.system(size: size, weight: weight))
            // in the empty corner beside the top layer: touches nothing, and the layers stay in the middle
            .overlay {
                PlusShape()
                    .stroke(style: StrokeStyle(lineWidth: size / 20 * (weight == .medium ? 1.8 : 2.05), lineCap: .round))
                    .frame(width: size * 0.31, height: size * 0.31)
                    .offset(x: size * 0.58, y: -size * 0.54)
            }
            // VoiceOver reads the tool's name, not a second "add"
            .accessibilityHidden(true)
    }
}

/// A plus with lines as thick as the layers' (Apple's small one is thinner).
private struct PlusShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.move(to: CGPoint(x: r.minX, y: r.midY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.midY))
        return p
    }
}

/// Open stack: the top layer ajar like a lid, up on its right side; the other two lie where they always do.
struct OpenStackIcon: View {
    var size: CGFloat = 20
    var weight: Font.Weight = .medium

    var body: some View {
        OpenStackShape(bold: weight != .medium)
            .frame(width: size * OpenStackShape.box.width / 20, height: size * OpenStackShape.box.height / 20)
    }
}

struct OpenStackShape: Shape {
    /// The quick menu's symbols have thicker lines than the tool bar's.
    var bold = false

    /// Everything here is in the points of Apple's stack symbol at size 20, which fills this box.
    static let box = CGSize(width: 25, height: 27.4)
    private static let medium = drawing(line: 1.8)
    private static let semibold = drawing(line: 2.05)

    func path(in rect: CGRect) -> Path {
        let k = min(rect.width / Self.box.width, rect.height / Self.box.height)
        let x = rect.midX - Self.box.width * k / 2, y = rect.midY - Self.box.height * k / 2
        let fit = CGAffineTransform(translationX: x, y: y).scaledBy(x: k, y: k)
        return (bold ? Self.semibold : Self.medium).applying(fit)
    }

    private static func drawing(line: CGFloat) -> Path {
        // from the middle of a layer to its corners, and how far below each other the layers lie
        let w: CGFloat = 9.45, h: CGFloat = 5.4, step: CGFloat = 4.65
        let mid = CGPoint(x: 12.5, y: 9.9)
        func layer(_ c: CGPoint, tilt: CGFloat = 0) -> Path {
            var p = Path()
            p.move(to: CGPoint(x: mid.x - w, y: c.y + tilt))
            p.addLine(to: CGPoint(x: c.x, y: c.y - h))
            p.addLine(to: CGPoint(x: 2 * c.x - mid.x + w, y: c.y - tilt))
            p.addLine(to: CGPoint(x: c.x, y: c.y + h))
            p.closeSubpath()
            return p
        }
        // the lid turned 22 degrees around its left corner: its middle comes a bit left and up
        let lid = layer(CGPoint(x: mid.x - 0.69, y: mid.y - 2.91), tilt: 2.91)
        let second = layer(CGPoint(x: mid.x, y: mid.y + step))
        let third = layer(CGPoint(x: mid.x, y: mid.y + 2 * step))

        let ink = StrokeStyle(lineWidth: line, lineCap: .round, lineJoin: .round)
        // what lies higher hides what is under it, with some air around
        let air = StrokeStyle(lineWidth: line + 4.4, lineCap: .round, lineJoin: .round)
        var out = Path()
        var above = Path()
        for l in [lid, second, third] {
            out.addPath(l.strokedPath(ink).subtracting(above))
            above = above.union(l).union(l.strokedPath(air))
        }
        return out
    }
}
