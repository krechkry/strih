import SwiftUI

/// The selected robo song in the Beats panel: what it stands in for, where the real song starts under the video,
/// and lining up its beat with the real song (a nudge, or tap to sync).
struct RoboPanel: View {
    @ObservedObject var model: EditorModel
    let item: AudioItem
    @ObservedObject private var work = RoboWork.shared
    /// Tap to sync: nil = not running, else when Start was pressed and the taps since.
    @State private var syncStart: CFTimeInterval?
    @State private var taps: [Double] = []
    @State private var syncNote: String?
    @State private var listening = false

    private var map: SongMap { item.robo! }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "music.quarternote.3").foregroundStyle(Theme.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: map.title).font(.pSubheadline.weight(.bold)).foregroundStyle(.white).lineLimit(1)
                    Text(verbatim: summary).font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if work.busy { ProgressView().tint(Theme.accent) }
            }

            Text(loc("Start the song at")).font(.pSubheadline.weight(.bold)).foregroundStyle(.white)
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(map.labelledSections.enumerated()), id: \.offset) { i, s in
                            let lit = abs(item.inPoint - s.start) < 0.05
                            Button { model.setRoboSongStart(item.id, s.start) } label: {
                                VStack(spacing: 1) {
                                    Text(verbatim: "\(s.kind.title) \(s.kind == .intro || s.kind == .outro ? "" : String(s.number))")
                                        .font(.pFootnote.weight(.bold))
                                    Text(verbatim: RoboText.clock(s.start)).font(.pCaption2.weight(.semibold).monospacedDigit())
                                }
                                .foregroundStyle(lit ? .black : .white)
                                .padding(.horizontal, 10).frame(minHeight: 40)
                                .background(lit ? Theme.accent : Theme.panel2, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .id(i)
                        }
                    }
                }
                .onAppear {
                    if let i = map.labelledSections.lastIndex(where: { $0.start <= item.inPoint + 0.05 }) { proxy.scrollTo(i, anchor: .center) }
                }
            }
            HStack(spacing: 6) {
                round("backward.end") { model.setRoboSongStart(item.id, item.inPoint - map.bar) }
                Text(verbatim: String(format: loc("Song from %@ (one bar: %@)"), RoboText.clock(item.inPoint), String(format: "%.2fs", map.bar)))
                    .font(.pFootnote.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity)
                round("forward.end") { model.setRoboSongStart(item.id, item.inPoint + map.bar) }
            }

            Text(loc("Line up the beat with the real song")).font(.pSubheadline.weight(.bold)).foregroundStyle(.white)
            RoboRoughHint(map: map)
            ListenButton(map: map) { listening = true }
                .disabled(work.busy)
            HStack(spacing: 6) {
                round("chevron.left") { Task { await model.nudgeRoboBeat(item.id, by: -map.beat / 8) } }
                Text(verbatim: String(format: loc("First bar at %@"), String(format: "%.2fs", map.firstBeat)))
                    .font(.pFootnote.weight(.semibold).monospacedDigit()).foregroundStyle(Theme.muted)
                    .frame(maxWidth: .infinity)
                round("chevron.right") { Task { await model.nudgeRoboBeat(item.id, by: map.beat / 8) } }
            }
            .disabled(work.busy)
            tapSync

            if let hint = RoboText.startHint(item) {
                Text(verbatim: hint).font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let e = work.error {
                Text(verbatim: e).font(.pFootnote.weight(.semibold)).foregroundStyle(.orange)
            }
        }
        .sheet(isPresented: $listening) {
            ListenSheet(map: map) { heard in Task { await model.replaceRoboMap(item.id, with: heard) } }
        }
    }

    private var summary: String {
        var parts = [String(format: loc("%@ BPM"), map.bpm == map.bpm.rounded() ? String(Int(map.bpm)) : String(format: "%.1f", map.bpm)),
                     map.keyName, RoboText.clock(map.duration)]
        parts.append(map.guesses.structure ? loc("parts estimated") : loc("parts from the song's timing"))
        if map.gridFrom == "listen" { parts.append(loc("beat heard in the song")) }
        if map.guesses.grid { parts.append(loc("check the beat")) }
        if map.guesses.tempo { parts.append(loc("tempo estimated")) }
        return parts.joined(separator: ", ")
    }

    @ViewBuilder private var tapSync: some View {
        if let t0 = syncStart {
            Text(String(format: loc("Tap along with the beat (%lld taps)"), taps.count))
                .font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
            HStack(spacing: 6) {
                Button {
                    taps.append(CACurrentMediaTime() - t0)
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    Text(loc("Tap")).font(.pHeadline.weight(.heavy)).foregroundStyle(.black)
                        .frame(maxWidth: .infinity, minHeight: 64)
                        .background(Theme.accent, in: RoundedRectangle(cornerRadius: 14))
                }
                .buttonStyle(.plain)
                VStack(spacing: 6) {
                    wide(loc("Done")) {
                        let got = taps
                        syncStart = nil
                        taps = []
                        Task {
                            let ok = await model.tapSyncRobo(item.id, taps: got)
                            syncNote = ok ? loc("Beat lined up with your taps.") : loc("Not enough steady taps. Try again, at least 8 on the beat.")
                        }
                    }
                    wide(loc("Cancel")) { syncStart = nil; taps = [] }
                }
                .frame(width: 110)
            }
        } else {
            wide(loc("Tap to sync")) {
                syncNote = nil
                taps = []
                syncStart = CACurrentMediaTime()
            }
            Text(verbatim: syncNote ?? loc("Play the real song on another device and press Tap to sync the moment it starts. Then tap along with the beat."))
                .font(.pFootnote.weight(.semibold)).foregroundStyle(Theme.muted)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func round(_ icon: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.pSubheadline.weight(.bold)).foregroundStyle(.white)
                .frame(width: 40, height: 40)
                .background(Theme.panel2, in: Circle())
        }
        .buttonStyle(.plain)
    }

    private func wide(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title).font(.pSubheadline.weight(.bold)).foregroundStyle(.white)
                .lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 40)
                .background(Theme.panel2, in: Capsule())
        }
        .buttonStyle(.plain)
    }
}
