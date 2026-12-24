import SwiftUI
@testable import Bombocut

// Colors somebody likes: the same list and the same way of writing it down as on the iPhone (`FavoriteColors` there).

extension RGBA {
    var hex: String {
        func n(_ v: Double) -> Int { Int((min(max(v, 0), 1) * 255).rounded()) }
        return String(format: "%02X%02X%02X", n(r), n(g), n(b))
    }
    init?(hex: String) {
        var t = hex.trimmingCharacters(in: .whitespaces).uppercased()
        if t.hasPrefix("#") { t.removeFirst() }
        if t.count == 3 { t = t.map { "\($0)\($0)" }.joined() }
        guard t.count == 6, let v = Int(t, radix: 16) else { return nil }
        self.init(r: Double(v >> 16 & 255) / 255, g: Double(v >> 8 & 255) / 255, b: Double(v & 255) / 255)
    }
}

enum LikedInks {
    static let most = 18
    static var start: String { encode(RGBA.palette) }
    static func decode(_ raw: String) -> [RGBA] { raw.split(separator: ";").compactMap { RGBA(hex: String($0)) } }
    static func encode(_ all: [RGBA], had: Int = 0) -> String { all.prefix(max(most, had)).map(\.hex).joined(separator: ";") }
}

/// All of the person's colors, one more or one less, and a color by its number.
struct InkCard: View {
    let color: RGBA, use: (RGBA) -> Void
    @AppStorage(FavoriteColors.key) private var raw = LikedInks.start
    @State private var number = ""
    var body: some View {
        let all = LikedInks.decode(raw), has = all.contains { $0.near(color) }
        VStack(alignment: .leading, spacing: 10) {
            Text(L("My colors", "Moje barvy")).font(.head)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(24), spacing: 6), count: 6), alignment: .leading, spacing: 6) {
                ForEach(all, id: \.hex) { c in
                    Button { use(c) } label: { Circle().fill(c.color).frame(width: 20, height: 20).overlay(Circle().stroke(Ink.line)).padding(2).overlay(Circle().stroke(c.near(color) ? Ink.pick : .clear, lineWidth: 1.5)) }
                        .buttonStyle(.plain).accessibilityLabel("#" + c.hex).help("#" + c.hex)
                        .contextMenu { Button(L("Take it out of My colors", "Vyndat z Mých barev")) { drop(c) } }
                }
            }
            HStack(spacing: 8) {
                Button { has ? drop(color) : add(color) } label: {
                    HStack(spacing: 6) { Circle().fill(color.color).frame(width: 13, height: 13).overlay(Circle().stroke(Ink.line)); Text(has ? L("Take this one out", "Vyndat tuhle") : L("Add this one", "Přidat tuhle")) }
                }.buttonStyle(Plain()).disabled(!has && all.count >= LikedInks.most)
                TextField("#", text: $number).textFieldStyle(.roundedBorder).font(.system(size: 12).monospaced()).frame(width: 78).accessibilityLabel(L("Number of the color", "Číslo barvy"))
                    .onSubmit { if let c = RGBA(hex: number) { use(c) }; number = "#" + (RGBA(hex: number) ?? color).hex }
            }
        }
        .padding(14).onAppear { number = "#" + color.hex }.onChange(of: color.hex) { _, h in number = "#" + h }
    }
    // (the newest is the first one)
    private func add(_ c: RGBA) { let all = LikedInks.decode(raw); raw = LikedInks.encode([c] + all.filter { !$0.near(c) }, had: all.count) }
    private func drop(_ c: RGBA) { let all = LikedInks.decode(raw); raw = LikedInks.encode(all.filter { !$0.near(c) }, had: all.count) }
}
