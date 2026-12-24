import SwiftUI
@testable import Bombocut

/// Claude asks for a folder: a small card at the top of the window, one click and it is in. It never covers the work.
struct FolderQuestion: View {
    private var link: ClaudeLink { .shared }

    var body: some View {
        if let a = link.asks.first {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: "folder.badge.questionmark").font(.system(size: 22)).foregroundStyle(Ink.pick)
                VStack(alignment: .leading, spacing: 3) {
                    Text(L("Claude wants to look into the folder \"\((a.folder as NSString).lastPathComponent)\"", "Claude se chce podívat do složky „\((a.folder as NSString).lastPathComponent)“"))
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(Ink.text).lineLimit(1).truncationMode(.middle)
                    if a.isPath { Text(a.place).font(.small).foregroundStyle(Ink.soft).lineLimit(1).truncationMode(.middle).help(a.folder) }
                    Text(L("It finds footage in it and saves finished videos there. It never changes the footage.", "Najde v ní záběry a hotová videa tam uloží. Záběry nikdy nezmění.")).font(.small).foregroundStyle(Ink.soft)
                }
                Button(L("No", "Ne")) { link.answer(a, false) }.buttonStyle(Plain())
                Button(L("Let in", "Pustit")) { link.answer(a, true) }.buttonStyle(Main())
            }
            .padding(.horizontal, 18).padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: 14).fill(Ink.panel).shadow(color: .black.opacity(0.35), radius: 24, y: 8))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(Ink.line, lineWidth: 1))
            .frame(maxWidth: 640)
            .padding(.top, 62)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }
}
