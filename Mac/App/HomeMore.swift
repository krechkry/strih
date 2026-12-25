import SwiftUI
@testable import Bombocut

/// How the home screen lists the projects, the same ways as on the iPhone.
enum HomeSort: String, CaseIterable {
    case modified, created, name, size
    var title: String {
        switch self {
        case .modified: L("Last changed", "Naposledy upravené")
        case .created: L("Newest", "Nejnovější")
        case .name: L("Name", "Jméno")
        case .size: L("Size of the footage", "Velikost záběrů")
        }
    }
    func sorted(_ all: [Project]) -> [Project] {
        switch self {
        case .modified: return all.sorted { $0.modified > $1.modified }
        case .created: return all.sorted { $0.created > $1.created }
        case .name: return all.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        case .size:
            let big = Dictionary(all.map { p in (p.id, p.mediaFiles.reduce(Int64(0)) { $0 + ProjectFile.size(Paths.mediaURL($1)) }) }, uniquingKeysWith: { a, _ in a })
            return all.sorted { (big[$0.id] ?? 0) > (big[$1.id] ?? 0) }
        }
    }
}

/// The row over the projects: how they are sorted, and what can be done with those that are selected.
struct ProjectsHead: View {
    let desk: Desk
    @Binding var sort: HomeSort
    @Binding var picked: Set<UUID>
    let all: [Project]
    private var some: [Project] { all.filter { picked.contains($0.id) } }
    var body: some View {
        HStack(spacing: 8) {
            Text(L("Yours", "Rozdělané")).font(.head).foregroundStyle(Ink.text)
            Spacer()
            if picked.isEmpty {
                Button { ProjectFiles.shared.choose() } label: { Label(L("Open a file…", "Otevřít soubor…"), systemImage: "doc") }.buttonStyle(Plain()).help(L("A project saved as a file (.bbc) from the iPhone, Android or another Mac", "Projekt uložený jako soubor (.bbc) z iPhonu, Androidu nebo jiného Macu"))
                Menu { ForEach(HomeSort.allCases, id: \.self) { s in Button(s.title) { sort = s } } } label: { Pull(text: sort.title) }.menuStyle(.button).buttonStyle(Plain()).fixedSize().accessibilityLabel(L("Sort by", "Řadit podle"))
            } else {
                Text(Tongue.count(some.count, ("selected", "selected"), ("vybraný", "vybrané", "vybraných"))).font(.body13).foregroundStyle(Ink.soft)
                Button { ProjectFiles.shared.save(some); picked = [] } label: { Label(some.count == 1 ? L("Save as a file…", "Uložit jako soubor…") : L("Save as files…", "Uložit jako soubory…"), systemImage: "square.and.arrow.down") }.buttonStyle(Plain())
                Button { some.forEach(desk.duplicate); picked = [] } label: { Label(L("Duplicate", "Duplikovat"), systemImage: "plus.square.on.square") }.buttonStyle(Plain())
                Button { desk.delete(some); picked = [] } label: { Label(L("Delete…", "Smazat…"), systemImage: "trash") }.buttonStyle(Plain())
                Button { picked = [] } label: { Image(systemName: "xmark") }.buttonStyle(Plain(bare: true)).accessibilityLabel(L("Select nothing", "Zrušit výběr")).keyboardShortcut(.cancelAction)
            }
        }.frame(height: 30)
    }
}

extension Desk {
    func delete(_ some: [Project]) {
        guard some.count != 1 else { return delete(some[0]) }
        guard !some.isEmpty else { return }
        let a = NSAlert()
        a.messageText = L("Delete \(some.count) projects?", "Smazat \(Tongue.count(some.count, ("", ""), ("projekt", "projekty", "projektů")))?")
        a.informativeText = some.prefix(6).map(\.name).joined(separator: ", ") + (some.count > 6 ? "…" : "") + "\n" + L("Your original files stay where they are.", "Tvoje původní soubory zůstanou, kde jsou.")
        a.addButton(withTitle: L("Delete", "Smazat")).hasDestructiveAction = true
        a.addButton(withTitle: L("Cancel", "Zrušit"))
        guard SelfDrive.asked(a) ?? (a.runModal() == .alertFirstButtonReturn) else { return }
        // (one after another: what two of them share goes with the last one)
        for p in some { remove(p) }
    }
}
