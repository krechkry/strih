import ImageIO
#if canImport(UIKit)
import UIKit
#else
import AppKit
#endif
import UniformTypeIdentifiers
import XCTest
@testable import Bombocut

/// Your own GIFs (iOS 1.5 26): imported ones are kept outside the projects, survive a restart, can be deleted.
@MainActor
final class MyGifsTests: XCTestCase {
    static func animatedGIF(frames: Int = 3) -> Data {
        let data = NSMutableData()
        let dest = CGImageDestinationCreateWithData(data, UTType.gif.identifier as CFString, frames, nil)!
        for i in 0..<frames {
            let img = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { ctx in
                UIColor(hue: CGFloat(i) / CGFloat(frames), saturation: 1, brightness: 1, alpha: 1).setFill()
                ctx.fill(CGRect(x: 0, y: 0, width: 20, height: 40))
            }
            CGImageDestinationAddImage(dest, img.cgImage!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.1]] as CFDictionary)
        }
        CGImageDestinationFinalize(dest)
        return data as Data
    }

    func testKeptDeletedAndThereNextTime() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mygifs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let lib = MyGifs(folder: folder)
        XCTAssertTrue(lib.items.isEmpty)
        XCTAssertNil(lib.add(data: Data("not a picture".utf8)))

        let a = lib.add(data: Self.animatedGIF())
        let b = lib.add(data: Self.animatedGIF(frames: 2), made: true)
        XCTAssertNotNil(a)
        XCTAssertEqual(b?.made, true)
        XCTAssertEqual(a?.made, false)
        XCTAssertEqual(a?.url.pathExtension, "gif")
        XCTAssertTrue(GifVideo.isAnimated(a!.url))
        XCTAssertEqual(lib.items.first?.id, b?.id)    // newest first

        // another launch (another project) finds them
        XCTAssertEqual(MyGifs(folder: folder).items.count, 2)

        // a copy goes into the project's media: deleting the GIF here leaves it there
        let media = MyGifs.copyToMedia(a!)
        XCTAssertNotNil(media)
        defer { if let media { try? FileManager.default.removeItem(at: media) } }
        lib.delete(a!)
        XCTAssertEqual(lib.items.map(\.id), [b!.id])
        XCTAssertEqual(MyGifs(folder: folder).items.count, 1)
        XCTAssertTrue(FileManager.default.fileExists(atPath: media!.path))
    }

    /// A photo picked from Photos (JPEG, HEIC) is there the next time too.
    func testPhotosStay() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mygifs-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let lib = MyGifs(folder: folder)
        let img = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40)).image { ctx in
            UIColor.red.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: 40, height: 40))
        }
        XCTAssertNotNil(lib.add(data: try XCTUnwrap(img.jpegData(compressionQuality: 0.9))))
        var kept = 1
        #if canImport(UIKit)
        if let heic = img.heicData(), lib.add(data: heic) != nil { kept += 1 }
        #endif
        // something else in the folder isn't one
        try Data("x".utf8).write(to: folder.appendingPathComponent("note.txt"))
        XCTAssertEqual(MyGifs(folder: folder).items.count, kept)
    }
}
