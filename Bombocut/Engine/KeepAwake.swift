#if canImport(UIKit)
import UIKit
#else
import Foundation
#endif

/// The screen stays on while something is being made. Counted: captions done while a video was still exporting used
/// to let the phone fall asleep, and the export stood still (audit 1.5.2).
@MainActor
enum KeepAwake {
    private(set) static var jobs = 0

    static func begin() {
        jobs += 1
        UIApplication.shared.isIdleTimerDisabled = true
    }

    static func end() {
        jobs = max(0, jobs - 1)
        if jobs == 0 { UIApplication.shared.isIdleTimerDisabled = false }
    }
}
