import SwiftUI
import UIKit

/// Mac: how big the editor's controls are (menu View > Control size). Normal, Larger, Largest.
enum MacSize: String, CaseIterable, Identifiable {
    case normal, larger, largest
    var id: String { rawValue }

    static let key = "macControlSize"

    var title: String {
        switch self {
        case .normal: return "Normal"
        case .larger: return "Larger"
        case .largest: return "Largest"
        }
    }

    /// How much bigger than Normal.
    var factor: CGFloat {
        switch self {
        case .normal: return 1
        case .larger: return 1.2
        case .largest: return 1.4
        }
    }

    /// The size picked in the View menu, or the one that fits the screen: Larger on a screen wider than 2000 points
    /// (a 4K monitor at 2560 x 1440), Normal on a laptop.
    @MainActor
    static func from(_ raw: String) -> MacSize {
        if let s = MacSize(rawValue: raw) { return s }
        return MacMetrics.screenWidth > 2000 ? .larger : .normal
    }
}

/// Mac: every size in the editor in one place (docs/mac.md, plan of block 18, table A). The table is in points as
/// they show on the Mac's screen; the app runs "like an iPad" and macOS shrinks all of it to 77 %, so in code each
/// size is the screen size times 1.3. Then times the size picked in the View menu. iPhone and iPad never read these.
struct MacMetrics: Equatable {
    var size: MacSize = .normal

    /// macOS draws an iPad app at 77 %: code points per point on the screen.
    static let toCode: CGFloat = 1.3

    /// The Mac's screen width in points as macOS shows them (a 4K monitor "looks like" 2560).
    @MainActor
    static var screenWidth: CGFloat {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        // already in the screen's points (2560 on a 4K monitor; the window comes in the app's, 3325 there)
        return scene?.screen.bounds.width ?? UIScreen.main.bounds.width
    }

    /// A screen size (points on the Mac's screen, Normal) in code points at the picked size.
    func pt(_ screen: CGFloat) -> CGFloat { (screen * Self.toCode * size.factor).rounded() }

    // MARK: Text (table A)

    /// Labels under the tool bar's icons, the status strip.
    var small: CGFloat { pt(11) }
    /// The time under the video.
    var time: CGFloat { pt(15) }
    /// A panel's title and the headings of its sections.
    var title: CGFloat { pt(15) }

    // MARK: Top bar

    var topBar: CGFloat { pt(52) }
    /// Workspace buttons, Export and the other pills in the top bar.
    var tabHeight: CGFloat { pt(32) }
    var tabFont: CGFloat { pt(13) }
    var tabIcon: CGFloat { pt(16) }

    // MARK: Tool bar (between the player and the timeline)

    var barHeight: CGFloat { pt(76) }
    var toolWidth: CGFloat { pt(68) }
    var toolHeight: CGFloat { pt(60) }
    var toolIcon: CGFloat { pt(22) }

    // MARK: Player

    var playCircle: CGFloat { pt(36) }
    var playIcon: CGFloat { pt(18) }
    /// Previous / next cut, full screen.
    var transportIcon: CGFloat { pt(15) }
    var transportHeight: CGFloat { pt(48) }

    // MARK: Status strip

    var statusHeight: CGFloat { pt(26) }
    var statusIcon: CGFloat { pt(12) }

    // MARK: Side columns (widths can be dragged, remembered)

    /// The workspace left of the video.
    var workspaceRange: ClosedRange<CGFloat> { pt(300)...pt(420) }
    var workspaceDefault: CGFloat { pt(320) }
    /// The panel right of the video.
    var panelRange: ClosedRange<CGFloat> { pt(360)...pt(440) }
    var panelDefault: CGFloat { pt(380) }
}

private struct MacMetricsKey: EnvironmentKey {
    static let defaultValue = MacMetrics()
}

extension EnvironmentValues {
    /// Mac: the editor's sizes (set by the editor from the View menu's Control size).
    var mac: MacMetrics {
        get { self[MacMetricsKey.self] }
        set { self[MacMetricsKey.self] = newValue }
    }
}

/// Mac: the View menu's Control size (Normal / Larger / Largest), remembered. Empty on iPhone and iPad.
struct MacSizeMenu: View {
    @AppStorage(MacSize.key) private var raw = ""

    var body: some View {
        if Device.mac {
            Picker(loc("Control size"), selection: Binding(get: { MacSize.from(raw) }, set: { raw = $0.rawValue })) {
                ForEach(MacSize.allCases) { s in Text(loc(s.title)).tag(s) }
            }
        }
    }
}

/// Mac timeline (block 19b): the heights of its rows and the sizes of the track headers, in code points. The table
/// in docs/mac.md is in points on the screen at Normal (ruler 24, V1 72, layers 44, sound 44, captions 50); the
/// editor sets `scale` from the Control size and the rows grow with `zoom` (Option + wheel, the slider above the
/// headers). Static, because the lanes read their heights in many places; the editor rebuilds the timeline when
/// the Control size changes and the model publishes `rowZoom`. iPhone and iPad never read these.
enum TimelineRows {
    /// Code points per point on the screen, times the Control size.
    static var scale: CGFloat = MacMetrics.toCode
    /// The rows' vertical zoom: V1 from 48 to 120 points on the screen (72 at 1).
    static var zoom: CGFloat = saved
    static let zoomRange: ClosedRange<CGFloat> = (48.0 / 72)...(120.0 / 72)
    static let zoomKey = "macRowZoom"

    static var saved: CGFloat {
        let v = CGFloat(UserDefaults.standard.double(forKey: zoomKey))
        return v > 0 ? min(max(v, zoomRange.lowerBound), zoomRange.upperBound) : 1
    }

    /// A size that doesn't zoom (the ruler, the headers' buttons).
    static func fixed(_ screen: CGFloat) -> CGFloat { (screen * scale).rounded() }
    /// A row's height, zoomed.
    static func row(_ screen: CGFloat) -> CGFloat { (screen * scale * zoom).rounded() }
    /// A label on a clip or block: on the Mac about 11 points on the screen where the iPhone has 9 in code.
    static func label(_ base: CGFloat) -> CGFloat { Device.mac ? (base * 1.2 * scale).rounded() : base }
}
