import SwiftUI

/// What the round button that closes a panel or a menu says (Krystof 2026-12-24: the grey check on Remove silence
/// looked like it confirms the cut).
enum PanelEnd: Equatable {
    /// A cross: leaving settles nothing. The big button in the panel hasn't done its work yet, or it's a library
    /// to pick from with a tap.
    case close
    /// A check: what was changed already holds, this only says "finished".
    case done

    var icon: String { self == .close ? "xmark" : "checkmark" }
    /// What VoiceOver reads.
    var label: String { self == .close ? "Close" : "Done" }
}

/// Closes a panel, a menu or a screen: a dark glass circle with a thin edge and a lime cross or check, the look
/// iOS gives the cross of the GIFs menu. Real glass from iOS 26, drawn to match before it. The one button for
/// this in the whole app; the lime `DoneCheck` is only for the end of a selection on the timeline.
struct EndButton: View {
    /// In an editor panel and the menus over it: fits the handle row, so the panel stays as tall as it was.
    static let panel: CGFloat = 36
    /// On a screen of its own, as big as iOS makes it in a title bar.
    static let screen: CGFloat = 44
    /// The finger always gets at least this much.
    private static let touch: CGFloat = 44

    let end: PanelEnd
    var size = EndButton.panel
    /// In a system title bar (`.toolbar`): from iOS 26 the bar makes the glass itself.
    var inBar = false
    /// Read by VoiceOver instead of Close / Done (Save, Cancel).
    var label: String?
    let action: () -> Void

    var body: some View {
        if inBar, #available(iOS 26.0, *) {
            Button(action: action) { Image(systemName: end.icon).font(.body.weight(.bold)) }
                .tint(Theme.accent)
                .accessibilityLabel(loc(label ?? end.label))
        } else {
            round
        }
    }

    private var round: some View {
        let reach = max(size, Self.touch)
        return Button(action: action) {
            Image(systemName: end.icon)
                .font(.system(size: size * 0.39, weight: .bold))
                .foregroundStyle(Theme.accent)
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .modifier(EndGlass())
                .frame(width: reach, height: reach)
                .contentShape(Rectangle())
                .contentShape(.hoverEffect, Circle())
        }
        .buttonStyle(.plain)
        .hoverEffect(.lift)
        // only the touch is bigger: around it everything sits as if the button was `size`
        .padding((size - reach) / 2)
        // the panel's work got done (captions made, a shake measured): the cross turns into a check
        .animation(.snappy(duration: 0.25), value: end)
        .accessibilityLabel(loc(label ?? end.label))
    }
}

/// The circle under the icon.
private struct EndGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            // the dark circle under the glass keeps it dark over a bright picture too: glass alone turns light
            // there and the lime fades (a tint doesn't help, the glass still shows what's behind it)
            content.glassEffect(.regular.tint(Theme.bg.opacity(0.35)).interactive(), in: .circle)
                .background { Circle().fill(Theme.bg.opacity(0.7)) }
        } else {
            content.background { EndDisc() }
        }
    }
}

/// The same circle drawn, for iOS 18 to 25 (colors measured from the glass on a panel).
struct EndDisc: View {
    var body: some View {
        Circle()
            .fill(Color(red: 0.184, green: 0.2, blue: 0.208))
            .overlay {
                Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.14), .white.opacity(0.04), .white.opacity(0.18)],
                                                     startPoint: .top, endPoint: .bottom), lineWidth: 1)
            }
            .shadow(color: .black.opacity(0.35), radius: 2)
    }
}

extension EditorSheet {
    /// The cross or the check of each editing panel. No `default` on purpose: a new panel has to decide.
    @MainActor
    func end(_ model: EditorModel) -> PanelEnd {
        switch self {
        // the big button cuts, exports or starts tracking, and the panel goes with it
        case .silence, .export, .trackPick: return .close
        // a tap on a shape sets it and closes the panel
        case .canvas: return .close
        // a check once there is something made to look after
        case .captions: return model.captionsEditable ? .done : .close
        case .stabilize: return model.editedStabilization != nil || model.holdsSubject ? .done : .close
        case .track: return model.editedTracking != nil ? .done : .close
        case .overlayTrack: return model.selectedOverlayIndex.map { model.project.overlays[$0].pin != nil } == true ? .done : .close
        case .autoMix: return model.project.autoMix != nil && model.autoMixWorking == nil ? .done : .close
        // sliders, switches and tiles: every touch already changed the video
        case .volume, .speed, .adjust, .overlay, .mask, .chromaKey, .motionBlur, .animation, .layout, .guides, .audio,
             .speech, .easing, .autoZoom, .crop, .background, .filters, .beats, .fx, .audioFX, .adjustArea, .gifReplace:
            return .done
        }
    }
}

extension EditorModel {
    /// The captions panel is on the captions themselves, not on the page that generates them (none yet, being made,
    /// or Generate again).
    var captionsEditable: Bool {
        let working = captionJob.map { $0.error == nil } ?? false
        return project.captions != nil && !working && !captionsGenerator
    }
}
