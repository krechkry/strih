import SwiftUI

/// Mac (block 30): the first time a project opens, a card over the editor asks how big the controls should be, with
/// a small preview of each size (Normal, Larger, Largest). A click changes the editor behind it at once; Done keeps
/// it. Later it is View > Control size. iPhone and iPad never show it; demos only with `-demo sizechoose`.
struct MacSizeChooser: ViewModifier {
    @AppStorage(MacSize.key) private var raw = ""
    @AppStorage("macSizeChosen") private var chosen = false
    @State private var showing = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if showing {
                    ZStack {
                        Color.black.opacity(0.55).ignoresSafeArea()
                            .onTapGesture { done() }
                        card
                    }
                    .transition(.opacity)
                }
            }
            .onAppear {
                guard Device.mac else { return }
                if Demo.mode == "sizechoose" { showing = true; return }
                if Demo.mode == nil && !chosen {
                    // the editor settles first, then the card comes up over it
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(500))
                        withAnimation(.easeOut(duration: 0.2)) { showing = true }
                    }
                }
            }
    }

    private var picked: MacSize { MacSize.from(raw) }

    private func done() {
        // the size seen now stays, also when it was the screen's own pick
        if MacSize(rawValue: raw) == nil { raw = picked.rawValue }
        chosen = true
        withAnimation(.easeOut(duration: 0.15)) { showing = false }
    }

    // The card is drawn at Normal, whatever is picked, so it doesn't jump while you choose.
    private var m: MacMetrics { MacMetrics(size: .normal) }

    private var card: some View {
        VStack(alignment: .leading, spacing: m.pt(16)) {
            VStack(alignment: .leading, spacing: m.pt(4)) {
                Text(loc("How big should the controls be?"))
                    .font(.system(size: m.pt(17), weight: .semibold))
                Text(loc("Pick what reads well on this screen. You can change it any time in View > Control size."))
                    .font(.system(size: m.pt(12), weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            // all three the same height (critic U-7)
            HStack(alignment: .top, spacing: m.pt(12)) {
                ForEach(MacSize.allCases) { s in option(s) }
            }
            .fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button { done() } label: { Text(loc("Done")).frame(minWidth: m.pt(64)) }
                .buttonStyle(MacPill(lime: true, mac: m))
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(m.pt(24))
        .frame(width: m.pt(660))
        .background(Theme.panel, in: RoundedRectangle(cornerRadius: m.pt(16)))
        .overlay(RoundedRectangle(cornerRadius: m.pt(16)).strokeBorder(Theme.line))
        .shadow(color: .black.opacity(0.5), radius: 30, y: 10)
    }

    private func option(_ s: MacSize) -> some View {
        let on = picked == s
        return Button {
            withAnimation(.snappy) { raw = s.rawValue }
        } label: {
            VStack(alignment: .leading, spacing: m.pt(8)) {
                // the sample at its real size; bigger shows less, faded out at the bottom (critic U-5)
                SizeSample(mac: MacMetrics(size: s))
                    .frame(width: m.pt(176), height: m.pt(104), alignment: .topLeading)
                    .clipped()
                    .mask(LinearGradient(stops: [.init(color: .black, location: 0.75), .init(color: .clear, location: 1)],
                                         startPoint: .top, endPoint: .bottom))
                    .background(Theme.bg, in: RoundedRectangle(cornerRadius: m.pt(8)))
                HStack(spacing: m.pt(6)) {
                    Text(loc(s.title)).font(.system(size: m.pt(13), weight: .semibold))
                    Spacer(minLength: 0)
                    Image(systemName: on ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: m.pt(15), weight: .semibold))
                        .foregroundStyle(on ? Theme.accent : Theme.muted)
                }
                Text(loc(s.hint))
                    .font(.system(size: m.pt(11), weight: .medium))
                    .foregroundStyle(Theme.muted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(m.pt(10))
            // three equal columns inside the card: (660 - 2 x 24 - 2 x 12) / 3 (critic U-6)
            .frame(width: m.pt(196))
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .background(Theme.panel2.opacity(0.5), in: RoundedRectangle(cornerRadius: m.pt(12)))
            .overlay(RoundedRectangle(cornerRadius: m.pt(12)).strokeBorder(on ? Theme.accent : Theme.line, lineWidth: on ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// A corner of the editor at one Control size, at its real size (cut off by the frame, so bigger shows less):
/// a panel title, two slider rows and two tools of the tool bar.
private struct SizeSample: View {
    let mac: MacMetrics

    var body: some View {
        VStack(alignment: .leading, spacing: mac.pt(6)) {
            Text(loc("Adjust")).font(.system(size: mac.title, weight: .semibold))
            row(loc("Brightness"), 0.6)
            row(loc("Contrast"), 0.35)
            HStack(spacing: mac.pt(4)) {
                tool("scissors", loc("Split"))
                tool("speedometer", loc("Speed"))
                tool("textformat", loc("Text"))
            }
        }
        .padding(mac.pt(8))
        .foregroundStyle(.white)
    }

    private func row(_ name: String, _ v: CGFloat) -> some View {
        HStack(spacing: mac.pt(6)) {
            Text(name).font(.system(size: mac.textLabel, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                .lineLimit(1).frame(width: mac.pt(64), alignment: .leading)
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.panel2).frame(height: mac.pt(4))
                Capsule().fill(Theme.accent).frame(width: mac.pt(60) * v, height: mac.pt(4))
            }
            .frame(width: mac.pt(60), alignment: .leading)
        }
    }

    private func tool(_ icon: String, _ name: String) -> some View {
        VStack(spacing: mac.pt(2)) {
            Image(systemName: icon).font(.system(size: mac.toolIcon, weight: .semibold))
            Text(name).font(.system(size: mac.small, weight: .medium)).lineLimit(1)
        }
        .frame(width: mac.pt(48))
    }
}

extension MacSize {
    /// One line under each size in the first-time chooser.
    var hint: String {
        switch self {
        case .normal: return "Like other Mac apps. Most room for the video."
        case .larger: return "Easier to read from further away."
        case .largest: return "Big text and buttons, for a TV or a big monitor far away."
        }
    }
}
