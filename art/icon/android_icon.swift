// The Android launcher icon, from the iPhone's own art (Assets.xcassets/AppIcon.appiconset/icon-dark.png).
//
//     swift art/icon/android_icon.swift        (from the repo root)
//
// Writes mipmap-*/ic_launcher_foreground.png: the lime art on a transparent 108 dp canvas. The background is the color
// ic_launcher_background, and the same picture is the one-color (themed) icon. A launcher shows the middle 72 dp in its
// own shape: the guy stands on the bottom edge like on the iPhone, a little smaller, so a circle doesn't cut his hands.
import AppKit

let scale = 0.86        // of the iPhone icon, inside the 72 dp a launcher shows
let art = NSImage(contentsOfFile: "Bombocut/Assets.xcassets/AppIcon.appiconset/icon-dark.png")!
    .cgImage(forProposedRect: nil, context: nil, hints: nil)!
let out = "android/app/src/main/res"

for (name, px) in [("mdpi", 108), ("hdpi", 162), ("xhdpi", 216), ("xxhdpi", 324), ("xxxhdpi", 432)] {
    let c = CGContext(data: nil, width: px, height: px, bitsPerComponent: 8, bytesPerRow: 0,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    c.interpolationQuality = .high
    let p = Double(px), shown = p * 72 / 108, size = shown * scale
    // the two thin tips of the body left and right of the board, under the hands: specks at this size
    let bottom = (p - shown) / 2
    c.clip(to: CGRect(x: 0, y: bottom + size * 22 / 1024, width: p, height: p))
    c.draw(art, in: CGRect(x: (p - size) / 2, y: bottom, width: size, height: size))
    let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
    try! png.write(to: URL(fileURLWithPath: "\(out)/mipmap-\(name)/ic_launcher_foreground.png"))
}
print("wrote ic_launcher_foreground.png for five densities")
