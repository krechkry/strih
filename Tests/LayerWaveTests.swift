import XCTest
import SwiftUI
@testable import Bombocut

/// The thin waveform on a video layer (iOS 1.5 26): it shows the part of the file the layer plays.
final class LayerWaveTests: XCTestCase {
    /// Sound only in the file's third second: a layer starting there shows it, one starting at 0 shows nothing.
    func testTheStripShowsTheLayersOwnPartOfTheFile() {
        var peaks = [Float](repeating: 0, count: 400)
        for i in 200..<300 { peaks[i] = 0.8 }
        let r = CGRect(x: 0, y: 0, width: 120, height: 7)
        XCTAssertTrue(WaveformShape(peaks: peaks, from: 0, length: 1).path(in: r).isEmpty)
        XCTAssertFalse(WaveformShape(peaks: peaks, from: 2, length: 1).path(in: r).isEmpty)
    }

    /// Redrawn only when something it shows changes (not on every scroll or playback tick).
    func testItRedrawsOnlyWhenItChanges() {
        let peaks: [Float] = [0.1, 0.5, 0.2]
        let a = LayerWave(peaks: peaks, file: "a.mov", from: 0, length: 1, retime: nil, curve: nil, retimeFrom: 0,
                          retimeLength: 1, width: 100, muted: false, dark: false)
        var b = a
        XCTAssertEqual(a, b)
        b = LayerWave(peaks: peaks, file: "a.mov", from: 0, length: 1, retime: nil, curve: nil, retimeFrom: 0,
                      retimeLength: 1, width: 100, muted: true, dark: false)
        XCTAssertNotEqual(a, b)
    }
}
