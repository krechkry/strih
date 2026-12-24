import SwiftUI
@testable import Bombocut

// Lines over the picture that help with composing it. Only here, never in the export. Kept as the iPhone keeps them.

extension Session {
    var gridKey: String { [UserDefaults.standard.string(forKey: "guides") ?? "thirds", UserDefaults.standard.bool(forKey: "guidesOn") ? "1" : "", UserDefaults.standard.string(forKey: "guideFrame") ?? ""].joined(separator: "|") }
    static var grids: (lines: Set<FrameGuide>, frame: GuideFrame) {
        let d = UserDefaults.standard
        guard d.bool(forKey: "guidesOn") else { return ([], .off) }
        return (FrameGuide.parse(d.string(forKey: "guides") ?? "thirds"), d.string(forKey: "guideFrame").flatMap(GuideFrame.init) ?? .off)
    }
}

struct GuideButton: View {
    let s: Session
    @AppStorage("guides") private var stored = "thirds"
    @AppStorage("guidesOn") private var on = false
    @AppStorage("guideFrame") private var frame = GuideFrame.off
    @State private var open = false
    var body: some View {
        let name = loc("Guides"), lit = on || s.guides, picked = FrameGuide.parse(stored)
        Button { open.toggle() } label: { Image(systemName: "squareshape.split.3x3").foregroundStyle(lit ? Ink.pick : Ink.soft) }.buttonStyle(Plain(bare: true))
            .help(L("Lines over the picture to compose by, only here", "Čáry přes obraz na kompozici, jen tady")).accessibilityLabel(name)
            .popover(isPresented: $open, arrowEdge: .top) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(name).font(.head).padding(.bottom, 2)
                    // where the networks put their buttons over a vertical video
                    if s.p.canvas.aspect < 0.8 {
                        SwitchRow(title: L("Buttons of Instagram and TikTok", "Tlačítka Instagramu a TikToku"), on: s.guides) { s.guides = $0 }
                        Rectangle().fill(Ink.line).frame(height: 1)
                    }
                    ForEach(FrameGuide.allCases) { g in
                        SwitchRow(title: loc(g.title), on: on && picked.contains(g)) { v in
                            var n = on ? picked : []
                            if v { n.insert(g) } else { n.remove(g) }
                            stored = FrameGuide.store(n)
                            on = !n.isEmpty || frame != .off
                            s.gridsSeen += 1
                        }
                    }
                    Rectangle().fill(Ink.line).frame(height: 1)
                    PickRow(title: loc("Frame for"), value: on ? frame : .off, all: GuideFrame.allCases.map { ($0, $0 == .off ? loc($0.title) : $0.title) }) { f in
                        if !on { stored = "" }
                        frame = f
                        on = f != .off || !FrameGuide.parse(stored).isEmpty
                        s.gridsSeen += 1
                    }
                    Text(L("The rest of the picture goes dark, so you see what stays in another shape.", "Zbytek obrazu ztmavne, takže vidíš, co zůstane v jiném tvaru.")).font(.small).foregroundStyle(Ink.soft).fixedSize(horizontal: false, vertical: true)
                }.padding(14).frame(width: 270)
            }
    }
}
