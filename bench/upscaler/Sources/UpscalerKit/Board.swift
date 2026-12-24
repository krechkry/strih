import AppKit
import CoreGraphics
import Foundation

/// Side by side pictures with labels, readable on a phone.
public enum Board {
    public struct Cell {
        public var title: String, note: String, image: CGImage?
        public init(_ title: String, _ note: String, _ image: CGImage?) {
            self.title = title
            self.note = note
            self.image = image
        }
    }

    static let gap = 14, label = 62

    /// Cells of one size in columns under a title. Pictures are drawn dot by dot, never resized.
    public static func draw(title: String, lines: [String], cells: [Cell], columns: Int, cell: (w: Int, h: Int)) -> CGImage {
        let w = columns * cell.w + (columns + 1) * gap
        let text = NSMutableAttributedString()
        text.append(line(title, 38, .bold, .white))
        for l in lines { text.append(line("\n" + l, 25, .regular, NSColor(white: 0.75, alpha: 1))) }
        let head = Int(text.boundingRect(with: CGSize(width: Double(w - 2 * gap), height: 4000), options: [.usesLineFragmentOrigin]).height.rounded(.up)) + 2 * gap
        let rows = (cells.count + columns - 1) / columns
        let h = head + rows * (cell.h + label + gap)
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: Picture.space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setFillColor(CGColor(gray: 0.09, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.interpolationQuality = .none
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: c, flipped: false)
        text.draw(with: CGRect(x: gap, y: h - head + gap / 2, width: w - 2 * gap, height: head - gap), options: [.usesLineFragmentOrigin])
        for (i, x) in cells.enumerated() {
            let left = gap + (i % columns) * (cell.w + gap), top = h - head - (i / columns) * (cell.h + label + gap)
            line(x.title, 27, .semibold, .white).draw(at: CGPoint(x: left, y: top - 32))
            line(x.note, 20, .regular, NSColor(red: 0.91, green: 1, blue: 0.4, alpha: 1)).draw(at: CGPoint(x: left, y: top - 57))
            if let m = x.image {
                c.draw(m, in: CGRect(x: left + (cell.w - m.width) / 2, y: top - label - cell.h + (cell.h - m.height) / 2, width: m.width, height: m.height))
            }
        }
        NSGraphicsContext.restoreGraphicsState()
        return c.makeImage()!
    }

    /// A small whole frame with the shown window marked.
    public static func map(_ p: Picture, window: CGRect, cell: (w: Int, h: Int)) -> CGImage {
        let s = min(Double(cell.w) / Double(p.w), Double(cell.h) / Double(p.h))
        let small = p.resized(w: Int(Double(p.w) * s), h: Int(Double(p.h) * s)).clamped().cgImage
        let c = CGContext(data: nil, width: small.width, height: small.height, bitsPerComponent: 8, bytesPerRow: 0, space: Picture.space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.draw(small, in: CGRect(x: 0, y: 0, width: small.width, height: small.height))
        c.setStrokeColor(CGColor(red: 0.91, green: 1, blue: 0.4, alpha: 1))
        c.setLineWidth(3)
        c.stroke(CGRect(x: window.minX * s, y: Double(small.height) - window.maxY * s, width: window.width * s, height: window.height * s))
        return c.makeImage()!
    }

    private static func line(_ s: String, _ size: Double, _ weight: NSFont.Weight, _ color: NSColor) -> NSAttributedString {
        NSAttributedString(string: s, attributes: [.font: NSFont.systemFont(ofSize: size, weight: weight), .foregroundColor: color])
    }
}
