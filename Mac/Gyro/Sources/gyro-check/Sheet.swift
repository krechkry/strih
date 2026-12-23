import AVFoundation
import AppKit

/// Contact sheet for choosing clips by eye. Goes only where the caller says, never into the project.
enum Sheet {
    static func run(_ files: [URL], to out: URL, columns: Int = 6, width: Int = 330) async throws {
        let height = width * 9 / 16
        let rows = (files.count + columns - 1) / columns
        let context = CGContext(data: nil, width: columns * width, height: rows * height, bitsPerComponent: 8, bytesPerRow: 0,
                                space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (i, file) in files.enumerated() {
            let asset = AVURLAsset(url: file)
            let maker = AVAssetImageGenerator(asset: asset)
            maker.maximumSize = CGSize(width: width, height: height)
            let middle = CMTimeMultiplyByFloat64(try await asset.load(.duration), multiplier: 0.5)
            guard let image = try? await maker.image(at: middle).image else { continue }
            let box = CGRect(x: (i % columns) * width, y: (rows - 1 - i / columns) * height, width: width, height: height)
            context.draw(image, in: box)
            NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
            let label = NSAttributedString(string: " " + file.deletingPathExtension().lastPathComponent + " ",
                                           attributes: [.font: NSFont.boldSystemFont(ofSize: 15), .foregroundColor: NSColor.white, .backgroundColor: NSColor.black])
            label.draw(at: CGPoint(x: box.minX + 3, y: box.minY + 3))
        }
        let rep = NSBitmapImageRep(cgImage: context.makeImage()!)
        try rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7])!.write(to: out)
    }

    static func fps(_ url: URL) async throws -> Double {
        Double(try await AVURLAsset(url: url).loadTracks(withMediaType: .video)[0].load(.nominalFrameRate))
    }

    static func strip(_ url: URL, to out: URL, count: Int, width: Int = 1100) async throws {
        let asset = AVURLAsset(url: url), maker = AVAssetImageGenerator(asset: asset), length = try await asset.load(.duration)
        maker.maximumSize = CGSize(width: width, height: width)
        maker.requestedTimeToleranceBefore = .zero; maker.requestedTimeToleranceAfter = .zero
        var images: [CGImage] = []
        for i in 0..<count { images.append(try await maker.image(at: CMTimeMultiplyByFloat64(length, multiplier: (Double(i) + 0.5) / Double(count))).image) }
        let h = images[0].height
        let context = CGContext(data: nil, width: images[0].width, height: h * count, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for (i, image) in images.enumerated() { context.draw(image, in: CGRect(x: 0, y: h * (count - 1 - i), width: image.width, height: h)) }
        try NSBitmapImageRep(cgImage: context.makeImage()!).representation(using: .jpeg, properties: [.compressionFactor: 0.75])!.write(to: out)
    }
}
