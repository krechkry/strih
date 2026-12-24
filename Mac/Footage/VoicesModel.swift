import Combine
import CryptoKit
import Foundation

/// The models that tell voices apart: an optional download (22 MB), only on the Mac, only after the person says yes.
/// What hears turns (pyannote community-1), what a voice sounds like (WeSpeaker) and the numbers for comparing them (BUT
/// Speech@FIT), all CC BY 4.0, converted for Core ML by Fluid Inference. They are named in Settings and in docs/mac-native.md.
@MainActor
final class VoicesModel: ObservableObject {
    static let shared = VoicesModel()
    nonisolated static let size = "22 MB"
    nonisolated static let repo = "FluidInference/speaker-diarization-coreml"
    /// Pinned, so the files can't change under a half-finished download.
    nonisolated static let revision = "7eab74f3463c736418d0eb10296261ae581146c9"
    nonisolated static let parts: Set<String> = ["Segmentation.mlmodelc", "FBank.mlmodelc", "Embedding.mlmodelc", "PldaRho.mlmodelc", "plda-parameters.json"]
    /// SHA-256 of all their files one after another, by path.
    nonisolated private static let print = "b5c9b8576d13e2ca5c100ed88854bc086ad641244264df587e4231efa79ed1b4"

    nonisolated static var folder: URL { Folders.support.appendingPathComponent("VoicesModel", isDirectory: true) }
    /// Written when every file is there and checked.
    nonisolated private static var mark: URL { folder.appendingPathComponent("whole-1") }
    nonisolated static var isHere: Bool { FileManager.default.fileExists(atPath: mark.path) }

    enum State: Equatable { case missing, downloading(Double), paused(Double), failed, ready }
    @Published private(set) var state = State.missing
    private var watch: AnyCancellable?

    private init() {
        state = Self.isHere ? .ready : .missing
        let d = ModelDownload.voices
        watch = d.$phase.combineLatest(d.$fraction).receive(on: RunLoop.main).sink { [weak self] phase, f in self?.follow(phase, f) }
    }

    private func follow(_ phase: ModelDownload.Phase, _ f: Double) {
        state = switch phase {
        case .idle, .done: Self.isHere ? .ready : .missing
        case .listing, .running, .waitingForNetwork, .finishing: .downloading(f)
        case .paused: .paused(f)
        case .failed: .failed
        }
    }

    func download() {
        switch state {
        case .paused, .failed: ModelDownload.voices.resume()
        case .missing: Task { try? await ModelDownload.voices.run() }
        default: break
        }
    }

    func delete() {
        ModelDownload.voices.discard()
        try? FileManager.default.removeItem(at: Self.folder)
        state = .missing
    }

    /// The last step of the download: all of it is there and it is what was tested.
    static func finish() throws {
        guard (try? whole(folder)) == print else {
            try? FileManager.default.removeItem(at: folder)
            throw EditError("the download is damaged")
        }
        try Data().write(to: mark)
        var f = folder, v = URLResourceValues()
        v.isExcludedFromBackup = true
        try? f.setResourceValues(v)
    }

    nonisolated static func whole(_ folder: URL) throws -> String {
        let root = folder.standardizedFileURL.resolvingSymlinksInPath().path + "/"
        var files: [(name: String, url: URL)] = []
        for p in parts {
            let u = folder.appendingPathComponent(p)
            let inside = FileManager.default.enumerator(at: u, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL } ?? []
            for x in inside.isEmpty ? [u] : inside where !x.hasDirectoryPath {
                let path = x.standardizedFileURL.resolvingSymlinksInPath().path
                files.append((path.hasPrefix(root) ? String(path.dropFirst(root.count)) : path, x))
            }
        }
        var h = SHA256()
        for f in files.sorted(by: { Array($0.name.utf8).lexicographicallyPrecedes(Array($1.name.utf8)) }) { h.update(data: try Data(contentsOf: f.url)) }
        return h.finalize().map { String(format: "%02x", $0) }.joined()
    }
}

extension ModelDownload {
    static let voices = ModelDownload(spec: .voices)
}

extension DownloadSpec {
    static let voices = DownloadSpec(
        sessionID: "cz.krechler.bombocut.voices-model",
        repo: VoicesModel.repo, revision: VoicesModel.revision, root: "",
        include: { path in VoicesModel.parts.contains(String(path.split(separator: "/").first ?? "")) },
        target: VoicesModel.folder,
        staging: Folders.support.appendingPathComponent("VoicesModelDownload", isDirectory: true),
        wantedKey: "voicesDownloadWanted", pausedKey: "voicesDownloadPaused",
        finish: { try VoicesModel.finish() })
}
