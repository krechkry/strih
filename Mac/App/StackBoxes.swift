import AppKit
@testable import Bombocut

// How a Stack looks on the timeline: closed it is one block with all that is in it, open its clips lie in a dashed frame.
// The sign in its corner opens and closes it.

/// What the block of a closed Stack shows.
struct StackBlock {
    struct Part { var clip: Clip, start: Double }
    var id: UUID, parts: [Part], length: Double, things: Int, speed: Double, keyframes: [Keyframe], volume: Double, dressed: Bool
    @MainActor var name: String {
        let n = Tongue.count(things, ("thing", "things"), ("věc", "věci", "věcí"))
        return "Stack, " + n + (abs(speed - 1) > 0.001 ? "  " + Bend.name(speed) : "") + (dressed ? "  fx" : "")
    }
    var isOff: Bool { parts.allSatisfy(\.clip.isOff) }
    var sounds: Bool { volume > 0.0005 && parts.contains { !$0.clip.still && $0.clip.volume > 0.0005 && !$0.clip.isOff } }
    /// The clip that plays at a second of the Stack.
    func part(at t: Double) -> Part? { parts.last { t >= $0.start - 0.001 && t < $0.start + $0.clip.duration } }
    /// The frame at this second, for the pictures while an edge is pulled.
    func frame(at t: Double) -> (clip: Clip, source: Double)? {
        guard let p = t < 0 ? parts.first : t >= length ? parts.last : part(at: t) ?? parts.last(where: { $0.start <= t }) else { return nil }
        return (p.clip, min(max(p.clip.retime.source(atLocal: t - p.start), 0), p.clip.sourceDuration))
    }

    init?(_ s: ClipStack, _ p: Project) {
        let own = Set(s.clipIDs), mine = p.placedClips.filter { own.contains($0.clip.id) }
        guard let t = p.stackTime(s), let first = mine.first else { return nil }
        parts = mine.map { Part(clip: $0.clip, start: $0.start - first.start) }
        (id, length, things, speed) = (s.id, max(0, (mine.last?.end ?? t.end) - first.start), p.members(s).count, s.speed)
        (keyframes, volume, dressed) = (s.keyframes, s.volume, s.hasLayer)
    }
}

/// The frame around a Stack and the sign in its corner.
final class StackFrame: CALayer {
    static let sign = CGSize(width: 34, height: 18)
    private let line = CAShapeLayer(), plate = CALayer(), icon = CALayer()
    private var look = ""
    override init() {
        super.init()
        for l in [line, plate, icon] as [CALayer] { l.actions = Box.still; addSublayer(l) }
        actions = Box.still
        zPosition = 3
        line.fillColor = nil
        line.lineWidth = 1.5
        plate.cornerRadius = 5
    }
    override init(layer: Any) { super.init(layer: layer) }
    required init?(coder: NSCoder) { fatalError() }

    /// `floors`: the places of its clips and of its layers, `sign`: where the sign lies. nil: there is no room for it.
    func show(_ floors: [CGRect], sign at: CGRect?, open: Bool, picked: Bool, over: Bool, scale: CGFloat) {
        let all = floors.reduce(CGRect.null) { $0.union($1) }
        frame = all
        let p = CGMutablePath()
        // (closed it goes around every floor, so what else lies between them isn't taken for a part of it)
        for f in open ? [all] : floors { p.addRoundedRect(in: f.offsetBy(dx: -all.minX, dy: -all.minY).insetBy(dx: 0.75, dy: 0.75), cornerWidth: min(5, f.width / 2 - 1), cornerHeight: min(5, f.height / 2 - 1)) }
        if !open, floors.count > 1, let base = floors.first {
            // the floors hold together
            for f in floors.dropFirst() where f.maxY < base.minY {
                let x = min(max(f.midX, base.minX + 3), base.maxX - 3) - all.minX
                p.move(to: CGPoint(x: x, y: f.maxY - all.minY)); p.addLine(to: CGPoint(x: x, y: base.minY - all.minY))
            }
        }
        line.frame = bounds
        line.path = p
        line.strokeColor = (picked ? Ink.nsPick : Ink.nsText.withAlphaComponent(over ? 0.95 : 0.7)).cgColor
        line.lineDashPattern = open ? [5, 4] : nil
        (plate.isHidden, icon.isHidden) = (at == nil, at == nil)
        guard let at else { return }
        plate.frame = at.offsetBy(dx: -all.minX, dy: -all.minY)
        plate.backgroundColor = (over ? Ink.nsLime : open ? NSColor.black.withAlphaComponent(0.72) : NSColor.white.withAlphaComponent(0.94)).cgColor
        plate.borderWidth = open && !over ? 1 : 0
        plate.borderColor = NSColor.white.withAlphaComponent(0.7).cgColor
        icon.frame = plate.frame
        let k = "\(open)\(over)\(scale)"
        guard k != look else { return }
        look = k
        icon.contentsScale = scale
        icon.contents = Self.drawn(open ? ["square.stack.3d.up", "xmark"] : ["square.stack.3d.up.fill", "chevron.down"], open && !over ? .white : .black, scale)
    }
    private static func drawn(_ names: [String], _ c: NSColor, _ scale: CGFloat) -> CGImage? {
        guard let q = CGContext(data: nil, width: Int(sign.width * scale), height: Int(sign.height * scale), bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        q.scaleBy(x: scale, y: scale)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: q, flipped: false)
        var x: CGFloat = 5
        for (n, name) in names.enumerated() {
            let look = NSImage.SymbolConfiguration(pointSize: n == 0 ? 10.5 : 7.5, weight: .bold).applying(.init(paletteColors: [c, c, c]))
            guard let i = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { continue }
            i.draw(in: CGRect(x: x, y: (sign.height - i.size.height) / 2, width: i.size.width, height: i.size.height))
            x += i.size.width + 3
        }
        NSGraphicsContext.restoreGraphicsState()
        return q.makeImage()
    }
}
