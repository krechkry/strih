import AppKit
import CoreImage
import Darwin

// The shared code (Engine, Model, Import) draws pictures and text with UIKit's names. On the Mac the same things are
// AppKit's. This file gives them UIKit's names and UIKit's direction (y down), so the shared files stay one copy.

typealias UIImage = NSImage
typealias UIColor = NSColor
typealias UIFont = NSFont
typealias UIBezierPath = NSBezierPath

extension NSImage {
    enum Orientation { case up }
    enum TintMode { case alwaysOriginal, alwaysTemplate }

    convenience init(cgImage: CGImage) {
        self.init(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }

    convenience init(cgImage: CGImage, scale: CGFloat, orientation: Orientation) {
        self.init(cgImage: cgImage, size: NSSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale))
    }

    convenience init?(systemName: String) { self.init(systemSymbolName: systemName, accessibilityDescription: nil) }

    convenience init?(systemName: String, withConfiguration c: SymbolConfiguration?) {
        guard let base = NSImage(systemSymbolName: systemName, accessibilityDescription: nil) else { return nil }
        let i = c.flatMap { base.withSymbolConfiguration($0) } ?? base
        self.init(size: i.size, flipped: false) { r in i.draw(in: r); return true }
    }

    /// AppKit turns a picture the right way up while reading it, so there is no other orientation here.
    var imageOrientation: Orientation { .up }
    var scale: CGFloat { cgImage.map { size.width > 0 ? CGFloat($0.width) / size.width : 1 } ?? 1 }
    var cgImage: CGImage? { cgImage(forProposedRect: nil, context: nil, hints: nil) }

    func jpegData(compressionQuality q: CGFloat) -> Data? {
        cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .jpeg, properties: [.compressionFactor: q]) }
    }

    func pngData() -> Data? {
        cgImage.flatMap { NSBitmapImageRep(cgImage: $0).representation(using: .png, properties: [:]) }
    }

    /// Decoded now, on this thread, not when it is first drawn.
    func preparingForDisplay() -> NSImage? {
        guard let cg = cgImage else { return nil }
        let f = UIGraphicsImageRendererFormat()
        return UIGraphicsImageRenderer(size: CGSize(width: cg.width, height: cg.height), format: f).image { c in
            c.cgContext.draw(cg, upright: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        }
    }

    func draw(at p: CGPoint) { draw(in: CGRect(origin: p, size: size)) }

    func withTintColor(_ color: NSColor, renderingMode: TintMode = .alwaysOriginal) -> NSImage {
        let base = self
        return NSImage(size: size, flipped: false) { r in
            base.draw(in: r)
            color.set()
            r.fill(using: .sourceAtop)
            return true
        }
    }
}

extension CGContext {
    /// Draws a picture the right way up in a context whose y goes down.
    func draw(_ cg: CGImage, upright r: CGRect) {
        saveGState()
        translateBy(x: r.minX, y: r.maxY)
        scaleBy(x: 1, y: -1)
        draw(cg, in: CGRect(origin: .zero, size: r.size))
        restoreGState()
    }
}

extension NSFont {
    var lineHeight: CGFloat { ascender - descender + leading }
}

extension NSBezierPath {
    convenience init(roundedRect r: CGRect, cornerRadius c: CGFloat) { self.init(roundedRect: r, xRadius: c, yRadius: c) }
    func addLine(to p: CGPoint) { line(to: p) }
}

final class UIGraphicsImageRendererFormat {
    enum Range { case automatic, extended, standard, unspecified }
    var scale: CGFloat = 1
    var opaque = false
    var preferredRange = Range.standard
    static func `default`() -> UIGraphicsImageRendererFormat { .init() }
}

struct UIGraphicsImageRendererContext {
    let cgContext: CGContext
    func fill(_ r: CGRect) { cgContext.fill(r) }
}

/// Draws into a picture off screen, y down like on the iPhone. AppKit's text, colors and paths draw into it too.
final class UIGraphicsImageRenderer {
    private let size: CGSize
    private let format: UIGraphicsImageRendererFormat

    init(size: CGSize, format: UIGraphicsImageRendererFormat = .init()) {
        self.size = size
        self.format = format
    }

    func image(_ draw: (UIGraphicsImageRendererContext) -> Void) -> NSImage {
        let w = max(1, Int((size.width * format.scale).rounded(.up)))
        let h = max(1, Int((size.height * format.scale).rounded(.up)))
        let info = format.opaque ? CGImageAlphaInfo.noneSkipLast : .premultipliedLast
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info.rawValue) else { return NSImage(size: size) }
        c.translateBy(x: 0, y: CGFloat(h))
        c.scaleBy(x: format.scale, y: -format.scale)
        let old = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: true)
        draw(UIGraphicsImageRendererContext(cgContext: c))
        NSGraphicsContext.current = old
        guard let cg = c.makeImage() else { return NSImage(size: size) }
        return NSImage(cgImage: cg, size: size)
    }
}

/// iOS tells an app how much memory it may still take before it is closed. A Mac has no such limit (it swaps), so this
/// is what is free or quickly freed right now.
func os_proc_available_memory() -> Int {
    var stats = vm_statistics64()
    var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.size / MemoryLayout<integer_t>.size)
    let ok = withUnsafeMutablePointer(to: &stats) {
        $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { host_statistics64(mach_host_self(), HOST_VM_INFO64, $0, &count) }
    }
    guard ok == KERN_SUCCESS else { return Int(ProcessInfo.processInfo.physicalMemory / 4) }
    return Int(UInt64(stats.free_count) + UInt64(stats.inactive_count) + UInt64(stats.purgeable_count)) * Int(vm_kernel_page_size)
}

/// iOS's spelling dictionary, asked the same way; on the Mac it is the system's spell checker.
@MainActor
struct UITextChecker {
    static var availableLanguages: [String] { NSSpellChecker.shared.availableLanguages }

    func rangeOfMisspelledWord(in s: String, range: NSRange, startingAt: Int, wrap: Bool, language: String) -> NSRange {
        let r = NSSpellChecker.shared.checkSpelling(of: s, startingAt: startingAt, language: language, wrap: wrap,
                                                    inSpellDocumentWithTag: 0, wordCount: nil)
        return r.length == 0 ? NSRange(location: NSNotFound, length: 0) : r
    }

    func guesses(forWordRange range: NSRange, in s: String, language: String) -> [String]? {
        NSSpellChecker.shared.guesses(forWordRange: range, in: s, language: language, inSpellDocumentWithTag: 0)
    }
}
