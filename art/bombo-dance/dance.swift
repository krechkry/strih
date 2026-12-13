// Bombo dances: Bombo with a body (lime bean, noodle arms and legs) doing chill moves at 132 BPM.
// Stop motion: 6 drawings per beat (13.2 fps), every drawing slightly redrawn ("line boil").
// Run: swift dance.swift [out folder] [names...]   (see README.md)
import AVFoundation
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Timing

let bpm = 132.0
let beat = 60.0 / bpm               // 0.4545 s
let perBeat = 6                     // drawings per beat: 13.2 fps, "on twos"
let frameTime = beat / Double(perBeat)   // 5/66 s

// MARK: - Look

let lime = (r: 0xE8, g: 0xFD, b: 0x6E)
let dark = (r: 0x16, g: 0x16, b: 0x16)
let ground: CGFloat = 482           // feet line in the 512 unit canvas (y down)

enum Style: String { case outline, lime }

// MARK: - Small math

typealias P = CGPoint
func + (a: P, b: P) -> P { P(x: a.x + b.x, y: a.y + b.y) }
func - (a: P, b: P) -> P { P(x: a.x - b.x, y: a.y - b.y) }
func * (a: P, k: CGFloat) -> P { P(x: a.x * k, y: a.y * k) }
func len(_ a: P) -> CGFloat { (a.x * a.x + a.y * a.y).squareRoot() }
func rot(_ a: P, _ t: CGFloat) -> P { P(x: a.x * cos(t) - a.y * sin(t), y: a.x * sin(t) + a.y * cos(t)) }
func mix(_ a: CGFloat, _ b: CGFloat, _ t: CGFloat) -> CGFloat { a + (b - a) * t }
func mixP(_ a: P, _ b: P, _ t: CGFloat) -> P { P(x: mix(a.x, b.x, t), y: mix(a.y, b.y, t)) }
/// 0 at beat off, 1 on the beat (the "down" of a groove), soft.
func onBeat(_ p: Double, sharp: Double = 1.4) -> CGFloat { CGFloat(pow((cos(2 * .pi * p) + 1) / 2, sharp)) }
func cosB(_ p: Double, _ period: Double, _ lag: Double = 0) -> CGFloat { CGFloat(cos(2 * .pi * (p - lag) / period)) }
func sinB(_ p: Double, _ period: Double, _ lag: Double = 0) -> CGFloat { CGFloat(sin(2 * .pi * (p - lag) / period)) }

/// Two bone reach from `a` toward `b`; the joint bends to the left of a->b when `sign` > 0.
func ik(_ a: P, _ b: P, _ l1: CGFloat, _ l2: CGFloat, _ sign: CGFloat) -> P {
    let v = b - a
    let d = max(0.01, min(len(v), l1 + l2 - 0.5))
    let dir = v * (1 / max(len(v), 0.01))
    let along = (l1 * l1 - l2 * l2 + d * d) / (2 * d)
    let h = max(0, l1 * l1 - along * along).squareRoot()
    return a + dir * along + P(x: dir.y, y: -dir.x) * (h * sign)
}

// MARK: - Pose

struct Pose {
    var hip = P(x: 0, y: 0)         // hip offset from rest (px, y down)
    var tilt: CGFloat = 0           // body lean (radians, + = clockwise)
    var squash: CGFloat = 1         // body height
    var turn: CGFloat = 0           // -1...1 face looks left/right, body narrows
    var back = false                // seen from the back (spin)
    var look = P(x: 0, y: 0)        // face shift on the body
    var eyes: CGFloat = 1           // 1 open, 0 happy closed
    var handL = P(x: -24, y: -48)   // hands in body space (from the hip, y down, turns with the body)
    var handR = P(x: 24, y: -60)
    var elbowL: CGFloat = 1         // elbow bend side (when no elbow point is given)
    var elbowR: CGFloat = -1
    var elbowAtL: P? = nil          // elbow point in body space (crossed arms)
    var elbowAtR: P? = nil
    var frontArm = 1                // which arm is drawn last (0 left, 1 right)
    var footL = P(x: -88, y: 0)     // feet on the floor (x from centre, y lift)
    var footR = P(x: 88, y: 0)
    var tuftLag: CGFloat = 0        // the hair sprout trails the motion
}

struct Dance {
    let name: String        // file name
    let title: String       // shown in the app
    let beats: Int
    let pose: (Double) -> Pose   // p = beats since the loop start
}

let restHipY: CGFloat = ground - 122

// MARK: - Line boil

struct Boil {
    let a1: Double, a2: Double, a3: Double, a4: Double, shift: P
    init(seed: Int) {
        var s = UInt64(seed &* 2654435761 &+ 97)
        func r() -> Double { s = s &* 6364136223846793005 &+ 1442695040888963407; return Double(s >> 11) / Double(1 << 53) }
        a1 = r() * 6.28; a2 = r() * 6.28; a3 = r() * 6.28; a4 = r() * 6.28
        shift = P(x: CGFloat(r() - 0.5) * 1.6, y: CGFloat(r() - 0.5) * 1.2)
    }
    func at(_ p: P) -> P {
        let x = Double(p.x), y = Double(p.y)
        let dx = 1.6 * sin(x * 0.045 + y * 0.021 + a1) + 0.7 * sin(y * 0.11 + a2)
        let dy = 1.6 * sin(y * 0.043 - x * 0.018 + a3) + 0.7 * sin(x * 0.12 + a4)
        return P(x: p.x + CGFloat(dx), y: p.y + CGFloat(dy)) + shift
    }
}

// MARK: - Drawing

final class Painter {
    let ctx: CGContext
    let style: Style
    let boil: Boil
    let ol: CGFloat = 5.5

    init(ctx: CGContext, style: Style, boil: Boil) { self.ctx = ctx; self.style = style; self.boil = boil }

    func path(_ pts: [P], closed: Bool) -> CGPath {
        let m = CGMutablePath()
        let q = pts.map(boil.at)
        guard q.count > 1 else { return m }
        // smooth through the points (midpoint quads)
        if closed {
            m.move(to: mixP(q[q.count - 1], q[0], 0.5))
            for i in 0..<q.count { m.addQuadCurve(to: mixP(q[i], q[(i + 1) % q.count], 0.5), control: q[i]) }
            m.closeSubpath()
        } else {
            m.move(to: q[0])
            for i in 1..<(q.count - 1) { m.addQuadCurve(to: mixP(q[i], q[i + 1], 0.5), control: q[i]) }
            m.addLine(to: q[q.count - 1])
        }
        return m
    }

    func setDark() {
        if style == .lime { ctx.setBlendMode(.clear) } else { ctx.setBlendMode(.normal) }
        let c = CGColor(srgbRed: CGFloat(dark.r) / 255, green: CGFloat(dark.g) / 255, blue: CGFloat(dark.b) / 255, alpha: 1)
        ctx.setFillColor(c); ctx.setStrokeColor(c)
    }
    func setLime() {
        ctx.setBlendMode(.normal)
        let c = CGColor(srgbRed: CGFloat(lime.r) / 255, green: CGFloat(lime.g) / 255, blue: CGFloat(lime.b) / 255, alpha: 1)
        ctx.setFillColor(c); ctx.setStrokeColor(c)
    }

    /// A filled lime shape with its dark outline (or a cut gap in the lime style).
    func blob(_ pts: [P]) {
        let p = path(pts, closed: true)
        setDark(); ctx.setLineWidth(ol * 2); ctx.setLineJoin(.round)
        ctx.addPath(p); ctx.strokePath()
        setLime(); ctx.addPath(p); ctx.fillPath()
    }

    /// A noodle (thick round line) with its outline.
    func noodle(_ pts: [P], width: CGFloat) {
        let p = path(pts, closed: false)
        ctx.setLineCap(.round); ctx.setLineJoin(.round)
        setDark(); ctx.setLineWidth(width + ol * 2); ctx.addPath(p); ctx.strokePath()
        setLime(); ctx.setLineWidth(width); ctx.addPath(p); ctx.strokePath()
    }

    /// Dark marks on the face (eyes, smile): cut out in the lime style.
    func mark(_ pts: [P], width: CGFloat, closed: Bool = false) {
        let p = path(pts, closed: closed)
        setDark(); ctx.setLineCap(.round); ctx.setLineJoin(.round)
        if closed { ctx.addPath(p); ctx.fillPath() } else { ctx.setLineWidth(width); ctx.addPath(p); ctx.strokePath() }
        setLime()
    }
}

func ellipse(_ c: P, _ rx: CGFloat, _ ry: CGFloat, _ t: CGFloat = 0, n: Int = 28) -> [P] {
    (0..<n).map { i in
        let a = CGFloat(i) / CGFloat(n) * 2 * .pi
        return c + rot(P(x: rx * cos(a), y: ry * sin(a)), t)
    }
}

/// A curve from a through k (at the middle) to b.
func bend(_ a: P, _ k: P, _ b: P, n: Int = 14) -> [P] {
    let c = k * 2 - (a + b) * 0.5
    return (0...n).map { i in
        let t = CGFloat(i) / CGFloat(n), u = 1 - t
        return a * (u * u) + c * (2 * u * t) + b * (t * t)
    }
}

/// Draws Bombo in `pose` into a 512 x 512 unit canvas (y down).
func drawBombo(_ pose: Pose, painter pt: Painter) {
    let cx: CGFloat = 256
    let hip = P(x: cx, y: restHipY) + pose.hip
    let rx: CGFloat = 90 * (1 - 0.16 * abs(pose.turn)), ry: CGFloat = 110
    let sq = pose.squash
    // body space -> canvas (body space: from the hip, y down, x across, leans with tilt)
    func B(_ p: P) -> P { hip + rot(P(x: p.x * (1 - 0.16 * abs(pose.turn)), y: p.y * sq), pose.tilt) }
    let centreY: CGFloat = -ry * 0.82

    // legs (behind the body)
    let legL: CGFloat = 66
    for side in [-1, 1] as [CGFloat] {
        let h = B(P(x: side * 40, y: -6))
        let f0 = side < 0 ? pose.footL : pose.footR
        let foot = P(x: cx + pose.hip.x * 0.15 + f0.x, y: ground - 12 - f0.y)
        let knee = ik(h, foot, legL, legL, side < 0 ? -1 : 1)
        pt.noodle(bend(h, knee, foot), width: 17)
        let toe = side * (pose.back ? 0.0 : 1.0)
        pt.blob(ellipse(foot + P(x: toe * 9 + side * 2, y: 6), 21, 11, toe * 0.12))
    }

    // arms behind the body when seen from the back
    func arm(_ side: CGFloat) {
        let sh = B(P(x: side * 80, y: centreY + 22))
        let hand = B(side < 0 ? pose.handL : pose.handR)
        let at = side < 0 ? pose.elbowAtL : pose.elbowAtR
        let elbow = at.map(B) ?? ik(sh, hand, 58, 58, side < 0 ? pose.elbowL : pose.elbowR)
        if at != nil {
            pt.noodle([sh, mixP(sh, elbow, 0.5), mixP(sh, elbow, 0.85), elbow, mixP(elbow, hand, 0.15), mixP(elbow, hand, 0.5), hand], width: 15)
        } else {
            pt.noodle(bend(sh, elbow, hand), width: 15)
        }
        pt.blob(ellipse(hand, 11, 11))
    }
    if pose.back { arm(-1); arm(1) }

    // body: a bean, a bit wider at the bottom
    var body: [P] = []
    let n = 44
    for i in 0..<n {
        let a = CGFloat(i) / CGFloat(n) * 2 * .pi
        let w = rx * (1 + 0.07 * sin(a))
        body.append(B(P(x: w * cos(a) / (1 - 0.16 * abs(pose.turn)), y: centreY + ry * sin(a))))
    }
    // the sprout on top (drawn before the body so the body covers its root)
    let top = B(P(x: 4, y: centreY - ry + 6))
    let tip = B(P(x: 10 - pose.tuftLag * 10, y: centreY - ry - 26))
    let curl = B(P(x: 24 - pose.tuftLag * 8, y: centreY - ry - 22))
    pt.noodle(bend(top, tip, curl, n: 10), width: 7)
    pt.blob(body)

    // face
    if !pose.back {
        let k: CGFloat = 100
        let fc = P(x: pose.turn * 34 + pose.look.x, y: centreY - 26 + pose.look.y)
        for side in [-1, 1] as [CGFloat] {
            let e = fc + P(x: side * k * 0.2 * (1 - 0.18 * side * pose.turn), y: -k * 0.2)
            if pose.eyes > 0.5 {
                pt.mark(ellipse(B(e), k * 0.085, k * 0.125 * pose.eyes, pose.tilt, n: 16), width: 0, closed: true)
            } else {
                pt.mark(bend(B(e + P(x: -k * 0.09, y: 3)), B(e + P(x: 0, y: -7)), B(e + P(x: k * 0.09, y: 3)), n: 8), width: 6)
            }
        }
        let a = fc + P(x: -k * 0.24, y: k * 0.1), b = fc + P(x: k * 0.24, y: k * 0.1)
        pt.mark(bend(B(a), B(fc + P(x: 0, y: k * 0.23)), B(b), n: 10), width: k * 0.09)
    }

    if !pose.back {
        if pose.frontArm == 1 { arm(-1); arm(1) } else { arm(1); arm(-1) }
    }
}

// MARK: - The dances (p = beats from the loop start; the down of each groove lands on the beat)

let crossed = (l: P(x: 40, y: -50), r: P(x: -40, y: -64), el: P(x: -64, y: -26), er: P(x: 66, y: -36))

let dances: [Dance] = [
    // 1. knee bounce with crossed arms, swaying side to side, eyes closed on the second bar half
    Dance(name: "bombo-groove", title: "Groove", beats: 4) { p in
        var s = Pose()
        let d = onBeat(p)
        s.hip = P(x: 12 * cosB(p, 2), y: 20 * d)
        s.tilt = 0.07 * cosB(p, 2, 0.15)
        s.squash = 1 - 0.04 * d
        s.look = P(x: 5 * cosB(p, 2, 0.3), y: 3 * d)
        s.eyes = (p >= 2 && p < 3.6) ? 0 : 1
        s.handL = crossed.l + P(x: 0, y: 3 * d)
        s.handR = crossed.r + P(x: 0, y: 3 * d)
        s.elbowAtL = crossed.el + P(x: 0, y: 2 * d); s.elbowAtR = crossed.er + P(x: 0, y: 2 * d)
        s.tuftLag = 1.2 * sinB(p, 2, 0.2)
        return s
    },
]

// MARK: - Rendering

func render(_ dance: Dance, style: Style, frame i: Int, size: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: size * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.clear(CGRect(x: 0, y: 0, width: size, height: size))
    let k = CGFloat(size) / 512
    ctx.translateBy(x: 0, y: CGFloat(size)); ctx.scaleBy(x: k, y: -k)
    let seed = i + 1000 * (dances.firstIndex { $0.name == dance.name } ?? 0)
    let pose = dance.pose(Double(i) / Double(perBeat))
    drawBombo(pose, painter: Painter(ctx: ctx, style: style, boil: Boil(seed: seed)))
    return ctx.makeImage()!
}

/// Frame delays in centiseconds so every loop ends exactly where it should (rounded on the running time).
func gifDelays(_ count: Int) -> [Int] {
    (0..<count).map { i in
        Int((Double(i + 1) * frameTime * 100).rounded()) - Int((Double(i) * frameTime * 100).rounded())
    }
}

// MARK: - GIF writer (own, small palette, every frame replaces the last one)

func rgba(_ img: CGImage) -> [UInt8] {
    let w = img.width, h = img.height
    var buf = [UInt8](repeating: 0, count: w * h * 4)
    let ctx = CGContext(data: &buf, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.draw(img, in: CGRect(x: 0, y: 0, width: w, height: h))
    return buf
}

/// Palette: 0 = see-through, then 15 steps from dark to lime (the soft edge between outline and fill).
let palette: [(Int, Int, Int)] = [(0, 0, 0)] + (0..<15).map { i in
    let t = Double(i) / 14
    return (Int((Double(dark.r) + Double(lime.r - dark.r) * t).rounded()),
            Int((Double(dark.g) + Double(lime.g - dark.g) * t).rounded()),
            Int((Double(dark.b) + Double(lime.b - dark.b) * t).rounded()))
}

func indexed(_ px: [UInt8]) -> [UInt8] {
    var out = [UInt8](repeating: 0, count: px.count / 4)
    for j in 0..<out.count {
        let a = Int(px[j * 4 + 3])
        if a < 128 { continue }
        // un-premultiply green (lime and dark differ most there), place on the dark..lime ramp
        let g = Double(px[j * 4 + 1]) * 255 / Double(a)
        let t = (g - Double(dark.g)) / Double(lime.g - dark.g)
        out[j] = UInt8(1 + max(0, min(14, Int((t * 14).rounded()))))
    }
    return out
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

func writeGIF(_ frames: [CGImage], delays: [Int], to url: URL) throws {
    let w = frames[0].width, h = frames[0].height
    var d = Data("GIF89a".utf8)
    func u16(_ v: Int) { d.append(UInt8(v & 0xFF)); d.append(UInt8(v >> 8)) }
    u16(w); u16(h)
    d.append(contentsOf: [0xF3, 0, 0])                  // global palette, 16 colours
    for c in palette { d.append(contentsOf: [UInt8(c.0), UInt8(c.1), UInt8(c.2)]) }
    d.append(contentsOf: [0x21, 0xFF, 0x0B] + Array("NETSCAPE2.0".utf8) + [3, 1, 0, 0, 0])   // loop forever
    for (f, img) in frames.enumerated() {
        d.append(contentsOf: [0x21, 0xF9, 4, 0x09])     // dispose: clear to see-through, has see-through colour
        u16(delays[f]); d.append(contentsOf: [0, 0])
        d.append(0x2C); u16(0); u16(0); u16(w); u16(h); d.append(0)
        d.append(4)
        let codes = lzw(indexed(rgba(img)), minSize: 4)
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

func writeAPNG(_ frames: [CGImage], to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, frames.count, nil) else {
        throw CocoaError(.fileWriteUnknown)
    }
    CGImageDestinationSetProperties(dest, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGLoopCount: 0]] as CFDictionary)
    for (i, f) in frames.enumerated() {
        // whole milliseconds, rounded on the running time so the loop stays on the beat
        let delay = ((Double(i + 1) * frameTime * 1000).rounded() - (Double(i) * frameTime * 1000).rounded()) / 1000
        CGImageDestinationAddImage(dest, f, [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: delay]] as CFDictionary)
    }
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
}

func writePNG(_ img: CGImage, to url: URL) throws {
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
    CGImageDestinationAddImage(dest, img, nil)
    guard CGImageDestinationFinalize(dest) else { throw CocoaError(.fileWriteUnknown) }
}

/// HEVC with alpha .mov, the loop repeated `loops` times, frames on exact 1/66 s ticks (one beat = 30 ticks).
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
    let tick = Int64(5)                      // one drawing = 5/66 s
    var t: Int64 = 0
    for _ in 0..<loops {
        for f in frames {
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
            CVPixelBufferLockBaseAddress(pb!, [])
            let c = CGContext(data: CVPixelBufferGetBaseAddress(pb!), width: w, height: h, bitsPerComponent: 8,
                              bytesPerRow: CVPixelBufferGetBytesPerRow(pb!), space: CGColorSpace(name: CGColorSpace.sRGB)!,
                              bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
            c.clear(CGRect(x: 0, y: 0, width: w, height: h))
            c.draw(f, in: CGRect(x: 0, y: 0, width: w, height: h))
            CVPixelBufferUnlockBaseAddress(pb!, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(2)) }
            adaptor.append(pb!, withPresentationTime: CMTime(value: t, timescale: 66))
            t += tick
        }
    }
    input.markAsFinished()
    writer.endSession(atSourceTime: CMTime(value: t, timescale: 66))
    await writer.finishWriting()
    if writer.status != .completed { throw writer.error ?? CocoaError(.fileWriteUnknown) }
}

/// All frames side by side on grey, to look at the drawings.
func sheet(_ frames: [CGImage], cols: Int) -> CGImage {
    let s = frames[0].width, rows = (frames.count + cols - 1) / cols
    let ctx = CGContext(data: nil, width: s * cols, height: s * rows, bitsPerComponent: 8, bytesPerRow: s * cols * 4,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for (i, f) in frames.enumerated() {
        let r = CGRect(x: (i % cols) * s, y: (rows - 1 - i / cols) * s, width: s, height: s)
        ctx.setFillColor(gray: (i / perBeat) % 2 == 0 ? 0.30 : 0.36, alpha: 1); ctx.fill(r)
        ctx.draw(f, in: r)
    }
    return ctx.makeImage()!
}

// MARK: - Main

let args = Array(CommandLine.arguments.dropFirst())
let outDir = URL(fileURLWithPath: args.first ?? "out", isDirectory: true)
let only = Set(args.dropFirst())
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

for dance in dances where only.isEmpty || only.contains(dance.name) {
    let count = dance.beats * perBeat
    for style in [Style.outline, .lime] {
        let suffix = style == .outline ? "" : "-lime"
        let base = dance.name + suffix
        let big = (0..<count).map { render(dance, style: style, frame: $0, size: 1080) }
        let small = (0..<count).map { render(dance, style: style, frame: $0, size: 512) }
        try writeGIF(small, delays: gifDelays(count), to: outDir.appendingPathComponent(base + ".gif"))
        try writeAPNG(big, to: outDir.appendingPathComponent(base + ".png"))
        try writePNG(sheet(small, cols: perBeat), to: outDir.appendingPathComponent("sheets/" + base + ".png").creatingDir())
        // about 15 s for socials (whole loops)
        let loops = max(1, Int((15.0 / (Double(dance.beats) * beat)).rounded()))
        try await writeMOV(big, loops: loops, to: outDir.appendingPathComponent("mov/" + base + ".mov").creatingDir())
        print(base, count, "frames,", String(format: "%.4f s loop", Double(count) * frameTime))
    }
}

extension URL {
    func creatingDir() -> URL {
        try? FileManager.default.createDirectory(at: deletingLastPathComponent(), withIntermediateDirectories: true)
        return self
    }
}
