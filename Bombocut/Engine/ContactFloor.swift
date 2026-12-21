import CoreImage

/// Where a picture placed on the canvas touches its floor (iOS 1.5 07 Contact Shadow): its lowest and highest rows
/// that are really there (alpha at least 40 %), read from a small copy of its alpha, also where it is outside the frame. Follows a cut-out, a sticker,
/// a crop or a turned picture, not its bounding box. Two small reads a frame: a coarse one over the whole picture,
/// then a fine one around the bottom, so the floor lands within a pixel.
enum ContactFloor {
    private static let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(),
                                                 .cacheIntermediates: false])
    static let threshold: UInt8 = 102

    /// Where the shape is read (iOS 1.5.2 27): all of it, also the part outside `frame`, so a layer pushed half out
    /// of the picture keeps the shadow it has inside (the canvas grown by two of its sizes on every side, enough
    /// for any real move, and no endless reads). A picture with no edges (an endless extent) only inside `frame`.
    static func area(_ img: CIImage, in frame: CGRect) -> CGRect {
        let e = img.extent
        guard !e.isInfinite, e.width.isFinite, e.height.isFinite else { return e.intersection(frame) }
        return e.intersection(frame.insetBy(dx: -2 * frame.width, dy: -2 * frame.height))
    }

    /// The floor (lowest y) and the top (highest y) of the shape `img` (in `area`), in canvas pixels (y up).
    static func span(_ img: CIImage, in frame: CGRect) -> (floor: Double, top: Double)? {
        let r = area(img, in: frame)
        guard !r.isNull, r.width.isFinite, r.height.isFinite, r.width >= 1, r.height >= 1 else { return nil }
        // as fine as before over a canvas-sized part, finer reads when the shape reaches past the canvas
        let wide = max(1, Double(r.width / max(frame.width, 1))), tall = max(1, Double(r.height / max(frame.height, 1)))
        let cols = max(1, min(Int(r.width.rounded(.up)), Int(128 * min(wide, 3))))
        let rows = max(1, min(Int(r.height.rounded(.up)), Int(160 * min(tall, 3))))
        let coarse = rowAlpha(img, r, cols: cols, rows: rows)
        guard let lo = coarse.firstIndex(where: { $0 >= threshold }),
              let hi = coarse.lastIndex(where: { $0 >= threshold }) else { return nil }
        let rowH = Double(r.height) / Double(rows)
        var floor = Double(r.minY) + Double(lo) * rowH
        let top = Double(r.minY) + Double(hi + 1) * rowH
        if rowH > 1.01 {
            // the bottom again at full height, in a band around the coarse row
            let y0 = max(Double(r.minY), floor - rowH)
            let y1 = min(Double(r.maxY), floor + 2 * rowH)
            let band = CGRect(x: r.minX, y: CGFloat(y0), width: r.width, height: CGFloat(y1 - y0))
            let n = max(1, min(Int(band.height.rounded(.up)), 256))
            let fine = rowAlpha(img, band, cols: cols, rows: n)
            if let k = fine.firstIndex(where: { $0 >= threshold }) {
                floor = y0 + Double(k) * Double(band.height) / Double(n)
            }
        }
        return (floor, max(top, floor + 1))
    }

    /// The strongest alpha of each row of `img` over `r`, drawn into `cols` x `rows` (index 0: the bottom row).
    static func rowAlpha(_ img: CIImage, _ r: CGRect, cols: Int, rows: Int) -> [UInt8] {
        let small = img.transformed(by: CGAffineTransform(translationX: -r.minX, y: -r.minY)
            .concatenating(CGAffineTransform(scaleX: CGFloat(cols) / r.width, y: CGFloat(rows) / r.height)))
        var px = [UInt8](repeating: 0, count: cols * rows * 4)
        ctx.render(small, toBitmap: &px, rowBytes: cols * 4,
                   bounds: CGRect(x: 0, y: 0, width: cols, height: rows), format: .RGBA8, colorSpace: nil)
        // the bitmap's first row is the top
        return (0..<rows).map { y in
            let row = (rows - 1 - y) * cols * 4
            var m: UInt8 = 0
            for x in 0..<cols { m = max(m, px[row + x * 4 + 3]) }
            return m
        }
    }
}
