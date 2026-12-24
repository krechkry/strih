import AVFoundation
import XCTest
@testable import Bombocut

/// What the Mac does with an export that got stuck, and with one that waits for another (the export itself:
/// `ExportStuckTests`).
@MainActor
final class StuckExportTests: XCTestCase {
    private var encoders: [HangingEncoder] = [], was: URL!, project = Project(name: "Reka")
    private let settings = ExportSettings(width: 180, height: 320, fps: 25, bitrateMbps: 1, hevc: false)

    override func setUp() async throws {
        was = Drawing.lock
        Drawing.lock = FileManager.default.temporaryDirectory.appendingPathComponent("stuck-\(UUID().uuidString).lock")
        var c = Clip(mediaFile: try await AssistantTests.movie(), sourceDuration: 8)
        c.outPoint = 1
        project.clips = [c]
    }
    override func tearDown() async throws {
        encoders.forEach { $0.release() }
        Delivery.exporter = { Exporter() }
        try? FileManager.default.removeItem(at: Drawing.lock)
        Drawing.lock = was
    }

    /// The first `n` exports hang.
    private func hang(_ n: Int) {
        var left = n
        Delivery.exporter = { [unowned self] in
            guard left > 0 else { return Exporter() }
            left -= 1
            let h = HangingEncoder(.frame, after: 3)
            encoders.append(h)
            return h.exporter()
        }
    }
    private func film(_ stuck: () -> Void = {}) async throws -> URL {
        try await Drawing.alone(.init(video: "Reka")) { try await Delivery.film(project, settings, stuck: stuck) { _ in } }
    }

    func testItTriesOnceMore() async throws {
        hang(1)
        var said = 0
        let url = try await film { said += 1 }
        XCTAssertEqual(said, 1)
        XCTAssertEqual(encoders.count, 1)
        XCTAssertTrue(encoders[0].isHanging)
        let long = try await AVURLAsset(url: url).load(.duration).seconds
        XCTAssertEqual(long, 1, accuracy: 0.1)
        try FileManager.default.removeItem(at: url)
    }

    func testTwiceIsEnoughAndTheLockIsFree() async throws {
        hang(2)
        do {
            _ = try await film()
            XCTFail("both of them hang")
        } catch let e as Delivery.Stuck {
            XCTAssertTrue(e.at.wholeMatch(of: /\d+:\d\d/) != nil, e.at)
            XCTAssertTrue(e.localizedDescription.contains(e.at))
        }
        XCTAssertEqual(encoders.count, 2)
        // the encoders still don't answer and another export goes right away
        var waited = false
        let n = try await Drawing.alone(.init(video: "Most"), waits: { waited = waited || $0 != nil }) { 1 }
        XCTAssertEqual(n, 1)
        XCTAssertFalse(waited)
        XCTAssertTrue(encoders.allSatisfy(\.isHanging))
    }

    func testStopEndsAHangingExport() async throws {
        Delivery.exporter = { [unowned self] in
            let h = HangingEncoder(.frame, after: 3)
            encoders.append(h)
            return h.exporter(limit: 60)
        }
        let work = Task { try await film() }
        for _ in 0..<400 where encoders.first?.isHanging != true { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(encoders.first?.isHanging, true)
        let t = Date()
        work.cancel()
        XCTAssertLessThan(Date().timeIntervalSince(t), 0.5)
        do {
            _ = try await work.value
            XCTFail("it was stopped")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertLessThan(Date().timeIntervalSince(t), 10)
        XCTAssertEqual(encoders.count, 1, "what was stopped isn't tried again")
    }

    /// Claude makes the video in a program of its own: it is told the same things, and the window is told it's Claude.
    func testClaudeWaitsAndTriesAgainToo() async throws {
        let to = FileManager.default.temporaryDirectory.appendingPathComponent("stuck-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: to) }
        hang(1)
        let meter = Patience.Meter()
        var said: [String] = [], work: Task<URL, Error>!
        try await Drawing.alone(.init(video: "Most")) {
            work = Task { try await Delivery.export(ProjectDoc(project), .preview, to: to, note: { said.append($0); meter.tell(nil, $0) }).url }
            for _ in 0..<200 where said.isEmpty { try await Task.sleep(for: .milliseconds(25)) }
            XCTAssertEqual(meter.text, Drawing.Turn(video: "Most").text)
        }
        for _ in 0..<400 where encoders.first?.isHanging != true { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(try JSONDecoder().decode(Drawing.Turn.self, from: Data(contentsOf: Drawing.lock)), .init(video: "Reka", claude: true))
        XCTAssertEqual(meter.text, "")
        let url = try await work.value
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(said, [Drawing.Turn(video: "Most").text, "", Delivery.again])
    }

    func testItSaysWhatItWaitsFor() async throws {
        // somebody else has the lock (another opening of the file is like another program)
        let fd = open(Drawing.lock.path, O_CREAT | O_RDWR, 0o600)
        defer { close(fd) }
        XCTAssertEqual(flock(fd, LOCK_EX | LOCK_NB), 0)
        func write(_ d: Data) { ftruncate(fd, 0); _ = d.withUnsafeBytes { pwrite(fd, $0.baseAddress, d.count, 0) } }
        write(try JSONEncoder().encode(Drawing.Turn(video: "Most", claude: true)))

        var said: [String?] = [], ran = false
        func wait(_ n: Int) async throws { for _ in 0..<200 where said.count < n { try await Task.sleep(for: .milliseconds(25)) } }
        var work = Task { try await Drawing.alone(.init(video: "Reka"), waits: { said.append($0) }) { ran = true } }
        try await wait(1)
        XCTAssertEqual(said, [Drawing.Turn(video: "Most", claude: true).text])
        XCTAssertTrue(said[0]?.contains("Most") == true && said[0]?.contains("Claude") == true)
        // an older version doesn't say who it is
        write(Data())
        try await wait(2)
        XCTAssertEqual(said.last, Drawing.Turn.unknown)

        // it can be stopped while it waits
        let t = Date()
        work.cancel()
        do {
            try await work.value
            XCTFail("it was stopped")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertLessThan(Date().timeIntervalSince(t), 1)
        XCTAssertFalse(ran)

        // and it goes once the other one is done
        said = []
        work = Task { try await Drawing.alone(.init(video: "Reka"), waits: { said.append($0) }) { ran = true } }
        try await wait(1)
        flock(fd, LOCK_UN)
        try await work.value
        XCTAssertTrue(ran)
        XCTAssertEqual(said, [Drawing.Turn.unknown, nil])
        XCTAssertEqual(try Data(contentsOf: Drawing.lock).count, 0, "nobody is written there any more")
    }
}
