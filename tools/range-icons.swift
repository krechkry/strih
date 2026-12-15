// Draws the proposal sheet for the start / end marks of the exported part (iOS 1.5) as a PNG, from the app's own
// shapes. On a Mac:
//   swiftc -parse-as-library tools/range-icons.swift Bombocut/Editor/RangeMarks.swift -o /tmp/range-icons
//   /tmp/range-icons out.png
import AppKit
import SwiftUI

private let accent = Color(red: 0.894, green: 1.0, blue: 0.353)
private let bg = Color(red: 0.05, green: 0.055, blue: 0.063)
private let panel2 = Color(red: 0.12, green: 0.125, blue: 0.14)
private let names: [RangeMarkStyle: String] = [
    .flag: "A  Vlajky", .barArrow: "B  Hrana a šipka", .bracketHead: "C  Závorka s playheadem",
    .wedge: "D  Hrana s klínem", .halfPill: "E  Kraj klipu", .chevron: "F  Hrana a chevron",
]

/// Play, the In / Out group (separated in its own capsule) and the time, like the editor's transport.
private struct Transport: View {
    let style: RangeMarkStyle
    let set: Bool
    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "play.fill").font(.system(size: 19, weight: .bold)).foregroundStyle(.white)
                .frame(width: 34)
            HStack(spacing: 2) {
                RangeMark(style: style).frame(width: 11.7, height: 20).frame(width: 36, height: 34)
                RangeMark(style: style, end: true).frame(width: 11.7, height: 20).frame(width: 36, height: 34)
                if set {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .heavy)).foregroundStyle(.white.opacity(0.85))
                        .frame(width: 20, height: 20).background(panel2, in: Circle()).frame(width: 28, height: 34)
                }
            }
            .foregroundStyle(set ? accent : .white)
            .padding(.horizontal, 4)
            .background(set ? accent.opacity(0.14) : Color.white.opacity(0.06), in: Capsule())
            .overlay(Capsule().strokeBorder(set ? accent.opacity(0.55) : Color.white.opacity(0.14), lineWidth: 1))
            Text(verbatim: "0:02.2 / 0:37.0").font(.system(size: 17, weight: .semibold).monospacedDigit())
                .foregroundStyle(.white)
        }
        .padding(10)
    }
}

/// The ruler with the dashed line on its top edge and the two handles hanging from it, one held.
private struct Ruler: View {
    let style: RangeMarkStyle
    var body: some View {
        SwiftUI.Canvas { ctx, size in
            for i in 0..<4 {
                let x = CGFloat(i) * 90 + 10
                ctx.fill(Path(CGRect(x: x, y: 20, width: 1, height: 6)), with: .color(.white.opacity(0.35)))
                ctx.draw(Text(verbatim: "\(i * 2)s").font(.system(size: 9, weight: .semibold)).foregroundStyle(.white.opacity(0.5)),
                         at: CGPoint(x: x + 3, y: 14), anchor: .leading)
            }
            ctx.fill(Path(CGRect(x: 0, y: 26, width: 60, height: 40)), with: .color(.black.opacity(0.45)))
            ctx.fill(Path(CGRect(x: 230, y: 26, width: size.width - 230, height: 40)), with: .color(.black.opacity(0.45)))
            var line = Path()
            line.move(to: CGPoint(x: 60, y: 1))
            line.addLine(to: CGPoint(x: 230, y: 1))
            ctx.stroke(line, with: .color(accent.opacity(0.55)), style: StrokeStyle(lineWidth: 2, dash: [5, 4]))
            ctx.fill(RangeMark(style: style).path(in: CGRect(x: 60, y: 0, width: 11.7, height: 20)), with: .color(accent.opacity(0.8)))
            // the end handle held: bigger, full colour, a thin line down
            ctx.fill(Path(CGRect(x: 229.25, y: 0, width: 1.5, height: 66)), with: .color(accent.opacity(0.7)))
            ctx.fill(RangeMark(style: style, end: true).path(in: CGRect(x: 230 - 14, y: 0, width: 14, height: 24)), with: .color(accent))
        }
        .frame(width: 300, height: 66)
        .background(LinearGradient(colors: [bg, bg, Color(red: 0.15, green: 0.2, blue: 0.35)], startPoint: .top, endPoint: .bottom))
    }
}

private struct Sheet: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(verbatim: "In / Out: návrhy ikon (výchozí A). Vlevo bez části, uprostřed s částí, vpravo timeline (konec držený).")
                .font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
            ForEach(RangeMarkStyle.allCases, id: \.self) { s in
                HStack(spacing: 18) {
                    Text(verbatim: names[s] ?? "").font(.system(size: 15, weight: .heavy)).foregroundStyle(accent)
                        .frame(width: 190, alignment: .leading)
                    HStack(spacing: 18) {
                        RangeMark(style: s).frame(width: 28, height: 48)
                        RangeMark(style: s, end: true).frame(width: 28, height: 48)
                    }
                    .foregroundStyle(.white)
                    .frame(width: 90)
                    Transport(style: s, set: false)
                    Transport(style: s, set: true)
                    Ruler(style: s)
                }
                .padding(.vertical, 6)
                .padding(.horizontal, 12)
                .background(Color.white.opacity(0.03), in: RoundedRectangle(cornerRadius: 12))
            }
        }
        .padding(24)
        .background(bg)
    }
}

@main
struct RangeIcons {
    @MainActor static func main() {
        let out = CommandLine.arguments.dropFirst().first ?? "range-icons.png"
        let r = ImageRenderer(content: Sheet().environment(\.colorScheme, .dark))
        r.scale = 2
        guard let img = r.cgImage else { print("render failed"); exit(1) }
        let rep = NSBitmapImageRep(cgImage: img)
        try! rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: out))
        print("wrote \(out) \(img.width)x\(img.height)")
    }
}
