import AppKit
for a in CommandLine.arguments.dropFirst() { let r = NSBitmapImageRep(data: try! Data(contentsOf: URL(fileURLWithPath: a)))!; let w = r.pixelsWide; var y = r.pixelsHigh - 1
    func blank(_ y: Int) -> Bool { stride(from: 60, to: w - 60, by: 7).allSatisfy { let c = r.colorAt(x: $0, y: y)!; return c.brightnessComponent < 0.05 } }
    while y > 100, blank(y) { y -= 2 }
    let cg = r.cgImage!.cropping(to: CGRect(x: 0, y: 0, width: w, height: min(r.pixelsHigh, y + 110)))!
    try! NSBitmapImageRep(cgImage: cg).representation(using: .jpeg, properties: [.compressionFactor: 0.88])!.write(to: URL(fileURLWithPath: a.replacingOccurrences(of: ".png", with: ".jpg"))); print(a, w, y + 110) }
