import SwiftUI

/// Text in panels (block 25b). On iPhone and iPad each one is exactly the system text style it is named after.
/// On the Mac the app runs "like an iPad", where text styles don't follow any size setting and come out tiny
/// (a caption is 9 points on the screen). There each one is a fixed Mac size from the HIG (R-10, R-11), times the
/// View menu's Control size, so panel text grows with Larger like the bars do and nothing is under 10 points.
///
/// Sizes on the Mac's screen at Normal: caption2 10, caption and footnote 11, subheadline and callout 12,
/// body and headline 13, title3 15, title2 17, title 22.
@MainActor
extension Font {
    static var pCaption2: Font { panel(.caption2, 10) }
    static var pCaption: Font { panel(.caption, 11) }
    static var pFootnote: Font { panel(.footnote, 11) }
    static var pSubheadline: Font { panel(.subheadline, 12) }
    static var pCallout: Font { panel(.callout, 12) }
    static var pBody: Font { panel(.body, 13) }
    static var pHeadline: Font { panel(.headline, 13, weight: .semibold) }
    static var pTitle3: Font { panel(.title3, 15) }
    static var pTitle2: Font { panel(.title2, 17) }
    static var pTitle: Font { panel(.title, 22) }

    /// A fixed size (in the app's points, as on iPhone). On the Mac it stays what it was, only never under 10 points
    /// on the screen, and grows with Control size.
    static func ms(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        guard Device.mac else { return .system(size: size, weight: weight, design: design) }
        return .system(size: MacMetrics.live.pt(max(10, size / MacMetrics.toCode)), weight: weight, design: design)
    }

    private static func panel(_ ios: Font, _ mac: CGFloat, weight: Font.Weight = .regular) -> Font {
        guard Device.mac else { return ios }
        return .system(size: MacMetrics.live.pt(mac), weight: weight)
    }
}
