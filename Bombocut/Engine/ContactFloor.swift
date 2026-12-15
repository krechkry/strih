import CoreImage

/// Where a picture placed on the canvas touches its floor (iOS 1.5 07 Contact Shadow): its lowest and highest rows
/// that are really there (alpha at least 40 %), read from a small copy of its alpha. Follows a cut-out, a sticker,
/// a crop or a turned picture, not its bounding box. Two small reads a frame: a coarse one over the whole picture,
/// then a fine one around the bottom, so the floor lands within a pixel.
enum ContactFloor {
    private static let ctx = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(),
                                                 .cacheIntermediates: false])
    static let threshold: UInt8 = 102

    /// The floor (lowest y) and the top (highest y) of what `img` shows inside `frame`, in canvas pixels (y up).
    static func span(_ img: CIImage, in frame: CGRect) -> (floor: Double, top: Double)? {
        let r = img.extent.intersection(frame)
        guard !r.isNull, r.width.isFinite, r.height.isFinite, r.width >= 1, r.height >= 1 else { return nil }
        let cols = max(1, min(Int(r.width.rounded(.up)), 128))
        let rows = max(1, min(Int(r.height.rounded(.up)), 160))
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
