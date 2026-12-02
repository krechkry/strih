import SwiftUI

/// One type scale for the Mac (block 30). On iPhone and iPad each font below is exactly the system text style it is
/// named after, so nothing changes there. On the Mac the app runs "like an iPad", where text styles don't follow any
/// size setting and come out at 77 % (a caption is 9 points on the screen, a fixed 17 is 13), so sizes came out
/// random. There every font is one step of this scale, times the View menu's Control size:
///
///   step     screen pt   used for
///   small        11      notes, help under controls, counts, tile names (caption, caption2, footnote)
///   label        12      row labels, values, secondary lines (subheadline, callout)
///   body         13      ordinary text, buttons, names; headline = body in semibold
///   heading      15      section and card titles (title3)
///   title        17      a sheet's or screen's title (title2)
///   display      22      big titles on welcome screens (title)
///   hero         28      the BOMBOCUT name on the home and welcome screens (largeTitle)
///
/// Weight: the iPhone sets medium for the whole app (`.fontWeight(.medium)` in BombocutApp), so the Mac's plain
/// text is medium too (it was regular and looked thin, "like a placeholder"). The family is the iPhone's: the
/// system font (SF Pro), nothing else, so iPhone and Mac read the same.
@MainActor
extension Font {
    static var pCaption2: Font { panel(.caption2, 11) }
    static var pCaption: Font { panel(.caption, 11) }
    static var pFootnote: Font { panel(.footnote, 11) }
    static var pSubheadline: Font { panel(.subheadline, 12) }
    static var pCallout: Font { panel(.callout, 12) }
    static var pBody: Font { panel(.body, 13) }
    static var pHeadline: Font { panel(.headline, 13, weight: .semibold) }
    static var pTitle3: Font { panel(.title3, 15, weight: .semibold) }
    static var pTitle2: Font { panel(.title2, 17, weight: .semibold) }
    static var pTitle: Font { panel(.title, 22, weight: .bold) }
    static var pLargeTitle: Font { panel(.largeTitle, 28, weight: .heavy) }

    /// The steps of the scale in points on the Mac's screen (see above), plus 10 for the ruler and clip labels.
    static let macSteps: [CGFloat] = [10, 11, 12, 13, 15, 17, 22, 28]

    /// A fixed size (in the app's points, as on iPhone). On the Mac it snaps to the nearest step of the scale (never
    /// under 11 points on the screen; 10 only when asked for 10 or less) and grows with Control size. Sizes above
    /// the scale (big countdown numbers, art) stay as they are.
    static func ms(_ size: CGFloat, weight: Font.Weight = .regular, design: Font.Design = .default) -> Font {
        guard Device.mac else { return .system(size: size, weight: weight, design: design) }
        return .system(size: MacMetrics.live.pt(macStep(size / MacMetrics.toCode)), weight: macWeight(weight), design: design)
    }

    /// The step of the scale nearest to `screen` points (11 at least, 10 only for 10 and less).
    nonisolated static func macStep(_ screen: CGFloat) -> CGFloat {
        if screen <= 10.4 { return 10 }
        if screen > 32 { return screen.rounded() }
        return macSteps.dropFirst().min { abs($0 - screen) < abs($1 - screen) } ?? screen
    }

    /// Regular text is medium on the Mac, like the iPhone's whole app (see above).
    nonisolated static func macWeight(_ w: Font.Weight) -> Font.Weight { w == .regular ? .medium : w }

    private static func panel(_ ios: Font, _ mac: CGFloat, weight: Font.Weight = .regular) -> Font {
        guard Device.mac else { return ios }
        return .system(size: MacMetrics.live.pt(mac), weight: macWeight(weight))
    }
}
