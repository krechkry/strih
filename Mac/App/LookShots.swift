import AVFoundation
import CoreImage
import SwiftUI
@testable import Bombocut

/// Pictures for the galleries, drawn by the same code as the video.
enum LookShot {
    private static let ctx = CIContext(options: [.cacheIntermediates: false])
    static let size = CGSize(width: 288, height: 176)

    /// A frame of the footage itself, without any look.
    static func raw(_ file: String, _ t: Double) async -> CIImage? {
        let g = AVAssetImageGenerator(asset: AVURLAsset(url: Paths.mediaURL(file)))
        g.appliesPreferredTrackTransform = true
        g.maximumSize = CGSize(width: 480, height: 480)
        g.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 2)
        g.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 2)
        guard let i = try? await g.image(at: CMTime(seconds: max(0, t), preferredTimescale: 600)).image else { return nil }
        let c = CIImage(cgImage: i), k = max(size.width / c.extent.width, size.height / c.extent.height)
        let b = c.transformed(by: CGAffineTransform(scaleX: k, y: k)), e = b.extent
        // (made now, so every tile doesn't read the big one again)
        guard let small = ctx.createCGImage(b, from: CGRect(x: e.midX - size.width / 2, y: e.midY - size.height / 2, width: size.width, height: size.height)) else { return nil }
        return CIImage(cgImage: small)
    }
    static func make(_ i: CIImage) -> CGImage? { ctx.createCGImage(i, from: CGRect(origin: .zero, size: size)) }

    static func look(_ base: CIImage, _ id: String?) -> CIImage { id.map { FilterRenderer.apply(base, FilterLibrary.pick($0)) } ?? base }

    static func effect(_ base: CIImage, _ k: FXKind, at t: Double) -> CIImage {
        var f = ClipFX.factory(k)
        switch k {
        case .censor: return FXRenderer.censored(base, { var c = CensorFX(); c.blockSize = 0.35; return c }())
        case .stopMotion, .slowShutter:   // a picture that moves in steps shows best what they do
            let s = (f.steps?.step ?? 0.1), u = (t / s).rounded(.down) * s
            return shifted(base, dx: sin(u * 2) * 0.1)
        case .cameraShake: f.shake?.intensity = 0.7
        case .dropShadow, .contactShadow:   // on a light table, the picture smaller, so there is somewhere for a shadow to fall
            let k = 0.6, place = CGAffineTransform(scaleX: k, y: k).concatenating(CGAffineTransform(translationX: size.width * (1 - k) / 2, y: size.height * 0.26))
            let img = shadowed(f, base.transformed(by: place))
            return img.composited(over: CIImage(color: CIColor(red: 0.86, green: 0.86, blue: 0.84))).cropped(to: CGRect(origin: .zero, size: size))
        default: break
        }
        return FXRenderer.wholeFrame(base, [f], at: t, size: size, preview: true).cropped(to: CGRect(origin: .zero, size: size))
    }
    /// The shadow itself, as strong as a small picture needs.
    private static func shadowed(_ f: ClipFX, _ i: CIImage) -> CIImage {
        if f.kind == .contactShadow { return FXRenderer.contactShadow(i, f.contactSettings, size: size) }
        var s = f.shadowSettings
        s.distance = max(s.distance, 0.4)
        return FXRenderer.dropShadow(i, s, scale: 1, size: size)
    }
    /// More of them at once, in their order.
    static func effects(_ base: CIImage, _ all: [ClipFX], at t: Double) -> CIImage {
        FXRenderer.wholeFrame(base, all.filter { FXKind.wholeFrame.contains($0.kind) }, at: t, size: size, preview: true).cropped(to: CGRect(origin: .zero, size: size))
    }
    private static func shifted(_ i: CIImage, dx: Double) -> CIImage {
        i.clampedToExtent().transformed(by: CGAffineTransform(translationX: size.width * dx, y: 0)).cropped(to: CGRect(origin: .zero, size: size))
    }

    /// A transition at `p` (0 to 1) between two pictures.
    static func cut(_ a: CIImage, _ b: CIImage, _ c: CutTransition, _ p: Double) -> CIImage {
        let r = CGRect(origin: .zero, size: size), black = CIImage(color: .black).cropped(to: r)
        if let st = c.style { return CutStyleRenderer.draw(st, out: a, into: b, local: p * c.duration, length: c.duration, size: size, preview: true, background: black) }
        let (o, i) = c.poses(p * c.duration, length: c.duration)
        func put(_ x: CIImage, _ q: CutTransition.Pose) -> CIImage {
            let m = CGAffineTransform(translationX: -size.width / 2, y: -size.height / 2).concatenating(CGAffineTransform(scaleX: q.scale, y: q.scale))
                .concatenating(CGAffineTransform(translationX: size.width * (0.5 + q.dx), y: size.height * (0.5 - q.dy)))
            return x.transformed(by: m).applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: q.opacity)])
        }
        return put(b, i).composited(over: put(a, o)).composited(over: black).cropped(to: r)
    }
}

/// One thing in a gallery. Under the mouse it moves, when it is something that moves.
struct LookTile: View {
    let name: String, key: String
    var picked = false
    var moves: Double?
    /// The moment the still picture shows.
    var still = 0.0
    /// A small one stands among the footage and looks like it.
    var high: CGFloat = 76
    let draw: @Sendable (Double) -> CIImage?
    @State private var image: CGImage?
    @State private var from: Date?
    var body: some View {
        let small = high < 70
        VStack(alignment: .leading, spacing: small ? 4 : 5) {
            Ink.control.overlay { ZStack {
                if let from, let moves {
                    SwiftUI.TimelineView(.animation(minimumInterval: 1.0 / 30)) { t in
                        if let i = draw(t.date.timeIntervalSince(from).truncatingRemainder(dividingBy: moves)).flatMap(LookShot.make) { Image(decorative: i, scale: 2).resizable().aspectRatio(contentMode: .fill) }
                    }
                } else if let image { Image(decorative: image, scale: 2).resizable().aspectRatio(contentMode: .fill) }
            } }
            .frame(maxWidth: .infinity).frame(height: high).clipShape(RoundedRectangle(cornerRadius: small ? 7 : 8))
            .overlay(RoundedRectangle(cornerRadius: small ? 7 : 8).stroke(picked ? Ink.pick : Ink.line, lineWidth: picked ? 2 : 1))
            if small { Text(name).font(.system(size: 11)).foregroundStyle(Ink.text).lineLimit(1) }
            else { Text(name).font(.system(size: 12, weight: picked ? .semibold : .regular)).foregroundStyle(picked ? Ink.text : Ink.soft).lineLimit(1) }
        }
        .contentShape(Rectangle()).mouseOver { from = $0 ? Date() : nil }
        .task(id: key) {
            let d = draw, t = still
            image = await Task.detached(priority: .userInitiated) { d(t).flatMap(LookShot.make) }.value
        }
        .accessibilityElement(children: .ignore).accessibilityLabel(name).accessibilityAddTraits(picked ? [.isButton, .isSelected] : .isButton)
    }
}
