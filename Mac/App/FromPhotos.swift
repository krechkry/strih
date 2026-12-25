import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
@testable import Bombocut

/// Videos and photos out of the Photos app. The system's own picker hands over only what the person picks, so the app
/// asks for no permission and sees nothing else of the library. The originals come, also from iCloud.
@MainActor @Observable
final class FromPhotos {
    static let shared = FromPhotos()
    var isOpen = false
    var picked: [PhotosPickerItem] = [] { didSet { if !picked.isEmpty { let some = picked; picked = []; take(some) } } }
    /// How many are here of how many.
    private(set) var coming: (done: Int, of: Int)?
    @ObservationIgnored private var work: Task<Void, Never>?

    /// Where they wait until the project has its own copies. What is left from the last time goes first.
    private nonisolated static let room = FileManager.default.temporaryDirectory.appendingPathComponent("From Photos", isDirectory: true)

    func open() {
        guard coming == nil else { return }
        isOpen = true
    }
    /// (a long one coming from iCloud isn't waited for)
    func stop() { work?.cancel(); coming = nil }

    private func take(_ some: [PhotosPickerItem]) {
        coming = (0, some.count)
        try? FileManager.default.removeItem(at: Self.room)
        work = Task {
            var urls: [URL] = [], missed = 0
            for (k, i) in some.enumerated() {
                coming = (k, some.count)
                let f = try? await i.loadTransferable(type: Original.self)
                guard !Task.isCancelled else { return }
                if let f { urls.append(f.url) } else { missed += 1 }
            }
            coming = nil
            let desk = Desk.shared
            if !urls.isEmpty { if let s = desk.session { s.bring(urls) } else { desk.drop(urls) } }
            if missed > 0 {
                desk.say(L("\(missed) of \(some.count) didn't come from Photos. If they are only in iCloud, the Mac has to be online.",
                           "Z Fotek nepřišlo \(missed) z \(some.count). Když jsou jen v iCloudu, musí být Mac připojený k internetu."), bad: true)
            }
        }
    }

    /// The file as it is in the library, under its own name.
    private struct Original: Transferable {
        let url: URL
        static var transferRepresentation: some TransferRepresentation {
            FileRepresentation(importedContentType: .movie) { Original(url: try FromPhotos.keep($0.file)) }
            FileRepresentation(importedContentType: .image) { Original(url: try FromPhotos.keep($0.file)) }
        }
    }
    /// (the system deletes its file as soon as it is handed over)
    nonisolated static func keep(_ u: URL) throws -> URL {
        let own = room.appendingPathComponent(UUID().uuidString, isDirectory: true), to = own.appendingPathComponent(u.lastPathComponent)
        try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: u, to: to)
        return to
    }
}

/// The picker and the card that says how far it is, over the whole window.
struct FromPhotosLayer: ViewModifier {
    @Bindable private var from = FromPhotos.shared
    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $from.isOpen, selection: $from.picked, matching: .any(of: [.videos, .images]), preferredItemEncoding: .current)
            .overlay {
                if let c = from.coming {
                    Card(width: 380) {
                        VStack(alignment: .leading, spacing: 12) {
                            Text(L("Getting it from Photos", "Beru si to z Fotek")).font(.system(size: 15, weight: .semibold)).foregroundStyle(Ink.text)
                            Bar(part: c.of > 1 ? Double(c.done) / Double(c.of) : nil)
                            HStack {
                                Text(L("\(c.done + 1) of \(c.of)", "\(c.done + 1) z \(c.of)")).font(.small.monospacedDigit()).foregroundStyle(Ink.soft)
                                Spacer()
                                Button(L("Stop", "Zastavit")) { from.stop() }.buttonStyle(Plain())
                            }
                        }.padding(24)
                    }
                }
            }
    }
}
