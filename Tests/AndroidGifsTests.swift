import ImageIO
import UniformTypeIdentifiers
import XCTest
@testable import Bombocut

/// Moving stickers and GIFs of a project made on Android move on the iPhone too (inbox 2026-12-23).
final class AndroidGifsTests: XCTestCase {
    /// The layers as Android writes them (StickerSheet.kt addDance, addMyGif): a picture of an animated file, with `loop`.
    private func layer(_ file: String, start: Double, duration: Double, speed: Double = 1, loop: Double?) throws -> Overlay {
        let json = """
        {"kind":{"image":{"file":"\(file)"}},"start":\(start),"duration":\(duration),"aspect":1,"speed":\(speed),
         "transform":{"scale":0.6}\(loop.map { ",\"loop\":\($0)" } ?? "")}
        """
        return try JSONDecoder().decode(Overlay.self, from: Data(json.utf8))
    }

    /// A small animated PNG of 4 frames.
    private func animation(to url: URL) throws {
        let dest = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 4, nil))
        for i in 0..<4 {
            let f = UIGraphicsImageRendererFormat()
            f.scale = 1
            let img = UIGraphicsImageRenderer(size: CGSize(width: 40, height: 40), format: f).image { ctx in
                UIColor.green.setFill()
                ctx.fill(CGRect(x: i * 10, y: 0, width: 10, height: 40))
            }
            let props = [kCGImagePropertyPNGDictionary: [kCGImagePropertyAPNGDelayTime: 0.45]]
            CGImageDestinationAddImage(dest, try XCTUnwrap(img.cgImage), props as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(dest))
    }

    func testMovingPicturesBecomeLoopingLayers() async throws {
        Paths.ensure()
        let fm = FileManager.default
        let loop = 20.0 / 11   // a dance's: 4 beats at 132 BPM
        let apng = UUID().uuidString + ".apng", still = UUID().uuidString + ".png"
        try animation(to: Paths.mediaURL(apng))
        try UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).image { $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
            .pngData()!.write(to: Paths.mediaURL(still))
        var files: Set<String> = [apng, still]
        defer { for f in files { try? fm.removeItem(at: Paths.mediaURL(f)) } }

        var p = Project(name: "From Android")
        // a dance at the project's tempo split in two, the second half longer than the usual minute of loops
        let speed = 120.0 / 132
        p.overlays = [try layer(apng, start: 0, duration: 4, speed: speed, loop: loop),
                      try layer(apng, start: 4, duration: 90, speed: speed, loop: loop),
                      try layer(still, start: 1, duration: 3, loop: nil),
                      Overlay(kind: .text("hi"), start: 0, duration: 2)]
        let q = await AndroidGifs.moving(p)
        files.formUnion(q.mediaFiles)

        XCTAssertEqual(q.overlays.map(\.id), p.overlays.map(\.id))
        for i in 0...1 {
            let o = q.overlays[i], was = p.overlays[i]
            guard case .video(let file, let length, let inPoint) = o.kind else { return XCTFail("still a picture") }
            XCTAssertTrue(fm.fileExists(atPath: Paths.mediaURL(file).path))
            XCTAssertEqual(inPoint, 0)
            XCTAssertGreaterThanOrEqual(length + 0.05, was.duration * speed)   // it moves to the layer's very end
            XCTAssertEqual(o.loop ?? 0, loop, accuracy: 1e-4)
            XCTAssertEqual(o.gifLoop ?? 0, loop, accuracy: 1e-4)
            XCTAssertEqual(o.volume, 0)
            // the rest as it was
            XCTAssertEqual([o.start, o.duration, o.speed, o.aspect ?? 0, o.transform.scale],
                           [was.start, was.duration, speed, 1, 0.6])
        }
        XCTAssertEqual(q.overlays[0].kind, q.overlays[1].kind)   // both halves play one movie
        XCTAssertEqual(q.overlays[2], p.overlays[2])
        XCTAssertEqual(q.overlays[3], p.overlays[3])
    }

    /// Only a file written on Android: a GIF that has always been a still picture in an old iPhone project stays one.
    func testOnlyAndroidFiles() throws {
        let head = #"{"format":1,"app":"%","name":"x","made":0,"media":[],"fonts":[],"luts":[],"bytes":0}"#
        func manifest(_ app: String) throws -> ProjectFile.Manifest {
            try JSONDecoder().decode(ProjectFile.Manifest.self, from: Data(head.replacingOccurrences(of: "%", with: app).utf8))
        }
        XCTAssertTrue(try manifest("BOMBOCUT Android").fromAndroid)
        XCTAssertFalse(try manifest("1.5.2").fromAndroid)
    }
}
