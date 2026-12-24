import AVFoundation
import SwiftUI
@testable import Bombocut

struct HomeView: View {
    let desk: Desk
    private var first: Bool { desk.projects.isEmpty && desk.tab == .projects }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                DragStrip()
                if !desk.projects.isEmpty {
                    Choice(pick: Binding { desk.tab } set: { desk.tab = $0 },
                           all: [(.projects, L("Projects", "Projekty")), (.styles, L("Caption styles", "Styly titulků"))])
                }
            }.frame(height: 52)
            switch desk.tab {
            case .projects: first ? AnyView(welcome) : AnyView(shelf)
            case .styles: StylesHome()
            }
        }
        .background(Ink.back, ignoresSafeAreaEdges: [])
    }

    // MARK: The first time

    private var welcome: some View {
        GeometryReader { g in
            let w = min(1216, g.size.width - 120), card = (w - 40) / 3
            VStack(alignment: .leading, spacing: 0) {
                Spacer(minLength: 20).frame(maxHeight: g.size.height * 0.1)
                Text(L("What are we making today?", "Co dneska stříháme?")).font(.big).foregroundStyle(Ink.text)
                Text(L("Drop a video anywhere here, or pick one.", "Přetáhni video kamkoliv sem, nebo si vyber."))
                    .font(.system(size: 15)).foregroundStyle(Ink.soft).padding(.top, 8).padding(.bottom, 34)
                HStack(spacing: 20) {
                    ForEach([Start.captions, .reel, .talk]) { StartCard(start: $0, width: card) { desk.choose(for: $0) } }
                }.fixedSize(horizontal: false, vertical: true)   // all as high as the one with the longest words
                HStack(spacing: 18) {
                    Button(L("Choose files…", "Vybrat soubory…")) { desk.chooseAny() }.buttonStyle(Plain(big: true))
                    Button(L("or start with an empty project", "nebo začít s prázdným projektem")) { desk.begin(.blank, []) }
                        .buttonStyle(.plain).font(.system(size: 14)).underline().foregroundStyle(Ink.soft)
                }.padding(.top, 32)
                Spacer(minLength: 20)
                HStack {
                    Text(L("Your files stay on this Mac and are never changed.", "Tvoje soubory zůstávají na tomhle Macu a nikdy se nepřepíšou."))
                    Spacer()
                    ClaudeLine(desk: desk)
                }.font(.body13).foregroundStyle(Ink.faint).padding(.bottom, 26)
            }
            .frame(width: w, alignment: .leading).frame(maxWidth: .infinity)
        }
    }

    // MARK: With projects

    private var shelf: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(L("New project", "Nový projekt")).font(.head).foregroundStyle(Ink.text)
                    Spacer()
                    ClaudeLine(desk: desk).font(.body13)
                }.padding(.bottom, 12)
                HStack(spacing: 20) {
                    ForEach(Start.allCases) { s in SmallStart(start: s) { desk.choose(for: s) } }
                }
                Text(L("Yours", "Rozdělané")).font(.head).foregroundStyle(Ink.text).padding(.top, 34).padding(.bottom, 14)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 230, maximum: 330), spacing: 20)], alignment: .leading, spacing: 26) {
                    ForEach(desk.projects) { ProjectCard(desk: desk, p: $0) }
                }
            }
            .padding(.top, 18).padding(.bottom, 40)
            .frame(maxWidth: 1216).padding(.horizontal, 60).frame(maxWidth: .infinity)
        }
    }
}

/// Quiet, one line: a way to connect Claude, or what it is doing before there is a project.
private struct ClaudeLine: View {
    let desk: Desk
    private let link = ClaudeLink.shared
    var body: some View {
        Button { desk.settings = .claude } label: {
            HStack(spacing: 7) {
                if link.isOn { Circle().fill(link.acts.contains { $0.isRunning } ? Ink.lime : Ink.soft).frame(width: 7, height: 7) } else { Image(systemName: "sparkles") }
                Text(link.isOn ? link.work(nil).map { "Claude: " + $0.says + ($0.note.map { ", " + $0 } ?? "") } ?? L("Claude is connected", "Claude je připojený") : link.isKnown ? "Claude" : L("Claude can edit for you", "Claude umí stříhat za tebe")).lineLimit(1)
            }.foregroundStyle(Ink.soft).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}

private struct StartCard: View {
    let start: Start, width: CGFloat
    let go: (Start) -> Void
    @State private var over = false
    var body: some View {
        Button { go(start) } label: {
            VStack(alignment: .leading, spacing: 0) {
                StartArt(start: start).frame(width: width, height: 188).clipped().background(Ink.control)
                VStack(alignment: .leading, spacing: 4) {
                    Text(start.title).font(.system(size: 17, weight: .semibold)).foregroundStyle(Ink.text)
                    Text(start.note).font(.body13).foregroundStyle(Ink.soft).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }.padding(.horizontal, 18).padding(.vertical, 15)
            }
            .frame(width: width, alignment: .leading).frame(maxHeight: .infinity, alignment: .top)
            .background(Ink.panel).clipShape(RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).stroke(over ? Ink.pick : Ink.line, lineWidth: over ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }
        .accessibilityLabel(start.title)
    }
}

/// What comes out of it, drawn.
private struct StartArt: View {
    let start: Start
    private func scene(_ a: Color, _ b: Color, _ icon: String) -> some View {
        RoundedRectangle(cornerRadius: 9)
            .fill(LinearGradient(colors: [a, b], startPoint: .top, endPoint: .bottom))
            .overlay(Image(systemName: icon).font(.system(size: 26, weight: .medium)).foregroundStyle(.white.opacity(0.85)))
            .frame(width: 80, height: 142).shadow(color: .black.opacity(0.25), radius: 8, y: 5)
    }
    var body: some View {
        switch start {
        case .captions:
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 12).fill(LinearGradient(colors: [Color(red: 0.93, green: 0.68, blue: 0.47), Color(red: 0.35, green: 0.25, blue: 0.4)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "person.fill").font(.system(size: 118)).foregroundStyle(.black.opacity(0.28)).offset(y: 26)
                HStack(spacing: 5) {
                    Text(L("this", "tohle")).foregroundStyle(.white)
                    Text(L("talks", "mluví")).foregroundStyle(.black).padding(.horizontal, 5).background(RoundedRectangle(cornerRadius: 4).fill(Color(red: 0.894, green: 1, blue: 0.353)))
                }.font(.system(size: 17, weight: .heavy)).padding(.bottom, 30)
            }
            .frame(width: 132, height: 200).clipShape(RoundedRectangle(cornerRadius: 12)).offset(y: 16)
        case .reel:
            HStack(spacing: 10) {
                scene(Color(red: 0.23, green: 0.29, blue: 0.5), Color(red: 0.93, green: 0.6, blue: 0.4), "mountain.2.fill")
                scene(Color(red: 0.4, green: 0.27, blue: 0.2), Color(red: 0.62, green: 0.42, blue: 0.28), "cup.and.saucer.fill")
                scene(Color(red: 0.07, green: 0.11, blue: 0.2), Color(red: 0.2, green: 0.3, blue: 0.46), "building.2.fill")
            }
        case .talk:
            Text({
                var a = AttributedString(L("and then we said ", "no a pak jsme si řekli, "))
                var b = AttributedString(L("let's shoot it all again, because the first version", "že to celý natočíme znova, protože první verze"))
                b.backgroundColor = Color(red: 0.894, green: 1, blue: 0.353); b.foregroundColor = .black
                a.append(b)
                a.append(AttributedString(L(" was just too long and nobody finished it", " byla prostě moc dlouhá a nikdo ji nedokoukal")))
                return a
            }()).font(.system(size: 15)).lineSpacing(6).foregroundStyle(Ink.faint).padding(.horizontal, 24)
        case .blank: EmptyView()
        }
    }
}

private struct SmallStart: View {
    let start: Start
    let go: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: go) {
            HStack(spacing: 12) {
                Image(systemName: start.icon).font(.system(size: 17, weight: .medium)).foregroundStyle(Ink.pick).frame(width: 24)
                Text(start.title).font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).frame(maxWidth: .infinity).frame(height: 62)
            .background(RoundedRectangle(cornerRadius: 14).fill(Ink.panel))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(over ? Ink.pick : Ink.line, lineWidth: over ? 1.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { over = $0 }.help(start.note)
    }
}

private struct ProjectCard: View {
    let desk: Desk, p: Project
    @State private var over = false
    @State private var naming = false
    @State private var name = ""
    @FocusState private var typing: Bool

    /// What can't be read of its footage, the reason the person can do something about first.
    private var missing: (text: String, icon: String)? {
        let bad = Grants.shared.bad
        guard !bad.isEmpty, let r = Reading.groups(bad.filter { p.neededFiles.contains($0.key) }).first?.why else { return nil }
        return switch r {
        case .away: (r.why, r.icon)
        case .locked: (L("The footage has to be allowed", "Je potřeba povolit záběry"), r.icon)
        default: (L("Some footage is missing", "Chybí část záběrů"), r.icon)
        }
    }
    private var when: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: Tongue.czech ? "cs" : "en")
        f.doesRelativeDateFormatting = true
        f.dateStyle = .medium
        f.timeStyle = Calendar.current.isDateInToday(p.modified) ? .short : .none
        let t = f.string(from: p.modified)
        return Tongue.czech ? t.lowercased() : t   // (it stands after a comma)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Button { desk.open(p.id) } label: {
                ZStack {
                    Ink.panel
                    if let i = Posters.shared.images[p.id] {
                        Color.black.aspectRatio(p.canvas.aspect, contentMode: .fit).overlay { Image(nsImage: i).resizable().aspectRatio(contentMode: .fill) }.clipped()
                    } else {
                        Image(systemName: "film").font(.system(size: 28)).foregroundStyle(Ink.faint)
                    }
                    if let missing {
                        Color.black.opacity(0.6)
                        Label(missing.text, systemImage: missing.icon).font(.body13).foregroundStyle(.white).padding()
                    }
                }
                .aspectRatio(16.0 / 9, contentMode: .fit)
                .overlay(alignment: .bottomLeading) {
                    if let w = ClaudeLink.shared.work(p.id) {
                        HStack(spacing: 7) {
                            Circle().fill(Ink.lime).frame(width: 7, height: 7)
                            Text("Claude: " + w.says).font(.system(size: 12, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                        }.padding(.horizontal, 10).frame(height: 26).background(Capsule().fill(.black.opacity(0.72))).padding(10)
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).stroke(over ? Ink.pick : Ink.line, lineWidth: over ? 1.5 : 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).onHover { over = $0 }.accessibilityLabel(p.name)
            VStack(alignment: .leading, spacing: 2) {
                if naming {
                    TextField("", text: $name).textFieldStyle(.plain).font(.system(size: 14, weight: .semibold)).focused($typing)
                        .onSubmit { desk.rename(p.id, name); naming = false }
                        .onExitCommand { naming = false }
                        .onChange(of: typing) { _, on in if !on, naming { desk.rename(p.id, name); naming = false } }
                } else {
                    Text(p.name).font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(1)
                        .onTapGesture(count: 2) { rename() }
                }
                Text("\(p.duration.clock), \(when)").font(.small).foregroundStyle(Ink.soft)
            }.padding(.horizontal, 3)
        }
        .onChange(of: p.clips.isEmpty, initial: true) { Posters.shared.want(p) }
        .contextMenu {
            Button(L("Open", "Otevřít")) { desk.open(p.id) }
            Button(L("Rename", "Přejmenovat")) { rename() }
            Button(L("Duplicate", "Duplikovat")) { desk.duplicate(p) }
            Divider()
            Button(L("Delete…", "Smazat…"), role: .destructive) { desk.delete(p) }
        }
    }
    private func rename() { name = p.name; naming = true; typing = true }
}

// MARK: Questions over the home screen

/// "What shall we do with it?", after files were dropped anywhere.
struct AskCard: View {
    let desk: Desk, urls: [URL]
    @State private var picture: NSImage?
    @State private var length: Double = 0
    private var options: [(Start, String, String)] {
        [(.captions, L("Add captions", "Přidat titulky"), L("They write themselves, you just check them", "Napíšou se samy, ty je jen projdeš")),
         (.reel, L("Make a reel", "Udělat reelsko"), L("A short vertical video", "Krátké video na výšku")),
         (.talk, L("Pick clips", "Vybrat klipy"), L("From a long interview", "Když je to dlouhý rozhovor")),
         (.blank, L("Just edit", "Jen stříhat"), L("Your footage is ready, the cut is up to you", "Záběry se připraví, střih je na tobě"))]
            .filter { o in urls.count == 1 || o.0 == .reel || o.0 == .blank }
    }
    var body: some View {
        Card(width: urls.count == 1 ? 900 : 600) { desk.asked = nil } content: {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 16) {
                    if let picture { Image(nsImage: picture).resizable().aspectRatio(contentMode: .fill).frame(width: 108, height: 62).clipShape(RoundedRectangle(cornerRadius: 8)) }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(urls.count == 1 ? L("What shall we do with it?", "Co s tím uděláme?") : L("What shall we do with them?", "Co s nimi uděláme?"))
                            .font(.system(size: 22, weight: .bold)).foregroundStyle(Ink.text)
                        Text(urls.count == 1 ? urls[0].lastPathComponent + (length > 0 ? ", " + length.clock : "") : Tongue.count(urls.count, ("file", "files"), ("soubor", "soubory", "souborů")))
                            .font(.body13).foregroundStyle(Ink.soft).lineLimit(1)
                    }
                    Spacer()
                    Button { desk.asked = nil } label: { Image(systemName: "xmark") }.buttonStyle(Plain(bare: true)).keyboardShortcut(.cancelAction)
                        .accessibilityLabel(L("Cancel", "Zrušit"))
                }
                HStack(alignment: .top, spacing: 12) {
                    ForEach(options, id: \.0) { o in Answer(icon: o.0 == .blank ? "scissors" : o.0.icon, title: o.1, note: o.2) { desk.begin(o.0, urls) } }
                }
            }.padding(28)
        }
        .task {
            guard urls.count == 1 else { return }
            let a = AVURLAsset(url: urls[0])
            length = (try? await a.load(.duration).seconds) ?? 0
            let g = AVAssetImageGenerator(asset: a)
            g.appliesPreferredTrackTransform = true
            g.maximumSize = CGSize(width: 400, height: 400)
            if let i = try? await g.image(at: CMTime(seconds: min(1, length / 2), preferredTimescale: 600)).image { picture = NSImage(cgImage: i, size: .zero) }
        }
    }
}

private struct Answer: View {
    let icon: String, title: String, note: String
    let go: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: go) {
            VStack(alignment: .leading, spacing: 5) {
                Image(systemName: icon).font(.system(size: 20, weight: .medium)).foregroundStyle(Ink.pick).frame(height: 28)
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.text)
                Text(note).font(.system(size: 12.5)).foregroundStyle(Ink.soft).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .padding(17).frame(maxWidth: .infinity, alignment: .leading).frame(height: 140)
            .background(RoundedRectangle(cornerRadius: 14).fill(Ink.control))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(over ? Ink.pick : Ink.line, lineWidth: over ? 1.5 : 1))
            .contentShape(Rectangle())
        }.buttonStyle(.plain).onHover { over = $0 }.accessibilityLabel(title)
    }
}

/// "How long should it be?" for a reel.
struct ReelCard: View {
    let desk: Desk, shots: [Shot]
    @State private var length: Double? = 30
    private var film: [Shot] { shots.filter { $0.kind != .sound } }
    private var all: Double { film.reduce(0) { $0 + $1.made().duration } }
    private func each(_ t: Double) -> String { L("about \((min(t, all) / Double(max(1, film.count))).secs) each", "každý asi \((min(t, all) / Double(max(1, film.count))).secs)") }
    var body: some View {
        Card(width: 700) { desk.reel = nil } content: {
            VStack(alignment: .leading, spacing: 0) {
                Text(L("How long should it be?", "Jak dlouhé má být?")).font(.system(size: 22, weight: .bold)).foregroundStyle(Ink.text)
                Text(Tongue.count(film.count, ("shot", "shots"), ("záběr", "záběry", "záběrů")) + L(", together \(all.clock). In the order they were filmed.", ", dohromady \(all.clock). Seřadím je podle toho, kdy byly natočené."))
                    .font(.body13).foregroundStyle(Ink.soft).padding(.top, 4).padding(.bottom, 18)
                HStack(spacing: 6) {
                    ForEach(film.prefix(12)) { ShotPicture(shot: $0, at: $0.length / 2).frame(width: 48, height: 48).clipShape(RoundedRectangle(cornerRadius: 6)) }
                    if film.count > 12 { Text("+\(film.count - 12)").font(.body13).foregroundStyle(Ink.soft) }
                }.padding(.bottom, 20)
                HStack(spacing: 10) {
                    ForEach([15.0, 30, 60], id: \.self) { t in pick(t, "\(Int(t)) s", t >= all ? L("all of it", "všechno celé") : each(t)) }
                    pick(nil, L("Keep all", "Nechat celé"), L("I'll cut it myself", "zkrátím si to sám"))
                }
                HStack(spacing: 10) {
                    Spacer()
                    Button(L("Cancel", "Zrušit")) { desk.reel = nil }.buttonStyle(Plain(big: true)).keyboardShortcut(.cancelAction)
                    Button(L("Make it", "Vytvořit")) { desk.make(.reel, shots, name: nil, length: length) }.buttonStyle(Main(big: true)).keyboardShortcut(.defaultAction)
                }.padding(.top, 24)
            }.padding(28)
        }
    }
    private func pick(_ t: Double?, _ title: String, _ note: String) -> some View {
        Button { length = t } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.text)
                Text(note).font(.small).foregroundStyle(Ink.soft).lineLimit(1)
            }
            .padding(13).frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 11).fill(Ink.control))
            .overlay(RoundedRectangle(cornerRadius: 11).stroke(length == t ? Ink.pick : Ink.line, lineWidth: 1.5)).contentShape(Rectangle())
        }.buttonStyle(.plain).accessibilityLabel(title).accessibilityAddTraits(length == t ? .isSelected : [])
    }
}

/// Files coming in: how many, which one now, and a way to stop.
struct BringCard: View {
    let b: Bringing
    var body: some View {
        Card(width: 420) {
            VStack(alignment: .leading, spacing: 12) {
                Text(b.part != nil ? L("Turning it into something I can play", "Převádím to na něco, co umím přehrát") : L("Bringing the footage in", "Beru si záběry")).font(.head).foregroundStyle(Ink.text)
                Bar(part: b.part ?? (b.total > 1 ? Double(b.done) / Double(b.total) : nil))
                HStack {
                    Text(b.total > 1 ? L("\(b.done + 1) of \(b.total), \(b.note)", "\(min(b.done + 1, b.total)) z \(b.total), \(b.note)") : b.note).font(.small).foregroundStyle(Ink.soft).lineLimit(1).truncationMode(.middle)
                    Spacer()
                    if b.total > 1 { Button(L("Stop", "Zastavit")) { b.stop() }.buttonStyle(Plain()) }
                }
            }.padding(24)
        }
    }
}
