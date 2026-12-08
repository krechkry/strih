// Renders SF Symbols to PNG (white on transparent) for the store art feature grid.
//   swift tools/store-art/symbols.swift OUT_DIR name1 name2 ...
import AppKit

let args = CommandLine.arguments
let out = URL(fileURLWithPath: args[1])
try? FileManager.default.createDirectory(at: out, withIntermediateDirectories: true)
let px: CGFloat = 200
/// The app's own icons (ToolLabel in EditorView): a symbol with a small one on top.
let composite: [String: (String, String, CGFloat, CGFloat, CGFloat)] = [
    "bombo.autoMix": ("music.note", "sparkles", 0.5, 0.45, -0.2),   // base, badge, badge size, dx, dy (of the icon)
]
for name in args.dropFirst(2) {
    if let (base, badge, k, dx, dy) = composite[name] {
        let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(px), pixelsHigh: Int(px), bitsPerSample: 8,
                                   samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                   bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        for (sym, size, ox, oy, wt) in [(base, 1.0 as CGFloat, 0 as CGFloat, 0 as CGFloat, NSFont.Weight.medium), (badge, k, dx, dy, NSFont.Weight.bold)] {
            let cfg = NSImage.SymbolConfiguration(pointSize: 120, weight: wt)
                .applying(NSImage.SymbolConfiguration(paletteColors: [.white]))
            let im = NSImage(systemSymbolName: sym, accessibilityDescription: nil)!.withSymbolConfiguration(cfg)!
            let s = im.size
            let f = min(px * 0.62 / s.width, px * 0.62 / s.height) * size
            let w = s.width * f, h = s.height * f
            im.draw(in: NSRect(x: (px - w) / 2 + ox * px - (size < 1 ? 0 : px * 0.06), y: (px - h) / 2 - oy * px, width: w, height: h))
        }
        NSGraphicsContext.restoreGraphicsState()
        try! rep.representation(using: .png, properties: [:])!.write(to: out.appendingPathComponent(name + ".png"))
        continue
    }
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
