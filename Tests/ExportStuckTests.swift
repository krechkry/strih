import AVFoundation
import XCTest
@testable import Bombocut

/// Stands in for a hardware encoder that stops answering: whoever comes to `place` waits there until `release`. Once it
/// hangs, cancelling waits for it too (that is what took 11 minutes on 2026-12-24).
final class HangingEncoder: @unchecked Sendable {
    private let lock = NSCondition()
    private let place: Exporter.Encoding, after: Int
    private var came = 0, hangs = false, free = false
    /// Nobody let it go in time: the export really waited for it.
    private(set) var gaveUp = false

    init(_ place: Exporter.Encoding, after: Int = 0) { (self.place, self.after) = (place, after) }

    var isHanging: Bool { lock.lock(); defer { lock.unlock() }; return hangs && !free }

    func exporter(limit: Double = 1) -> Exporter {
        let e = Exporter()
        e.stallLimit = limit
        e.encoding = { [self] at in
            lock.lock(); defer { lock.unlock() }
            if at == place {
                came += 1
                if came > after { hangs = true }
            }
            guard hangs, at == place || at == .cancel else { return }
            let end = Date(timeIntervalSinceNow: 40)
            while !free { if !lock.wait(until: end) { gaveUp = true; free = true } }
        }
        return e
    }
    func release() { lock.lock(); free = true; lock.broadcast(); lock.unlock() }
}

private final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var n = 0
    func next() -> Int { lock.lock(); defer { lock.unlock() }; n += 1; return n }
}

/// An encoder that hangs ends the export by the stall guard, not when the encoder feels like it, and it is in nobody's way.
@MainActor
final class ExportStuckTests: XCTestCase {
    private var file = ""

    override func setUp() async throws {
        Paths.ensure()
        let c = CGContext(data: nil, width: 180, height: 320, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 0.8, green: 0.3, blue: 0.1, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 180, height: 320))
        file = try await StillVideo.make(from: c.makeImage()!).lastPathComponent
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: Paths.mediaURL(file)) }

    private var project: Project {
        var p = Project(name: "Stuck")
        p.clips = [Clip(mediaFile: file, sourceDuration: 2)]
        return p
    }
    private let settings = ExportSettings(width: 180, height: 320, fps: 30, bitrateMbps: 1, hevc: false)

    private func export(_ e: Exporter) async throws -> URL { try await e.export(project: project, settings: settings) { _ in } }

    private func stuck(_ place: Exporter.Encoding, after: Int = 0) async throws {
        let enc = HangingEncoder(place, after: after), began = Date()
        defer { enc.release() }
        do {
            _ = try await export(enc.exporter())
            XCTFail("\(place): it can't be finished")
        } catch let e as Exporter.Stuck {
            XCTAssertFalse(e.at.isEmpty)
        }
        XCTAssertLessThan(Date().timeIntervalSince(began), 20, "\(place)")
        XCTAssertTrue(enc.isHanging, "\(place): the encoder still doesn't answer, nobody waited for it")

        // the next one goes, and doesn't delete the file the first one still holds
        let mine = files()
        let url = try await export(Exporter())
        let long = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertEqual(long, 2, accuracy: 0.1, "\(place)")
        XCTAssertTrue(enc.isHanging, "\(place)")
        XCTAssertTrue(mine.isSubset(of: files()), "\(place)")
        try FileManager.default.removeItem(at: url)

        // and once the encoder answers, nothing stays behind
        enc.release()
        for _ in 0..<100 where !mine.isDisjoint(with: files()) { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(mine.isDisjoint(with: files()), "\(place)")
        XCTAssertFalse(enc.gaveUp)
    }
    /// What this app writes now (others may be exporting too).
    private func files() -> Set<String> {
        Set(((try? FileManager.default.contentsOfDirectory(atPath: FileManager.default.temporaryDirectory.path)) ?? [])
            .filter { $0.hasPrefix("Bombocut_") && $0.contains("_\(getpid())_") })
    }

    func testStuckInTheMiddle() async throws { try await stuck(.frame, after: 10) }
    func testStuckAtTheStart() async throws { try await stuck(.start) }
    func testStuckWhenTheFileIsFinished() async throws { try await stuck(.finish) }

    /// The phone gets full while the video is being written: the export stops itself, leaves nothing behind and the screen
    /// says why (it stayed at the progress for good, the export counts as cancelled).
    func testAPhoneThatGetsFullSaysSo() async throws {
        let before = files(), e = Exporter(), asked = Counter()
        // enough when it starts, then something else fills it
        e.space = { asked.next() == 1 ? 10_000_000_000 : 20_000_000 }
        e.encoding = { if $0 == .frame { Thread.sleep(forTimeInterval: 0.1) } }
        do {
            _ = try await export(e)
            XCTFail("there is no room for it")
        } catch {
            XCTAssertTrue(error is Exporter.NoSpace, "\(error)")
            XCTAssertTrue(e.cancelled, "it stopped itself")
            guard case .failed(let said)? = ExportSheet.stoppedItself(error) else { return XCTFail("the screen says nothing") }
            XCTAssertEqual(said, error.localizedDescription)
            XCTAssertTrue(said.contains(ByteCountFormatter.string(fromByteCount: (error as? Exporter.NoSpace)?.need ?? 0, countStyle: .file)), said)
        }
        XCTAssertTrue(files().isSubset(of: before))
    }

    /// Full before it starts: said at once.
    func testAFullPhoneIsSaidAtOnce() async throws {
        let e = Exporter()
        e.space = { 20_000_000 }
        do {
            _ = try await export(e)
            XCTFail("there is no room for it")
        } catch { XCTAssertNotNil(ExportSheet.stoppedItself(error), "\(error)") }
    }

    /// Only a cancel by hand is silent.
    func testWhatTheScreenSays() {
        XCTAssertNil(ExportSheet.stoppedItself(CancellationError()))
        XCTAssertEqual(ExportSheet.stoppedItself(Exporter.LowMemory()), .tooHeavy)
        XCTAssertNotNil(ExportSheet.stoppedItself(Exporter.Stuck(at: "0:01.0")))
    }

    /// The button calls this from the main thread.
    func testCancelDoesNotWait() async throws {
        let enc = HangingEncoder(.frame, after: 5), e = enc.exporter(limit: 60)
        defer { enc.release() }
        let work = Task { try await export(e) }
        for _ in 0..<400 where !enc.isHanging { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(enc.isHanging)
        let t = Date()
        e.cancel()
        XCTAssertLessThan(Date().timeIntervalSince(t), 0.5)
        do {
            _ = try await work.value
            XCTFail("it was cancelled")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertLessThan(Date().timeIntervalSince(t), 10)
        XCTAssertTrue(enc.isHanging)
    }

    /// An ordinary cancel leaves nothing behind.
    func testCancelCleansUp() async throws {
        let before = files(), e = Exporter()
        let came = expectation(description: "a frame came")
        came.assertForOverFulfill = false
        e.encoding = { if $0 == .frame { came.fulfill(); Thread.sleep(forTimeInterval: 0.02) } }
        let work = Task { try await export(e) }
        await fulfillment(of: [came], timeout: 30)
        e.cancel()
        do {
            _ = try await work.value
            XCTFail("it was cancelled")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        // (a finished file from an earlier export goes too, that is all right)
        XCTAssertTrue(files().isSubset(of: before))
    }

    func testEveryExportHasAFileOfItsOwn() throws {
        let tmp = FileManager.default.temporaryDirectory
        func make(_ name: String) throws -> URL {
            let u = tmp.appendingPathComponent(name)
            try Data([1]).write(to: u)
            return u
        }
        let mine = Exporter.newFile(), next = Exporter.newFile()
        XCTAssertNotEqual(mine, next)
        try Data([1]).write(to: mine)
        let old = try make("Bombocut_1700000000.mp4"), done = try make("Bombocut_1700000000_\(getpid())_999999.mp4")
        #if os(macOS)
        // the app that started this one runs, the number after the highest one never does
        let other = try make("Bombocut_1700000000_\(getppid())_1.mp4"), gone = try make("Bombocut_1700000000_1000000_1.mp4")
        defer { try? FileManager.default.removeItem(at: other) }
        #endif
        defer { try? FileManager.default.removeItem(at: mine) }
        Exporter.removeOldExports()
        func there(_ u: URL) -> Bool { FileManager.default.fileExists(atPath: u.path) }
        XCTAssertTrue(there(mine))
        XCTAssertFalse(there(old))
        XCTAssertFalse(there(done))
        #if os(macOS)
        XCTAssertTrue(there(other))
        XCTAssertFalse(there(gone))
        #endif
    }
}
