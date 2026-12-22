// THROWAWAY: just enough UIKit on AppKit to see whether the iPhone core compiles for native macOS.
@_exported import AppKit
public typealias UIImage = NSImage
public typealias UIColor = NSColor
public typealias UIFont = NSFont
public typealias UIBezierPath = NSBezierPath
public extension NSImage {
    convenience init(cgImage: CGImage) { self.init(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height)) }
    convenience init(cgImage: CGImage, scale: CGFloat, orientation: Int) { self.init(cgImage: cgImage, size: NSSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale)) }
    convenience init?(systemName: String) { self.init(systemSymbolName: systemName, accessibilityDescription: nil) }
    var cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }
    func jpegData(compressionQuality q: CGFloat) -> Data? { cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: q]) } }
    func pngData() -> Data? { cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) } }
}
public final class UIGraphicsImageRendererFormat {
    public var scale: CGFloat = 1, opaque = false
    public enum Range { case standard, extended, automatic }
    public var preferredRange = Range.standard
    public init() {}
    public static func `default`() -> UIGraphicsImageRendererFormat { .init() }
}
public struct UIGraphicsImageRendererContext { public let cgContext: CGContext }
public final class UIGraphicsImageRenderer {
    let size: CGSize, format: UIGraphicsImageRendererFormat
    public init(size: CGSize, format: UIGraphicsImageRendererFormat = .init()) { self.size = size; self.format = format }
    public func image(_ draw: (UIGraphicsImageRendererContext) -> Void) -> NSImage {
        let w = max(1, Int(size.width * format.scale)), h = max(1, Int(size.height * format.scale))
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.translateBy(x: 0, y: CGFloat(h)); c.scaleBy(x: format.scale, y: -format.scale)   // UIKit: y down
        let old = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        draw(.init(cgContext: c))
        NSGraphicsContext.current = old
        return NSImage(cgImage: c.makeImage()!, size: size)
    }
}
public extension NSFont { var lineHeight: CGFloat { ascender - descender + leading } }
public extension UIGraphicsImageRendererContext { func fill(_ r: CGRect) { cgContext.fill(r) } }
public extension NSImage {
    func draw(at p: CGPoint) { draw(in: CGRect(origin: p, size: size)) }
    enum Mode { case alwaysOriginal, alwaysTemplate }
    func withTintColor(_ c: NSColor, renderingMode: Mode) -> NSImage { let i = copy() as! NSImage; i.lockFocus(); c.set(); NSRect(origin: .zero, size: size).fill(using: .sourceAtop); i.unlockFocus(); return i }
    convenience init?(systemName: String, withConfiguration c: SymbolConfiguration?) { self.init(systemSymbolName: systemName, accessibilityDescription: nil) }
}
public extension NSBezierPath { convenience init(roundedRect r: CGRect, cornerRadius c: CGFloat) { self.init(roundedRect: r, xRadius: c, yRadius: c) } }
