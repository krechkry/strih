import SwiftUI

/// The playhead's time on its own (1.5). While playing it changes 60 times a second; when it lived on
/// `EditorModel` as `@Published`, every tick redrew the whole editor (EditorView, preview, every timeline row).
/// Now only the views that move with the time watch this clock (the time readout, the timeline's scroll,
/// caption lines, the voiceover row, panels that show time). The rest of the editor hears about the time
/// a few times a second while playing (`EditorModel.editorRefresh`) and on every change when paused.
@MainActor
final class PlayheadClock: ObservableObject {
    @Published var time: Double = 0
}

/// Draws its content again on every playhead tick, without redrawing the view around it.
struct PlayheadReader<Content: View>: View {
    @ObservedObject var clock: PlayheadClock
    @ViewBuilder var content: (Double) -> Content

    var body: some View { content(clock.time) }
}

/// Calls `changed` whenever the playhead moves (like `.onChange(of: currentTime)` on the view it sits in),
/// without making that view redraw. Put it in a `.background`.
struct PlayheadWatcher: View {
    @ObservedObject var clock: PlayheadClock
    var changed: (_ old: Double, _ new: Double) -> Void

    var body: some View {
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .onChange(of: clock.time) { old, new in changed(old, new) }
    }
}

extension View {
    /// `.onChange(of: model.currentTime)` that doesn't need the whole view to redraw on every tick.
    func onPlayheadChange(_ clock: PlayheadClock, _ changed: @escaping (_ old: Double, _ new: Double) -> Void) -> some View {
        background(PlayheadWatcher(clock: clock, changed: changed))
    }
}
