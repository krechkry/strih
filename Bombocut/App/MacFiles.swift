import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// Mac and iPad: files dragged into the window from the Finder (or the Files app), and saving a file anywhere.
/// iPhone: none of it shows.
enum FileDrop {
    /// What can be dropped: videos, pictures, sound, projects and old camera files (subtitles come as a file address).
    static var types: [UTType] { [.movie, .image, .audio, .bombocutProject] + LegacyVideo.pickerTypes }

    /// The dropped files, in the order they were dragged.
    static func urls(from providers: [NSItemProvider]) async -> [URL] {
        var out: [URL] = []
        for p in providers {
            if let u = await url(from: p) { out.append(u) }
        }
        return await MainActor.run { FolderFiles.expand(out) }
    }

    private static func url(from p: NSItemProvider) async -> URL? {
        // the file's own address first (the Finder offers it for every file, and the system lets the app read it).
        // 1.4.1 02: asked for its type, old camera files (.avi, .mts, .mkv) came as a full copy the system made
        // first, under a made-up name: a card of big files took minutes before anything showed
        if p.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            let u: URL? = await withCheckedContinuation { c in
                _ = p.loadObject(ofClass: URL.self) { url, _ in
                    c.resume(returning: url.flatMap { $0.isFileURL ? $0 : nil })
                }
            }
            if let u, FileManager.default.isReadableFile(atPath: u.path) { return u }
        }
        let known = p.registeredTypeIdentifiers.compactMap { UTType($0) }
        if let t = known.first(where: { k in types.contains { k.conforms(to: $0) } }) {
            return await inPlace(p, t)
        }
        return nil
    }

    /// The file itself where it lies, or (when the system only lends a copy that goes away) a copy of our own.
    private static func inPlace(_ p: NSItemProvider, _ t: UTType) async -> URL? {
        await withCheckedContinuation { c in
            _ = p.loadInPlaceFileRepresentation(forTypeIdentifier: t.identifier) { url, isInPlace, _ in
                guard let url else { c.resume(returning: nil); return }
                if isInPlace { c.resume(returning: url); return }
                let dir = FileManager.default.temporaryDirectory
                    .appendingPathComponent("Dropped", isDirectory: true)
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
                // the system's copy has a made-up name: the file's own name where it is known
                let ext = url.pathExtension
                let name = p.suggestedName.map { ($0 as NSString).pathExtension.lowercased() == ext.lowercased() ? $0 : $0 + "." + ext }
                    ?? url.lastPathComponent
                let dest = dir.appendingPathComponent(name)
                do {
                    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    try FileManager.default.copyItem(at: url, to: dest)
                    c.resume(returning: dest)
                } catch {
                    c.resume(returning: nil)
                }
            }
        }
    }

    /// Subtitle files (.srt) go into the captions.
    static func isSubtitles(_ url: URL) -> Bool { url.pathExtension.lowercased() == "srt" }

    /// Sound files (music, a voice recording) go to the sound rows, not the clips.
    static func isSound(_ url: URL) -> Bool {
        guard let t = UTType(filenameExtension: url.pathExtension) else { return false }
        return t.conforms(to: .audio) && !t.conforms(to: .movie)
    }
}

extension View {
    /// Mac and iPad: files dropped on this view (from the Finder or Files). A frame and `hint` show while
    /// something is dragged over it. No effect on iPhone.
    func fileDrop(_ hint: String, perform: @escaping ([URL]) -> Void) -> some View {
        modifier(FileDropModifier(hint: hint, perform: perform))
    }
}

/// A folder picked or dropped: the videos, pictures and sounds in it, in the order the Finder lists them by name.
@MainActor
enum FolderFiles {
    /// The most files one import takes from folders.
    static let most = 2000
    /// Folders the system lent us, kept open until the next import (their files are read one by one).
    private static var open: [URL] = []

    static func expand(_ urls: [URL]) -> [URL] {
        guard urls.contains(where: isFolder) else { return urls }
        for u in open { u.stopAccessingSecurityScopedResource() }
        open = []
        var out: [URL] = []
        for u in urls {
            guard isFolder(u) else { out.append(u); continue }
            if u.startAccessingSecurityScopedResource() { open.append(u) }
            out += media(in: u)
        }
        return Array(out.prefix(most))
    }

    static func isFolder(_ u: URL) -> Bool {
        let v = try? u.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
        return v?.isDirectory == true && v?.isPackage != true
    }

    private static func media(in folder: URL) -> [URL] {
        let types = [UTType.movie, .image, .audio] + LegacyVideo.pickerTypes
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.isRegularFileKey],
                                                 options: [.skipsHiddenFiles, .skipsPackageDescendants])
        var out: [URL] = []
        while let u = all?.nextObject() as? URL, out.count < most {
            guard let t = UTType(filenameExtension: u.pathExtension), types.contains(where: { t.conforms(to: $0) }),
                  (try? u.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true else { continue }
            out.append(u)
        }
        return out.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }
}

private struct FileDropModifier: ViewModifier {
    let hint: String
    let perform: ([URL]) -> Void
    @State private var over = false

    func body(content: Content) -> some View {
        if Device.pad {
            content
                .onDrop(of: FileDrop.types + [.fileURL], isTargeted: $over) { providers in
                    Task {
                        let urls = await FileDrop.urls(from: providers)
                        await MainActor.run { if !urls.isEmpty { perform(urls) } }
                    }
                    return true
                }
                .overlay {
                    if over {
                        RoundedRectangle(cornerRadius: 18)
                            .strokeBorder(Theme.accent, style: StrokeStyle(lineWidth: 3, dash: [10, 6]))
                            .background(Theme.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 18))
                            .overlay {
                                Label(loc(hint), systemImage: "plus.circle.fill")
                                    .font(.pHeadline.weight(.bold))
                                    .foregroundStyle(.black)
                                    .padding(.horizontal, 18).frame(height: 44)
                                    .background(Theme.accent, in: Capsule())
                            }
                            .padding(8)
                            .allowsHitTesting(false)
                    }
                }
        } else {
            content
        }
    }
}

/// Mac and iPad: saves a copy of a file into a folder the user picks (the system's Save window).
@MainActor
enum SaveAs {
    static var available: Bool { Device.pad }

    static func present(_ url: URL) {
        let picker = UIDocumentPickerViewController(forExporting: [url], asCopy: true)
        top()?.present(picker, animated: true)
    }

    /// The view controller on top (an open sheet, if any), which presents the Save window.
    private static func top() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        var vc = scene?.keyWindow?.rootViewController ?? scene?.windows.first?.rootViewController
        while let next = vc?.presentedViewController, !next.isBeingDismissed { vc = next }
        return vc
    }
}
