import AVFoundation
import XCTest
@testable import Bombocut

/// Auto Mix, iPhone vs Android: runs the app's own AutoMixAnalyzer (Apple SoundAnalysis + the plan's guess) over the
/// test recordings in bench/automix-android/cases and writes what it heard to cases/ios-results.json, for
/// bench/automix-android/compare.py. Skipped unless AUTOMIX_CASES points at that folder (run-mac.sh sets it).
final class AutoMixCompareTests: XCTestCase {
    private struct Case: Decodable { let file: String; let name: String; let expected: String }
    private struct Result: Encodable {
        let file: String; let name: String; let expected: String; let category: String
        let speechShare: Double; let lufs: Double?
    }

    func testCompareWithAndroid() async throws {
        guard let dir = ProcessInfo.processInfo.environment["AUTOMIX_CASES"] else {
            throw XCTSkip("No Auto Mix recordings (AUTOMIX_CASES)")
        }
        let folder = URL(fileURLWithPath: dir)
        let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: folder.appendingPathComponent("cases.json")))
        var results: [Result] = []
        var right = 0
        for c in cases {
            let url = folder.appendingPathComponent(c.file)
            let length = try await AVURLAsset(url: url).load(.duration).seconds
            let input = AutoMixAnalyzer.Input(id: UUID(), isClip: false, name: c.name, url: url,
                                              sourceStart: 0, sourceEnd: length, timelineStart: 0, timelineEnd: length,
                                              voiceover: false, volume: 1)
            let src = await AutoMixAnalyzer.measure(input)
            let category = src?.guessed.rawValue ?? "silent"
            // how much of it was heard as speech (its merged speech spans over its length)
            let speech = (src?.speech ?? []).reduce(0.0) { $0 + ($1.end - $1.start) } / max(length, 0.001)
            if category == c.expected { right += 1 }
            results.append(Result(file: c.file, name: c.name, expected: c.expected, category: category,
                                  speechShare: (speech * 100).rounded() / 100, lufs: src?.lufs))
            print("\(category == c.expected ? "OK" : "XX")  \(c.name): expected \(c.expected), iPhone \(category), speech \(String(format: "%.2f", speech))")
        }
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try enc.encode(results).write(to: folder.appendingPathComponent("ios-results.json"))
        print("iPhone: \(right)/\(cases.count) right")
    }
}
