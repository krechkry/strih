// Renders SF Symbols to PNG (white on transparent) for the store art feature grid.
//   swift tools/store-art/symbols.swift OUT_DIR name1 name2 ...
import AppKit

let args = CommandLine.arguments
let out = URL(fileURLWithPath: args[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let px: CGFloat = 200
for name in args.dropFirst(2) {
    let cfg = NSImage.SymbolConfiguration(pointSize: 120, weight: .medium)
        .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
    guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else {
        print("missing \(name)"); continue
    }
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(px), pixelsHigh: Int(px), bitsPerSample: 8,
                               samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                               bytesPerRow: 0, bitsPerPixel: 0)!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    let s = sym.size
    let k = min(px * 0.8 / s.width, px * 0.8 / s.height)
    let r = NSRect(x: (px - s.width * k) / 2, y: (px - s.height * k) / 2, width: s.width * k, height: s.height * k)
    sym.draw(in: r)
    NSGraphicsContext.restoreGraphicsState()
    try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
}
