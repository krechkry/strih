// Bombo dances: our own characters dancing on the beat at 132 BPM, lime only, transparent.
// The characters are taken as they are drawn: the Deadpan guy (art/memes/svg/11_deadpan.svg) and the guy from the
// end card (last frame of Bombocut/Resources/EndCard.mp4). Both are the same figure with a different face: their
// round body (with the face cut out) is taken from the picture, the arms and legs are drawn again so they can move,
// with the Deadpan drawing's own lines (art/memes/gen.py, 480 unit canvas) as the rest pose.
// Stop motion timing: 6 drawings per beat (13.2 fps). Clean frames, no line boil (Krystof 2026-12-13).
// Run from the repo root: swift art/bombo-dance/dance.swift [out folder] [names...]   (see README.md)
import AppKit
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Timing

let bpm = 132.0
let beat = 60.0 / bpm               // 0.4545 s
let perBeat = 6                     // drawings per beat: 13.2 fps
let frameTime = beat / Double(perBeat)   // 5/66 s
let loopBeats = 4                   // 4 beats also keep the GIF's 1/100 s steps on time

let lime = (r: 0xE8, g: 0xFD, b: 0x6E)
let repo = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!

// MARK: - Small math

typealias P = CGPoint
func + (a: P, b: P) -> P { P(x: a.x + b.x, y: a.y + b.y) }
func - (a: P, b: P) -> P { P(x: a.x - b.x, y: a.y - b.y) }
func * (a: P, k: CGFloat) -> P { P(x: a.x * k, y: a.y * k) }
func len(_ a: P) -> CGFloat { (a.x * a.x + a.y * a.y).squareRoot() }
func rot(_ a: P, _ t: CGFloat) -> P { P(x: a.x * cos(t) - a.y * sin(t), y: a.x * sin(t) + a.y * cos(t)) }
func mixP(_ a: P, _ b: P, _ t: CGFloat) -> P { a + (b - a) * t }

/// Two bone reach from `a` toward `b`; the joint bends to the left of a->b (y down) when `sign` > 0.
func ik(_ a: P, _ b: P, _ l1: CGFloat, _ l2: CGFloat, _ sign: CGFloat) -> P {
    let v = b - a
    let d = max(0.01, min(len(v), l1 + l2))
    let dir = v * (1 / max(len(v), 0.01))
    let along = (l1 * l1 - l2 * l2 + d * d) / (2 * d)
    let h = max(0, l1 * l1 - along * along).squareRoot()
    return a + dir * along + P(x: dir.y, y: -dir.x) * (h * sign)
}

// MARK: - Characters

/// The figure's round body with its face cut out, as a lime picture, and where the body sits in the 480 unit canvas.
struct Character {
    let name: String
    let body: CGImage
}

/// The Deadpan drawing's body box (art/memes/gen.py, piece 11): both figures' bodies are drawn into it.
let bodyBox = CGRect(x: 118, y: 70, width: 244, height: 250)

func bitmap(_ w: Int, _ h: Int) -> CGContext {
    CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: sRGB,
              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
}

/// RGBA bytes, rows from the top.
func pixels(_ img: CGImage) -> [UInt8] {
    let w = img.width, h = img.height
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: sRGB,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return buf
}

/// The body out of a whole figure (alpha 0...1 per pixel, rows from the top): the round part in the middle,
/// without the arms and legs (they stand apart from it, the legs leave the middle column empty), face holes kept.
func bodyOnly(width w: Int, height h: Int, alpha a: [Double]) -> CGImage {
    // fill the face holes: see-through pixels the outside cannot reach
    var outside = [Bool](repeating: false, count: w * h)
    var stack: [Int] = []
    for x in 0..<w { stack.append(x); stack.append((h - 1) * w + x) }
    for y in 0..<h { stack.append(y * w); stack.append(y * w + w - 1) }
    while let i = stack.popLast() {
        if outside[i] || a[i] >= 0.5 { continue }
        outside[i] = true
        let x = i % w, y = i / w
        if x > 0 { stack.append(i - 1) }; if x < w - 1 { stack.append(i + 1) }
        if y > 0 { stack.append(i - w) }; if y < h - 1 { stack.append(i + w) }
    }
    // the widest filled row is the body's middle; the body is the run of rows through it, each row's span
    // around the middle column
    var best = 0, bestY = 0, cx = 0
    for y in 0..<h {
        var n = 0, sx = 0
        for x in 0..<w where !outside[y * w + x] { n += 1; sx += x }
        if n > best { best = n; bestY = y; cx = sx / max(n, 1) }
    }
    var mask = [Bool](repeating: false, count: w * h)
    var minX = w, maxX = 0, minY = h, maxY = 0
    for dirY in [-1, 1] {
        var y = bestY
        while y >= 0 && y < h && !outside[y * w + cx] {
            var l = cx, r = cx
            while l > 0 && !outside[y * w + l - 1] { l -= 1 }
            while r < w - 1 && !outside[y * w + r + 1] { r += 1 }
            for x in l...r { mask[y * w + x] = true }
            minX = min(minX, l); maxX = max(maxX, r); minY = min(minY, y); maxY = max(maxY, y)
            y += dirY
        }
    }
    // smooth off what is left of the arms where they touched the body: a square a bit wider than a limb
    // that no longer fits there (erode, then grow back)
    let r = max(2, Int(Double(maxX - minX) * 0.03))
    mask = grow(shrink(mask, w, h, r), w, h, r)
    var minX2 = w, maxX2 = 0, minY2 = h, maxY2 = 0
    for y in 0..<h { for x in 0..<w where mask[y * w + x] {
        minX2 = min(minX2, x); maxX2 = max(maxX2, x); minY2 = min(minY2, y); maxY2 = max(maxY2, y)
    } }
    minX = minX2; maxX = maxX2; minY = minY2; maxY = maxY2
    let cw = maxX - minX + 1, ch = maxY - minY + 1
    var px = [UInt8](repeating: 0, count: cw * ch * 4)
    for y in 0..<ch { for x in 0..<cw {
        let j = (y + minY) * w + x + minX
        guard mask[j] else { continue }
        let v = a[j], i = (y * cw + x) * 4
        px[i] = UInt8((Double(lime.r) * v).rounded()); px[i + 1] = UInt8((Double(lime.g) * v).rounded())
        px[i + 2] = UInt8((Double(lime.b) * v).rounded()); px[i + 3] = UInt8((255 * v).rounded())
    } }
    let ctx = CGContext(data: &px, width: cw, height: ch, bitsPerComponent: 8, bytesPerRow: cw * 4, space: sRGB,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    return ctx.makeImage()!
}

/// Counts of `true` in every (2r+1) square, from a summed table.
func boxCount(_ m: [Bool], _ w: Int, _ h: Int, _ r: Int) -> (Int, Int) -> Int {
    var sum = [Int](repeating: 0, count: (w + 1) * (h + 1))
    for y in 0..<h {
        var row = 0
        for x in 0..<w { row += m[y * w + x] ? 1 : 0; sum[(y + 1) * (w + 1) + x + 1] = sum[y * (w + 1) + x + 1] + row }
    }
    return { x, y in
        let x0 = max(0, x - r), x1 = min(w, x + r + 1), y0 = max(0, y - r), y1 = min(h, y + r + 1)
        return sum[y1 * (w + 1) + x1] - sum[y0 * (w + 1) + x1] - sum[y1 * (w + 1) + x0] + sum[y0 * (w + 1) + x0]
    }
}
func shrink(_ m: [Bool], _ w: Int, _ h: Int, _ r: Int) -> [Bool] {
    let c = boxCount(m, w, h, r), full = (2 * r + 1) * (2 * r + 1)
    return (0..<(w * h)).map { c($0 % w, $0 / w) == full }
}
func grow(_ m: [Bool], _ w: Int, _ h: Int, _ r: Int) -> [Bool] {
    let c = boxCount(m, w, h, r)
    return (0..<(w * h)).map { c($0 % w, $0 / w) > 0 }
}

/// The Deadpan guy: the approved meme still (lime on see-through), drawn big.
func deadpan() -> Character {
    let svg = repo.appendingPathComponent("art/memes/svg/11_deadpan.svg")
    guard let ns = NSImage(contentsOf: svg) else { fatalError("missing \(svg.path), run from the repo root") }
    let s = 1920
    let ctx = bitmap(s, s)
    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
    ns.draw(in: NSRect(x: 0, y: 0, width: s, height: s))
    NSGraphicsContext.current = nil
    let px = pixels(ctx.makeImage()!)
    return Character(name: "deadpan", body: bodyOnly(width: s, height: s, alpha: (0..<(s * s)).map { Double(px[$0 * 4 + 3]) / 255 }))
}

/// The end card guy: the last frame of the end card (lime on black). How lime a pixel is gives its alpha.
func endCard() async throws -> Character {
    let asset = AVURLAsset(url: repo.appendingPathComponent("Bombocut/Resources/EndCard.mp4"))
    let dur = try await asset.load(.duration)
    let gen = AVAssetImageGenerator(asset: asset)
    gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
    let frame = try await gen.image(at: CMTimeSubtract(dur, CMTime(value: 1, timescale: 30))).image
    let w = frame.width, h = Int(Double(frame.height) * 0.62)     // the "Made with" line below is left out
    let px = pixels(frame)
    let a: [Double] = (0..<(w * h)).map { j in
        let r = Double(px[j * 4]), g = Double(px[j * 4 + 1]), b = Double(px[j * 4 + 2])
        guard g > b + 20, r <= g + 30 else { return 0 }          // white text and grey noise are not lime
        let v = min(1, max(0, (g - 24) / (Double(lime.g) - 40)))
        return v < 0.05 ? 0 : v
    }
    return Character(name: "endcard", body: bodyOnly(width: w, height: h, alpha: a))
}

// MARK: - Pose (480 unit canvas, y down; the rest pose is the Deadpan drawing)

struct Pose {
    var drop: CGFloat = 0                    // body and hips down (knees bend, feet stay)
    var tilt: CGFloat = 0                    // body lean around the hips (radians, + = clockwise)
    var elbowL = P(x: 116.5, y: 319), handL = P(x: 120, y: 400)   // arm points from the rest body (move with it)
    var elbowR = P(x: 363.5, y: 319), handR = P(x: 360, y: 400)
    var turnL: CGFloat = 0, turnR: CGFloat = 0     // hand turned outwards (radians)
}

let shoulderL = P(x: 130, y: 236), shoulderR = P(x: 350, y: 236)
let hipL = P(x: 210, y: 316), hipR = P(x: 270, y: 316)
let footL = P(x: 204, y: 440), footR = P(x: 276, y: 440)
let pivot = P(x: 240, y: 316)
let limbWidth: CGFloat = 8

/// A curve from a through k (at its middle) to b.
func bend(_ a: P, _ k: P, _ b: P, n: Int = 16) -> [P] {
    let c = k * 2 - (a + b) * 0.5
    return (0...n).map { i in
        let t = CGFloat(i) / CGFloat(n), u = 1 - t
        return a * (u * u) + c * (2 * u * t) + b * (t * t)
    }
}

/// A smooth line through all the points (Catmull-Rom), so a bent elbow stays a clear elbow.
func through(_ q: [P], n: Int = 12) -> [P] {
    var out: [P] = []
    for i in 0..<(q.count - 1) {
        let p0 = q[max(0, i - 1)], p1 = q[i], p2 = q[i + 1], p3 = q[min(q.count - 1, i + 2)]
        for k in 0..<n {
            let t = CGFloat(k) / CGFloat(n), t2 = t * t, t3 = t2 * t
            out.append((p1 * 2 + (p2 - p0) * t + (p0 * 2 - p1 * 5 + p2 * 4 - p3) * t2 + (p1 * 3 - p0 - p2 * 3 + p3) * t3) * 0.5)
        }
    }
    out.append(q[q.count - 1])
    return out
}

/// The figure in `pose`. `shift` moves the whole figure on the canvas; `after` draws more on top (480 units, y down).
func draw(_ c: Character, _ pose: Pose, size: Int, shift: P = .zero, after: ((CGContext) -> Void)? = nil) -> CGImage {
    let ctx = bitmap(size, size)
    let k = CGFloat(size) / 480
    ctx.translateBy(x: 0, y: CGFloat(size)); ctx.scaleBy(x: k, y: -k)        // 480 units, y down
    ctx.saveGState()
    ctx.translateBy(x: shift.x, y: shift.y)
    ctx.setFillColor(CGColor(srgbRed: CGFloat(lime.r) / 255, green: CGFloat(lime.g) / 255, blue: CGFloat(lime.b) / 255, alpha: 1))
    ctx.setStrokeColor(CGColor(srgbRed: CGFloat(lime.r) / 255, green: CGFloat(lime.g) / 255, blue: CGFloat(lime.b) / 255, alpha: 1))
    ctx.setLineWidth(limbWidth); ctx.setLineCap(.round); ctx.setLineJoin(.round)
    // body space -> canvas: down by `drop`, leaning around the hips
    func B(_ p: P) -> P { pivot + P(x: 0, y: pose.drop) + rot(p - pivot, pose.tilt) }
    func line(_ pts: [P]) { ctx.beginPath(); ctx.addLines(between: pts); ctx.strokePath() }
    func oval(_ c: P, _ rx: CGFloat, _ ry: CGFloat, _ angle: CGFloat) {
        ctx.saveGState(); ctx.translateBy(x: c.x, y: c.y); ctx.rotate(by: angle)
        ctx.fillEllipse(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2)); ctx.restoreGState()
    }
    // legs: knees bend out, feet stay on the floor
    for (hip, foot, side) in [(hipL, footL, CGFloat(-1)), (hipR, footR, 1)] {
        let h = B(hip)
        let knee = ik(h, foot, 62.2, 62.2, side < 0 ? -1 : 1)
        line(bend(h, knee, foot))
        oval(foot + P(x: side * 8, y: 6), 20, 8, 0)
    }
    // arms: shoulder, elbow, hand; the hand hangs past the line's end like in the drawing
    for (sh, el, hd, turn) in [(shoulderL, pose.elbowL, pose.handL, -pose.turnL), (shoulderR, pose.elbowR, pose.handR, pose.turnR)] {
        let s = B(sh), e = B(el), h = B(hd)
        let pts = through([s, e, h])
        line(pts)
        let dir = rot(h - pts[pts.count - 3], turn)
        let d = dir * (1 / max(len(dir), 0.01))
        oval(h + d * 10, 12, 14, atan2(d.y, d.x) - .pi / 2)
    }
    // the body on top (its picture is upright, the canvas is flipped)
    ctx.saveGState()
    let o = B(P(x: bodyBox.minX, y: bodyBox.minY))
    ctx.translateBy(x: o.x, y: o.y); ctx.rotate(by: pose.tilt)
    ctx.translateBy(x: 0, y: bodyBox.height); ctx.scaleBy(x: 1, y: -1)
    ctx.interpolationQuality = .high
    ctx.draw(c.body, in: CGRect(x: 0, y: 0, width: bodyBox.width, height: bodyBox.height))
    ctx.restoreGState()
    ctx.restoreGState()
    after?(ctx)
    return ctx.makeImage()!
}

// MARK: - The dances (p = beats from the loop start)

/// Down and up at half speed: one squat every 2 beats, the bottom on beats 1 and 3 of the bar (p = 0, 2).
func squat(_ p: Double) -> CGFloat { CGFloat((cos(.pi * p) + 1) / 2) }

/// 1 down for beats 1 and 2, 0 up for beats 3 and 4. Down in the half beat before beat 1; up quick, in the
/// third of a beat before beat 3, a little past standing on the beat and settling back (Krystof: "napne kolena
/// rychleji směrem nahoru a má trochu bounceback").
func downDownUpUp(_ p: Double) -> CGFloat {
    let q = p.truncatingRemainder(dividingBy: 4)
    func ease(_ t: Double) -> CGFloat { CGFloat(t * t * (3 - 2 * t)) }
    let over: CGFloat = -0.2                          // how far past standing (up) on beat 3
    if q < 2 - 1.0 / 3 - 1e-9 { return 1 }
    if q < 2 - 1e-9 { return 1 + (over - 1) * CGFloat((q - (2 - 1.0 / 3)) * 3) }   // straight and fast
    if q < 2.5 { return over * CGFloat(pow(1 - (q - 2) / 0.5, 2)) }               // settling back
    if q < 3.5 { return 0 }
    return ease((q - 3.5) / 0.5)
}

struct Dance {
    let character: String
    let name: String
    var pose: (Double) -> Pose = { _ in Pose() }
    /// Drawn on its own (not the shared figure): p beats, size px.
    var custom: ((Character, Double, Int) -> CGImage)? = nil
}

// MARK: - The camera guy (art/memes/gen.py piece 02, drawn again here in the same mask language)

/// Draws in the memes' mask language on a 480 unit canvas (y down): white = lime, black = cut out.
final class MaskPen {
    let ctx: CGContext
    init(_ ctx: CGContext) { self.ctx = ctx }

    /// SVG path data with M L H V Q C Z (absolute), as in gen.py.
    static func path(_ d: String) -> CGPath {
        let p = CGMutablePath()
        var nums: [CGFloat] = [], cmd: Swift.Character = "M"
        var cur = CGPoint.zero
        func flush() {
            var i = 0
            func n() -> CGFloat { defer { i += 1 }; return nums[i] }
            while i < nums.count {
                switch cmd {
                case "M": cur = P(x: n(), y: n()); p.move(to: cur); cmd = "L"
                case "L": cur = P(x: n(), y: n()); p.addLine(to: cur)
                case "H": cur = P(x: n(), y: cur.y); p.addLine(to: cur)
                case "V": cur = P(x: cur.x, y: n()); p.addLine(to: cur)
                case "Q": let c = P(x: n(), y: n()); cur = P(x: n(), y: n()); p.addQuadCurve(to: cur, control: c)
                case "C": let a = P(x: n(), y: n()), b = P(x: n(), y: n()); cur = P(x: n(), y: n()); p.addCurve(to: cur, control1: a, control2: b)
                default: i = nums.count
                }
            }
            nums = []
        }
        var token = ""
        for ch in d + " " {
            if ch.isLetter {
                if !token.isEmpty { nums.append(CGFloat(Double(token)!)); token = "" }
                flush()
                if ch == "Z" || ch == "z" { p.closeSubpath() } else { cmd = ch }
            } else if ch == " " || ch == "," {
                if !token.isEmpty { nums.append(CGFloat(Double(token)!)); token = "" }
            } else if ch == "-" && !token.isEmpty {
                nums.append(CGFloat(Double(token)!)); token = "-"
            } else { token.append(ch) }
        }
        if !token.isEmpty { nums.append(CGFloat(Double(token)!)) }
        flush()
        return p
    }
    static func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ r: CGFloat) -> CGPath {
        CGPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerWidth: r, cornerHeight: r, transform: nil)
    }
    static func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat) -> CGPath {
        CGPath(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r), transform: nil)
    }

    private func color(_ white: Bool) {
        ctx.setBlendMode(white ? .normal : .clear)
        let c = CGColor(srgbRed: CGFloat(lime.r) / 255, green: CGFloat(lime.g) / 255, blue: CGFloat(lime.b) / 255, alpha: 1)
        ctx.setFillColor(c); ctx.setStrokeColor(c)
    }
    func solid(_ p: CGPath, white: Bool = true) { color(white); ctx.addPath(p); ctx.fillPath() }
    func stroke(_ p: CGPath, _ w: CGFloat, white: Bool) {
        color(white); ctx.setLineWidth(w); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        ctx.addPath(p); ctx.strokePath()
    }
    /// A shape with a cut gap around it (cuts into what is under it).
    func obj(_ p: CGPath, gap: CGFloat = 8) {
        color(false); ctx.setLineWidth(2 * gap); ctx.setLineJoin(.round); ctx.addPath(p); ctx.strokePath()
        solid(p)
    }
    func limb(_ p: CGPath, _ w: CGFloat, gap: CGFloat = 6) {
        if gap > 0 { stroke(p, w + 2 * gap, white: false) }
        stroke(p, w, white: true)
    }
    func cut(_ p: CGPath, _ w: CGFloat = 6) { stroke(p, w, white: false) }
}

/// The camera and tripod of the memes' camera guy (gen.py piece 02), standing still; the light is on for the
/// first half of each beat.
func drawCamera(_ ctx: CGContext, light: Bool) {
    let pen = MaskPen(ctx)
    typealias M = MaskPen
    for d in ["M360 340 L322 452", "M360 340 L360 452", "M360 340 L400 452"] { pen.limb(M.path(d), 9, gap: 6) }
    pen.obj(M.rect(334, 328, 52, 16, 5), gap: 6)
    pen.obj(M.path("M326 244 L344 216 L388 216 L404 244 Z"), gap: 7)
    pen.obj(M.rect(290, 240, 150, 92, 14), gap: 8)
    pen.obj(M.rect(444, 252, 30, 56, 5), gap: 5)
    pen.obj(M.rect(210, 254, 90, 70, 10), gap: 8)
    pen.cut(M.path("M232 256 V322 M250 256 V322"), 6)
    if light { pen.solid(M.circle(420, 258, 6), white: false) }
}

/// Deadpan by the camera on its tripod: he rocks side to side (one way on each beat, from the hips) and wiggles
/// both arms, the camera stands still (Krystof 2026-12-13: "jen tak kýval ze strany na stranu a vrtět rukama",
/// then "pokaždé ten deadpan týpek").
func cameraDance(_ c: Character, _ p: Double, size: Int) -> CGImage {
    let u = p - p.rounded(.down)
    let sway = CGFloat(-cos(.pi * p))                                     // -1 on beats 1 and 3, +1 on 2 and 4
    let w = CGFloat(sin(2 * .pi * p))                                     // the arms: a small relaxed wiggle, once a beat
    var s = Pose()
    s.tilt = 0.075 * sway
    s.drop = 6 * CGFloat(pow((cos(2 * .pi * p) + 1) / 2, 2))              // a small sink on each beat
    let rest = Pose()
    s.handL = rest.handL + P(x: -5 * w, y: -3 * abs(w)); s.elbowL = rest.elbowL + P(x: -3 * w, y: 0)
    s.handR = rest.handR + P(x: 5 * w, y: -3 * abs(w)); s.elbowR = rest.elbowR + P(x: 3 * w, y: 0)
    // he stands left of the camera, its eyepiece in front of his chest
    return draw(c, s, size: size, shift: P(x: -75, y: 6)) { ctx in drawCamera(ctx, light: u < 0.5) }
}

/// The worm (Krystof 2026-12-13: "jak dělá žížalu na zemi", then: the wave goes through the body where it makes
/// sense, the arms move like the legs, the face looks at us). Deadpan lies on the floor facing us, arms stretched
/// forward (left), legs back (right). One wave every 2 beats runs through the whole chain: from the hands up the
/// arms, lifts the body (up on beat 2), through the hips and down the legs to the feet. He stays in place.
func wormDance(_ c: Character, _ p: Double, size: Int) -> CGImage {
    let ctx = bitmap(size, size)
    let k = CGFloat(size) / 480
    ctx.translateBy(x: 0, y: CGFloat(size)); ctx.scaleBy(x: k, y: -k)
    let limeC = CGColor(srgbRed: CGFloat(lime.r) / 255, green: CGFloat(lime.g) / 255, blue: CGFloat(lime.b) / 255, alpha: 1)
    ctx.setFillColor(limeC); ctx.setStrokeColor(limeC)
    ctx.setLineCap(.round); ctx.setLineJoin(.round)
    let phase = (p / 2).truncatingRemainder(dividingBy: 1)                // 0...1 over 2 beats
    /// Height of the wave at `s` along the chain (0 = finger tips, 1 = toes).
    func wave(_ s: CGFloat, _ amp: CGFloat) -> CGFloat {
        let t = (phase - Double(s) * 0.6) / 0.4
        return t <= 0 || t >= 1 ? 0 : amp * CGFloat(sin(.pi * t))
    }
    let floorY: CGFloat = 446
    let sc: CGFloat = 0.7
    let bodyMid = P(x: bodyBox.midX, y: bodyBox.midY)
    let r = bodyBox.height / 2 * sc
    let sBody: CGFloat = 0.45, sShoulder: CGFloat = 0.32, sHip: CGFloat = 0.6
    let lift = wave(sBody, 40)
    let tilt = (wave(sBody + 0.08, 40) - wave(sBody - 0.08, 40)) * 0.004  // leans with the wave
    let centre = P(x: 236, y: floorY - r - 2 - lift)
    func B(_ q: P) -> P { centre + rot((q - bodyMid) * sc, tilt) }
    func line(_ pts: [P], _ w: CGFloat) { ctx.setLineWidth(w); ctx.beginPath(); ctx.addLines(between: pts); ctx.strokePath() }
    func oval(_ c: P, _ rx: CGFloat, _ ry: CGFloat, _ a: CGFloat) {
        ctx.saveGState(); ctx.translateBy(x: c.x, y: c.y); ctx.rotate(by: a)
        ctx.fillEllipse(in: CGRect(x: -rx, y: -ry, width: rx * 2, height: ry * 2)); ctx.restoreGState()
    }
    let lw = limbWidth * 0.85
    /// A limb lying on the floor from `tip` (on the floor) to `root` (on the body), the wave lifting it on the way.
    func limb(tip: P, root: P, sTip: CGFloat, sRoot: CGFloat, amp: CGFloat) -> [P] {
        (0...20).map { i in
            let t = CGFloat(i) / 20
            let base = mixP(tip, root, t)
            let s = sTip + (sRoot - sTip) * t
            // near the body the limb rises to where the body is
            return P(x: base.x, y: base.y - wave(s, amp) * (1 - t * t))
        }
    }
    // legs, back to the right: from the hips on the lower right of the body to the feet
    for (hip, foot, dy) in [(P(x: 330, y: 292), P(x: 452, y: floorY - 8), CGFloat(-5)), (P(x: 342, y: 306), P(x: 440, y: floorY - 6), CGFloat(4))] {
        let pts = limb(tip: foot + P(x: 0, y: dy), root: B(hip), sTip: 1, sRoot: sHip, amp: 42)
        line(through(pts, n: 3), lw)
        let toe = pts[0]
        oval(toe + P(x: 6, y: -9), 8, 16, -0.2)
    }
    // arms, forward to the left: hands flat on the floor, the wave starts there
    for (shoulder, hand) in [(P(x: 150, y: 292), P(x: 40, y: floorY - 8)), (P(x: 138, y: 306), P(x: 22, y: floorY - 6))] {
        let pts = limb(tip: hand, root: B(shoulder), sTip: 0, sRoot: sShoulder, amp: 42)
        line(through(pts, n: 3), lw)
        oval(pts[0] + P(x: -8, y: 0), 13, 9, -0.1)
    }
    // the body on top, facing us
    ctx.saveGState()
    let o = B(P(x: bodyBox.minX, y: bodyBox.minY))
    ctx.translateBy(x: o.x, y: o.y); ctx.rotate(by: tilt); ctx.scaleBy(x: sc, y: sc)
    ctx.translateBy(x: 0, y: bodyBox.height); ctx.scaleBy(x: 1, y: -1)
    ctx.interpolationQuality = .high
    ctx.draw(c.body, in: CGRect(x: 0, y: 0, width: bodyBox.width, height: bodyBox.height))
    ctx.restoreGState()
    return ctx.makeImage()!
}

let dances: [Dance] = [
    // by the camera on its tripod: rocks side to side, wiggles both arms
    Dance(character: "deadpan", name: "bombo-deadpan-camera", custom: cameraDance),
    // the worm on the floor, one wave every 2 beats
    Dance(character: "deadpan", name: "bombo-deadpan-worm", custom: wormDance),
    // Down-down-up-up (first drawn on the end card guy, now Deadpan). Two beats in the squat (elbows out to the sides, hands turned out), two beats
    // standing straight, a small spring on every beat; he moves in the half beat before beats 1 and 3
    Dance(character: "deadpan", name: "bombo-deadpan-squat") { p in
        let d = downDownUpUp(p)
        let u = p - p.rounded(.down)
        // a dip on the beat, back up in half a beat (not on beat 3: he springs up past standing there instead)
        let beat3 = abs(p.truncatingRemainder(dividingBy: 4) - 2) < 0.5
        let spring = u < 0.5 && !beat3 ? CGFloat(pow(1 - u * 2, 2)) : 0
        var s = Pose()
        s.drop = 34 * d + 7 * spring
        let rest = Pose()
        let a = max(0, d)                                           // the arms don't go past straight
        s.elbowL = mixP(rest.elbowL, P(x: 62, y: 262), a); s.handL = mixP(rest.handL, P(x: 84, y: 330), a)
        s.elbowR = mixP(rest.elbowR, P(x: 418, y: 262), a); s.handR = mixP(rest.handR, P(x: 396, y: 330), a)
        s.turnL = 1.0 * a; s.turnR = 1.0 * a
        return s
    },
    // Deadpan: arms up, waving to one side for 2 beats and to the other for 2, bouncing at half speed
    Dance(character: "deadpan", name: "bombo-deadpan-wave") { p in
        let d = squat(p)
        let raw = sin(.pi * p / 2)
        let w = CGFloat((raw < 0 ? -1 : 1) * pow(abs(raw), 0.6))     // +1 left on beat 2, -1 right on beat 4
        var s = Pose()
        s.drop = 18 * d
        s.tilt = -0.06 * w
        s.handL = shoulderL + P(x: -40 - 46 * w, y: -152 + 10 * max(0, w))
        s.handR = shoulderR + P(x: 40 - 46 * w, y: -152 + 10 * max(0, -w))
        s.elbowL = mixP(shoulderL, s.handL, 0.5) + P(x: -16, y: 4)
        s.elbowR = mixP(shoulderR, s.handR, 0.5) + P(x: 16, y: 4)
        return s
    },
]

// MARK: - Writers

/// Frame delays in 1/100 s, rounded on the running time so every loop ends on the beat.
func gifDelays(_ count: Int) -> [Int] {
    (0..<count).map { Int((Double($0 + 1) * frameTime * 100).rounded()) - Int((Double($0) * frameTime * 100).rounded()) }
}

func lzw(_ data: [UInt8], minSize: Int) -> [UInt8] {
    let clear = 1 << minSize, eoi = clear + 1
    var size = minSize + 1, next = eoi + 1
    var table: [Int: Int] = [:]
    var out: [UInt8] = []
    var acc = 0, bits = 0
    func emit(_ code: Int) {
        acc |= code << bits; bits += size
        while bits >= 8 { out.append(UInt8(acc & 0xFF)); acc >>= 8; bits -= 8 }
    }
    emit(clear)
    var cur = Int(data[0])
    for k in data.dropFirst() {
        let key = (cur << 8) | Int(k)
        if let c = table[key] { cur = c; continue }
        emit(cur)
        if next == 4096 {
            emit(clear); size = minSize + 1; next = eoi + 1; table = [:]
        } else {
            if next >= (1 << size) { size += 1 }
            table[key] = next; next += 1
        }
        cur = Int(k)
    }
    emit(cur); emit(eoi)
    if bits > 0 { out.append(UInt8(acc & 0xFF)) }
    return out
}

/// Own GIF writer: colour 0 see-through, colour 1 lime; every frame replaces the one before.
func writeGIF(_ frames: [CGImage], delays: [Int], to url: URL) throws {
    let w = frames[0].width, h = frames[0].height
    var d = Data("GIF89a".utf8)
    func u16(_ v: Int) { d.append(UInt8(v & 0xFF)); d.append(UInt8(v >> 8)) }
    u16(w); u16(h)
    d.append(contentsOf: [0xF1, 0, 0])                   // global palette, 4 colours
    d.append(contentsOf: [0, 0, 0, UInt8(lime.r), UInt8(lime.g), UInt8(lime.b), 0, 0, 0, 0, 0, 0])
    d.append(contentsOf: [0x21, 0xFF, 0x0B] + Array("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0])   // loop forever
    for (f, img) in frames.enumerated() {
        d.append(contentsOf: [0x21, 0xF9, 4, 0x09])      // clear to see-through after, colour 0 is see-through
        u16(delays[f]); d.append(contentsOf: [0, 0])
        d.append(0x2C); u16(0); u16(0); u16(w); u16(h); d.append(0)
        let px = pixels(img)
        let idx = (0..<(w * h)).map { px[$0 * 4 + 3] >= 128 ? UInt8(1) : UInt8(0) }
        d.append(2)
        let codes = lzw(idx, minSize: 2)
        var i = 0
        while i < codes.count {
            let n = min(255, codes.count - i)
            d.append(UInt8(n)); d.append(contentsOf: codes[i..<(i + n)]); i += n
        }
        d.append(0)
    }
    d.append(0x3B)
    try d.write(to: url)
}

/// Animated PNG with soft edges, frame times in whole milliseconds rounded on the running time.
func writeAPNG(_ frames: [CGImage], to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, frames.count, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationSetProperties(dest, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
    for (i, f) in frames.enumerated() {
        let delay = ((Double(i + 1) * frameTime * 1000).rounded() - (Double(i) * frameTime * 1000).rounded()) / 1000
        CGImageDestinationAddImage(dest, f, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: delay]] as CFDictionary)
    }
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
}

/// HEVC with alpha .mov, the loop repeated `loops` times, frames on exact 1/66 s ticks (one drawing = 5 ticks).
func writeMOV(_ frames: [CGImage], loops: Int, to url: URL) async throws {
    try? FileManager.default.removeItem(at: url)
    let w = frames[0].width, h = frames[0].height
    let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
    let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
        AVVideoCodecKey: AVVideoCodecType.hevcWithAlpha, AVVideoWidthKey: w, AVVideoHeightKey: h,
        AVVideoCompressionPropertiesKey: ["TargetQualityForAlpha": 1.0, AVVideoQualityKey: 0.9],
    ])
    let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
        kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
        kCVPixelBufferWidthKey as String: w, kCVPixelBufferHeightKey as String: h,
    ])
    writer.add(input)
    guard writer.startWriting() else { throw writer.error ?? CocoaError(.fileWriteUnknown) }
    writer.startSession(atSourceTime: .zero)
    var t: Int64 = 0
    for _ in 0..<loops {
        for f in frames {
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
            CVPixelBufferLockBaseAddress(pb!, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: CVPixelBufferGetBytesPerRow(pb!), space: sRGB,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.clear(CGRect(x: 0, y: 0, width: w, height: h))
            c.draw(f, in: CGRect(x: 0, y: 0, width: w, height: h))
            CVPixelBufferUnlockBaseAddress(pb!, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            adaptor.append(pb!, withPresentationTime: CMTime(value: t, timescale: 66))
            t += 5
        }
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: t, timescale: 66))
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
}

func writePNG(_ img: CGImage, to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(dest, img, nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
}

/// All drawings, one beat per row, on grey, to look at.
func sheet(_ frames: [CGImage]) -> CGImage {
    let s = frames[0].width, rows = (frames.count + perBeat - 1) / perBeat
    let ctx = bitmap(s * perBeat, s * rows)
    for (i, f) in frames.enumerated() {
        let r = CGRect(x: (i % perBeat) * s, y: (rows - 1 - i / perBeat) * s, width: s, height: s)
        ctx.setFillColor(gray: (i / perBeat) % 2 == 0 ? 0.30 : 0.35, alpha: 1); ctx.fill(r)
        ctx.draw(f, in: r)
    }
    return ctx.makeImage()!
}

extension URL {
    func creatingDir() -> URL {
        try? FileManager.default.createDirectory(at: deletingLastPathComponent(), withIntermediateDirectories: true)
        return self
    }
}

// MARK: - Main

let args = Array(CommandLine.arguments.dropFirst())
let outDir = URL(fileURLWithPath: args.first ?? "out", isDirectory: true)
let only = Set(args.dropFirst())
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

let wanted = dances.filter { only.isEmpty || only.contains($0.name) }
var characters: [String: Character] = [:]
if !wanted.isEmpty { characters["deadpan"] = deadpan() }
for dance in wanted {
    func frames(_ size: Int) -> [CGImage] {
        (0..<(loopBeats * perBeat)).map { i in
            let p = Double(i) / Double(perBeat)
            let c = characters[dance.character]!
            return dance.custom?(c, p, size) ?? draw(c, dance.pose(p), size: size)
        }
    }
    let count = loopBeats * perBeat
    let small = frames(512)
    let big = frames(1080)
    try writeGIF(small, delays: gifDelays(count), to: outDir.appendingPathComponent(dance.name + ".gif"))
    try writeAPNG(big, to: outDir.appendingPathComponent(dance.name + ".png"))
    // the app's copy: 720 px animated PNG (soft edges); .apng so Xcode leaves the file as it is
    try writeAPNG(frames(720), to: outDir.appendingPathComponent("app/" + dance.name + ".apng").creatingDir())
    try writePNG(sheet(small), to: outDir.appendingPathComponent("sheets/" + dance.name + ".png").creatingDir())
    let loops = Int((15.0 / (Double(count) * frameTime)).rounded())     // about 15 s, whole loops
    try await writeMOV(big, loops: loops, to: outDir.appendingPathComponent("mov/" + dance.name + ".mov").creatingDir())
    print(dance.name, count, "frames,", String(format: "%.4f s loop, %d loops in the mov", Double(count) * frameTime, loops))
}
