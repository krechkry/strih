import AppKit
import SwiftUI
@testable import Bombocut

/// How the timeline looks, the same in every project: pictures on the clips or only colors, and how high the tracks are.
@MainActor @Observable
final class TrackLook {
    static let shared = TrackLook()
    private static func number(_ k: String) -> Double? { UserDefaults.standard.object(forKey: k) as? Double }

    /// Pictures on the clips. Without them nothing reads them from the files at all.
    var pictures = UserDefaults.standard.object(forKey: "macPictures") as? Bool ?? true { didSet { UserDefaults.standard.set(pictures, forKey: "macPictures") } }
    /// The height of all tracks with pictures and of all with sounds. nil: they fit themselves to the room.
    var pic = number("macHighPictures") { didSet { UserDefaults.standard.set(pic, forKey: "macHighPictures") } }
    var sound = number("macHighSounds") { didSet { UserDefaults.standard.set(sound, forKey: "macHighSounds") } }
}

/// What is on the timeline and how it looks, from the icon at the very left of the bar. One line for one thing, so more of
/// them can come.
struct TrackLookPanel: View {
    let s: Session
    @Bindable private var look = TrackLook.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Timeline").font(.head).padding(.bottom, 8)
            line(Act.pictures.title) { Toggle(isOn: $look.pictures) {}.toggleStyle(Flip()).accessibilityLabel(Act.pictures.title) }
            line(L("Picture height", "Výška obrazu")) { slide(false) }
            line(L("Sound height", "Výška zvuku")) { slide(true) }
            button(Act.evenTracks, L("Usual heights", "Vrátit výchozí výšky"), L("Heights of all tracks, and the line between picture and sound", "Výšky všech stop i čára mezi obrazem a zvukem"))
            Rectangle().fill(Ink.line).frame(height: 1).padding(.vertical, 8)
            button(Act.tidy, Act.tidy.title)
            Text(L("Over the timeline: Shift and the wheel for the height, Option and the wheel to zoom, Cmd and the wheel to move in time. The line between picture and sound and the edges of the track heads can be pulled, a double click puts them back.",
                   "Nad timeline: Shift a kolečko mění výšku, Option a kolečko přibližuje, Cmd a kolečko posouvá v čase. Čára mezi obrazem a zvukem i okraje hlaviček stop se dají táhnout, dvojklik je vrátí."))
                .font(.small).foregroundStyle(Ink.faint).fixedSize(horizontal: false, vertical: true).padding(.top, 10)
        }.padding(14).frame(width: 300)
    }

    private func line(_ name: String, @ViewBuilder _ what: () -> some View) -> some View {
        HStack(spacing: 10) { Text(name).font(.body13); Spacer(minLength: 8); what() }.frame(height: 32)
    }
    private func slide(_ sound: Bool) -> some View {
        Slide(value: Binding { s.zoom.high(sound: sound) } set: { s.zoom.view?.grow(sound: sound, to: $0) }, range: (sound ? Lanes.least : Lanes.lowest)...Lanes.most)
            .frame(width: 130).accessibilityLabel(sound ? L("Sound height", "Výška zvuku") : L("Picture height", "Výška obrazu"))
    }
    private func button(_ a: Act, _ name: String, _ help: String = "") -> some View {
        Button { a.run() } label: { Label(name, systemImage: a.icon).frame(maxWidth: .infinity, alignment: .leading) }.buttonStyle(Plain(bare: true)).disabled(!a.isPossible).help(a.isPossible ? help : a.missing).padding(.leading, -7)
    }
}
