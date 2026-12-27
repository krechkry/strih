import CoreGraphics
import Foundation

/// What fills the empty space around and behind the clips (iOS 1.6 19): the project's color, the clip's own picture
/// blurred, or its glow (the colors along the picture's edges running out into the project's color, like YouTube's
/// Ambient mode). For the whole project; every clip on the main track makes its own.
///
/// In the file `backdrop` is there only when something was changed. The settings of the other choices stay in it, so
/// going back finds them. Only a project that shows one of the new two needs a version that knows it (`ProjectFormat`).
struct Backdrop: Codable, Hashable {
    enum Kind: String, Codable, CaseIterable {
        case color, blur, glow

        var title: String {
            switch self {
            case .color: return "Color"
            case .blur: return "Blurred video"
            case .glow: return "Ambient"
            }
        }
    }

    var extra = Extra()
    var kind = Kind.color
    /// Blurred video: how much, 0...1.
    var blur = Self.blurStart
    /// Blurred video: 1 just fills the canvas, up to `zoomRange.upperBound` times closer.
    var zoom = Self.zoomStart
    /// Ambient: how far it reaches, 0...1.
    var reach = Self.reachStart

    static let blurStart = 0.5, zoomStart = 1.0, reachStart = 0.5
    static let zoomRange = 1.0...3.0

    init(kind: Kind = .color, blur: Double = blurStart, zoom: Double = zoomStart, reach: Double = reachStart) {
        (self.kind, self.blur, self.zoom, self.reach) = (kind, blur, zoom, reach)
    }

    enum CodingKeys: String, CodingKey { case extra, kind, blur, zoom, reach }

    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        func number(_ k: CodingKeys, _ range: ClosedRange<Double>, _ start: Double) -> Double {
            guard let v = try? c.decodeIfPresent(Double.self, forKey: k), v.isFinite else { return start }
            return min(max(v, range.lowerBound), range.upperBound)
        }
        kind = (try? c.decodeIfPresent(Kind.self, forKey: .kind)) ?? .color
        blur = number(.blur, 0...1, Self.blurStart)
        zoom = number(.zoom, Self.zoomRange, Self.zoomStart)
        reach = number(.reach, 0...1, Self.reachStart)
        extra = try c.decode(Extra.self, forKey: .extra)
    }

    // MARK: The numbers behind the sliders (the same on every platform)

    /// The blur's sigma as a part of the canvas's short side: fine steps at the start, 11 % at the end.
    var sigma: Double { 0.11 * pow(min(max(blur, 0), 1), 1.5) }

    /// How far from the picture the glow is all gone, as a part of the canvas's long side.
    var distance: Double { 0.06 + 0.88 * min(max(reach, 0), 1) }

    /// What is left of the glow at `x` of that distance: all of it at the picture, nothing from 1 on, and it goes out
    /// without an edge.
    static func strength(_ x: Double) -> Double {
        let u: Double = 1 - min(max(x, 0), 1)
        return u * u * (0.35 + 0.65 * u)
    }

    // MARK: Calm in time

    /// Seconds of the timeline before and after a frame its glow is mixed from.
    static let calm = 0.6
    /// The moments in that stretch and how much each counts (together 1).
    static let moments: [(at: Double, weight: Double)] = {
        let n = 21
        let raw: [(Double, Double)] = (0..<n).map { i in
            let u: Double = (Double(i) + 0.5) / Double(n) * 2 - 1
            return (u * calm, 0.5 + 0.5 * cos(u * .pi))
        }
        let sum: Double = raw.reduce(0) { $0 + $1.1 }
        return raw.map { ($0.0, $0.1 / sum) }
    }()
}

extension Project {
    /// The space around the clips shows more than one color.
    var hasBackdrop: Bool { backdrop.kind != .color }
}

/// Where a picture lies on the canvas, for its glow: the line around it and whether it leaves any of the canvas free.
enum BackdropShape {
    /// The four corners (any order around) cover the whole canvas, up to half a pixel.
    static func covers(_ quad: [CGPoint], _ size: CGSize) -> Bool {
        guard quad.count == 4, quad.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else { return false }
        var area: CGFloat = 0
        for i in 0..<4 {
            let a = quad[i], b = quad[(i + 1) % 4]
            area += a.x * b.y - b.x * a.y
        }
        guard abs(area) > 1 else { return false }
        let way: CGFloat = area > 0 ? 1 : -1
        let corners = [CGPoint.zero, CGPoint(x: size.width, y: 0), CGPoint(x: size.width, y: size.height), CGPoint(x: 0, y: size.height)]
        for i in 0..<4 {
            let a = quad[i], b = quad[(i + 1) % 4]
            let dx = b.x - a.x, dy = b.y - a.y, len = max(hypot(dx, dy), 1e-6)
            for c in corners {
                // how far inside this side the corner is
                let inside: CGFloat = ((c.y - a.y) * dx - (c.x - a.x) * dy) * way / len
                if inside < -0.5 { return false }
            }
        }
        return true
    }

    /// A closed line cut into about `count` pieces of the same length, its own corners kept.
    static func pieces(_ line: [CGPoint], count: Int) -> [(a: CGPoint, b: CGPoint)] {
        guard line.count >= 2 else { return [] }
        var whole: CGFloat = 0
        for i in line.indices {
            let a = line[i], b = line[(i + 1) % line.count]
            whole += hypot(b.x - a.x, b.y - a.y)
        }
        guard whole > 0, whole.isFinite else { return [] }
        var out: [(a: CGPoint, b: CGPoint)] = []
        for i in line.indices {
            let a = line[i], b = line[(i + 1) % line.count]
            let len = hypot(b.x - a.x, b.y - a.y)
            guard len > 0 else { continue }
            let n = max(1, Int((len / whole * CGFloat(count)).rounded()))
            for k in 0..<n {
                let u = CGFloat(k) / CGFloat(n), v = CGFloat(k + 1) / CGFloat(n)
                out.append((CGPoint(x: a.x + (b.x - a.x) * u, y: a.y + (b.y - a.y) * u),
                            CGPoint(x: a.x + (b.x - a.x) * v, y: a.y + (b.y - a.y) * v)))
            }
        }
        return out
    }
}
