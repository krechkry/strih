import SwiftUI
@testable import Bombocut

/// SwiftUI has a Canvas of its own.
typealias Canvas = Bombocut.Canvas
typealias LibraryItem = Bombocut.LibraryItem

/// The window's colors: calm neutral greys, lime for the one main button, what is selected and the playhead.
enum Ink {
    private static func color(_ dark: UInt32, _ light: UInt32, _ da: CGFloat = 1, _ la: CGFloat = 1) -> NSColor {
        func c(_ h: UInt32, _ a: CGFloat) -> NSColor {
            NSColor(srgbRed: CGFloat(h >> 16 & 255) / 255, green: CGFloat(h >> 8 & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: a)
        }
        let d = c(dark, da), l = c(light, la)
        return NSColor(name: nil) { $0.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? d : l }
    }
    static let nsBack = color(0x141415, 0xE9E9EC)
    static let nsPanel = color(0x1D1D1F, 0xF8F8F9)
    static let nsControl = color(0x2A2A2D, 0xFFFFFF)
    static let nsRaised = color(0x3A3A3E, 0xDEDEE3)
    static let nsLine = color(0xFFFFFF, 0x000000, 0.08, 0.10)
    static let nsText = color(0xF3F3F4, 0x1A1A1C)
    static let nsSoft = color(0xA6A6AD, 0x5A5A61)
    static let nsFaint = color(0x8F8F97, 0x6C6C74)
    static let nsLime = color(0xE4FF5A, 0xDDF94C)
    static let nsOnLime = color(0x15160A, 0x15160A)
    /// Lime as a line or a small sign: on white it needs to be darker to be seen.
    static let nsPick = color(0xE4FF5A, 0x7A8F00)
    static let nsWarn = color(0xFF9F45, 0xC2660A)
    /// Only for what deletes.
    static let red = Color(nsColor: color(0xFF6B62, 0xC9302C))
    static let nsClip = color(0x3B4A5E, 0xBAC9DB)
    static let nsWave = color(0x7E95B2, 0x5E7896)
    static let nsWords = color(0x5A4B7C, 0xCDC1E8)
    static let nsSound = color(0x2F5A4C, 0xB4DACB)
    static let nsSoundWave = color(0x79B39F, 0x4E8A75)
    static let nsLayer = color(0x634C94, 0xC6B4EE)
    /// An adjustment layer: grey with stripes across, so it never reads as a picture or a text.
    static var nsStripes: NSColor { NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? darkStripes : lightStripes }
    private static let darkStripes = stripes(0x47474C, 0x57575D), lightStripes = stripes(0xC9C9CF, 0xB9B9C0)
    private static func stripes(_ back: UInt32, _ line: UInt32) -> NSColor {
        let n = 10.0
        return NSColor(patternImage: NSImage(size: NSSize(width: n, height: n), flipped: false) { r in
            color(back, back).setFill(); r.fill()
            color(line, line).setStroke()
            for x in [-n, 0, n] { let p = NSBezierPath(); p.lineWidth = 2.5; p.move(to: NSPoint(x: x - 2, y: -2)); p.line(to: NSPoint(x: x + n + 2, y: n + 2)); p.stroke() }
            return true
        })
    }

    /// What a thing is there for, by color: the same on its block and at the head of its track. The names say it too, so
    /// nobody has to tell the colors apart.
    @MainActor static func kind(_ k: TrackKind, gif: Bool = false) -> NSColor { gif ? gifs : kinds[k] ?? nsClip }
    private static let gifs = color(0x7A6A22, 0xE2D691)
    private static let kinds: [TrackKind: NSColor] = [
        .video: color(0x3D5E94, 0xB4CBEF), .pictures: color(0x23697A, 0xA6D7E0), .changes: color(0x4A4A50, 0xC9C9CF), .texts: color(0x8E3E66, 0xF0BFD7), .titles: nsWords,
        .voice: color(0x8A5A22, 0xF0D0A2), .music: color(0x2F6A52, 0xB1DBC9), .sounds: color(0x9A4A2E, 0xF2BFA9),
    ]
    /// The same on a narrow stripe: what is light enough for words on it would be lost there.
    @MainActor static func mark(_ c: NSColor) -> NSColor { NSAppearance.currentDrawing().bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? c : wave(on: c, dark: false).blended(withFraction: 0.45, of: c) ?? c }
    /// The line between pictures and sounds.
    static let nsDivide = color(0x55555C, 0xAFAFB6)
    /// A wave on such a color.
    static func wave(on c: NSColor, dark: Bool) -> NSColor { let c = c.usingColorSpace(.sRGB) ?? c; return c.blended(withFraction: dark ? 0.42 : 0.38, of: dark ? .white : .black) ?? c }

    /// The soft colors of the tool groups (see `ToolGroup`): the iPad's, on white darker so they are seen.
    static let groupLook = Color(nsColor: color(0xCCBDFF, 0x6B4FC0)), groupFrame = Color(nsColor: color(0x9ED6FF, 0x1C6FA8))
    static let groupText = Color(nsColor: color(0xFFB3CC, 0xB8386A)), groupSound = Color(nsColor: color(0xFFD18F, 0x9A6108))

    static let back = Color(nsColor: nsBack), panel = Color(nsColor: nsPanel), control = Color(nsColor: nsControl)
    static let raised = Color(nsColor: nsRaised), line = Color(nsColor: nsLine), text = Color(nsColor: nsText)
    static let soft = Color(nsColor: nsSoft), faint = Color(nsColor: nsFaint), lime = Color(nsColor: nsLime)
    static let onLime = Color(nsColor: nsOnLime), pick = Color(nsColor: nsPick), warn = Color(nsColor: nsWarn)
}

extension Font {
    static let big = Font.system(size: 32, weight: .bold)
    static let head = Font.system(size: 15, weight: .semibold)
    static let body13 = Font.system(size: 13)
    static let small = Font.system(size: 11.5)
}

/// The usual button of the window: quiet, clearer under the mouse.
struct Plain: ButtonStyle {
    var big = false, bare = false, on = false
    @Environment(\.isEnabled) private var enabled
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .font(.system(size: big ? 14 : 13, weight: .medium)).lineLimit(1)
            .foregroundStyle(on ? Ink.pick : bare && !over ? Ink.soft : Ink.text)
            .padding(.horizontal, big ? 16 : bare ? 7 : 11).frame(height: big ? 36 : 28)
            .background(RoundedRectangle(cornerRadius: big ? 9 : 7).fill(c.isPressed ? Ink.raised : over || !bare ? Ink.control : .clear))
            .overlay(RoundedRectangle(cornerRadius: big ? 9 : 7).stroke(bare ? .clear : Ink.line))
            .brightness(over && !bare ? 0.04 : 0)
            .opacity(enabled ? 1 : 0.5)
            .contentShape(Rectangle())
            .onHover { over = $0 }
    }
}

/// The one main button of a screen.
struct Main: ButtonStyle {
    var big = false, wide = false
    @Environment(\.isEnabled) private var enabled
    @State private var over = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .font(.system(size: big ? 14 : 13, weight: .semibold)).lineLimit(1)
            .foregroundStyle(enabled ? Ink.onLime : Ink.faint)
            .padding(.horizontal, big ? 18 : 13).frame(maxWidth: wide ? .infinity : nil).frame(height: big ? 36 : 28)
            .background(RoundedRectangle(cornerRadius: big ? 9 : 7).fill(enabled ? Ink.lime : Ink.control))
            .brightness(!enabled ? 0 : c.isPressed ? -0.12 : over ? 0.06 : 0)
            .onHover { over = $0 }
    }
}

/// Two or three choices next to each other.
struct Choice<T: Hashable>: View {
    @Binding var pick: T
    let all: [(T, String)]
    var wide = false
    @Environment(\.picked) private var picked
    var body: some View {
        HStack(spacing: 2) {
            ForEach(all, id: \.0) { v, name in
                Button { pick = v; picked?() } label: {
                    Text(name).font(.system(size: 12.5, weight: .medium)).lineLimit(1).minimumScaleFactor(wide ? 0.8 : 1)
                        .foregroundStyle(pick == v ? Ink.text : Ink.soft)
                        .padding(.horizontal, wide ? 3 : 11).frame(maxWidth: wide ? .infinity : nil).frame(height: 24)
                        .background(RoundedRectangle(cornerRadius: 6).fill(pick == v ? Ink.raised : .clear))
                        .contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(pick == v ? .isSelected : [])
            }
        }
        .padding(2).background(RoundedRectangle(cornerRadius: 8).fill(Ink.back)).overlay(RoundedRectangle(cornerRadius: 8).stroke(Ink.line))
    }
}

struct Tick: View {
    let title: String
    @Binding var on: Bool
    var note: String? = nil
    var body: some View {
        Button { on.toggle() } label: {
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 4).fill(on ? Ink.lime : .clear)
                    .overlay(RoundedRectangle(cornerRadius: 4).stroke(on ? .clear : Ink.faint, lineWidth: 1.5))
                    .overlay { if on { Image(systemName: "checkmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(Ink.onLime) } }
                    .frame(width: 16, height: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.body13).foregroundStyle(Ink.text)
                    if let note { Text(note).font(.small).foregroundStyle(Ink.soft) }
                }
            }.contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// A card over a dimmed window.
struct Card<Content: View>: View {
    var width: CGFloat = 640
    var close: (() -> Void)?
    @ViewBuilder let content: Content
    var body: some View {
        ZStack {
            Color.black.opacity(0.5).ignoresSafeArea().contentShape(Rectangle()).onTapGesture { close?() }
            content
                .frame(width: width)
                .background(RoundedRectangle(cornerRadius: 18).fill(Ink.panel))
                .overlay(RoundedRectangle(cornerRadius: 18).stroke(Ink.line))
                .clipShape(RoundedRectangle(cornerRadius: 18))
                .shadow(color: .black.opacity(0.35), radius: 30, y: 14)
                .background { if SelfDrive.on { GeometryReader { g in Color.clear.onAppear { SelfDrive.card = g.frame(in: .global) }.onDisappear { SelfDrive.card = nil }.onChange(of: g.frame(in: .global)) { _, f in SelfDrive.card = f } } } }
        }
        .transition(.opacity)
    }
}

extension View {
    /// Lies over the picture and the timeline (the walk-through has to know, it draws those by itself).
    func onTop(_ name: String) -> some View {
        background { if SelfDrive.on { GeometryReader { g in Color.clear.onChange(of: g.frame(in: .global), initial: true) { _, f in SelfDrive.above[name] = f }.onDisappear { SelfDrive.above[name] = nil } } } }
    }
}

/// The mouse comes over it and leaves. (The system tells SwiftUI only about a real mouse on a Mac that isn't locked, so a
/// walk-through tells it by itself.)
private struct MouseOver: ViewModifier {
    let go: (Bool) -> Void
    @State private var id = UUID()
    func body(content: Content) -> some View {
        content.onHover(perform: go).background { if SelfDrive.on { GeometryReader { g in Color.clear.onChange(of: g.frame(in: .global), initial: true) { _, f in SelfDrive.under[id] = (f, SelfDrive.under[id]?.1 ?? false, go) }.onDisappear { SelfDrive.under[id] = nil } } } }
    }
}
extension View { func mouseOver(_ go: @escaping (Bool) -> Void) -> some View { modifier(MouseOver(go: go)) } }

struct Bar: View {
    /// nil: it runs, nobody knows how long
    var part: Double?
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Ink.raised)
                if let part {
                    Capsule().fill(Ink.lime).frame(width: max(4, g.size.width * min(1, max(0, part))))
                } else {
                    SwiftUI.TimelineView(.animation) { t in
                        let p = t.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.4) / 1.4
                        Capsule().fill(Ink.lime).frame(width: g.size.width * 0.3).offset(x: g.size.width * (p * 1.3 - 0.3))
                    }
                }
            }.clipShape(Capsule())
        }.frame(height: 5)
    }
}

/// Moves the window when dragged, like a title bar. A double click does what the person set for title bars.
///
/// It takes the mouse itself. Left to the system as a place that moves the window, a double click was answered twice (by
/// the system and by us) and the window ended up smaller than the screen.
struct DragStrip: NSViewRepresentable {
    final class V: NSView {
        private var down: NSEvent?
        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for e: NSEvent?) -> Bool { true }
        override func mouseDown(with e: NSEvent) { (window as? MainWindow)?.endTyping(); down = e }
        override func mouseDragged(with e: NSEvent) {
            guard let d = down, hypot(e.locationInWindow.x - d.locationInWindow.x, e.locationInWindow.y - d.locationInWindow.y) > 2 else { return }
            down = nil
            window?.performDrag(with: d)
        }
        override func mouseUp(with e: NSEvent) {
            guard down != nil, e.clickCount == 2 else { return }
            switch UserDefaults.standard.string(forKey: "AppleActionOnDoubleClick") {
            case "Minimize": window?.performMiniaturize(nil)
            case "None": break
            default: window?.performZoom(nil)   // "Zoom" and "Fill" are the same here: the whole free screen
            }
        }
    }
    func makeNSView(context: Context) -> V { V() }
    func updateNSView(_ v: V, context: Context) {}
}

extension Double {
    /// 0:09, 1:02:03
    var clock: String {
        let t = Int((self + 0.001).rounded(.down))   // 10.9999 is eleven
        return t >= 3600 ? String(format: "%d:%02d:%02d", t / 3600, t / 60 % 60, t % 60) : String(format: "%d:%02d", t / 60, t % 60)
    }
    /// 4.4 s, in Czech 4,4 s
    var secs: String { String(format: self < 59.95 ? "%.1f s" : "%.0f s", locale: Locale(identifier: Tongue.czech ? "cs" : "en"), self) }
}
