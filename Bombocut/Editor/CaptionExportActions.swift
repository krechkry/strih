import SwiftUI
import UIKit

/// A caption track as the Export menu lists it.
struct CaptionTrackName: Identifiable, Hashable {
    let index: Int
    let name: String
    var id: Int { index }
}

/// A short note over the picture. The id lets a newer note outlive the timer of an older one.
struct EditorToast: Equatable, Identifiable {
    var id = UUID()
    var text: String
}

extension EditorModel {
    /// Shows `text` over the picture for a moment.
    func showToast(_ text: String, seconds: Double = 1.6) {
        let t = EditorToast(text: text)
        withAnimation(.easeOut(duration: 0.2)) { toast = t }
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            guard let self, self.toast?.id == t.id else { return }
            withAnimation(.easeIn(duration: 0.25)) { self.toast = nil }
        }
    }

    // MARK: Export captions (CAP-01)

    /// Caption tracks with a name each (the language; "Čeština 2" when two tracks share one), first to last.
    var captionExportTracks: [CaptionTrackName] {
        let tracks = project.captionTracks
        return tracks.indices.map { i in
            let code = tracks[i].language
            let name = TranslateLanguage.localName(code)
            let same = tracks.indices.filter { tracks[$0].language == code }
            guard same.count > 1, let n = same.firstIndex(of: i), n > 0 else { return CaptionTrackName(index: i, name: name) }
            return CaptionTrackName(index: i, name: "\(name) \(n + 1)")
        }
    }

    /// The track to export: the one asked for, else the one being edited.
    private func exportTrack(_ index: Int?) -> (caps: Captions, name: String?)? {
        let tracks = project.captionTracks
        let i = index ?? (tracks.indices.contains(project.activeCaption) ? project.activeCaption : 0)
        guard tracks.indices.contains(i) else { return nil }
        let name = tracks.count > 1 ? captionExportTracks.first { $0.index == i }?.name : nil
        return (tracks[i], name)
    }

    /// Share file (SRT): writes "<project>.srt" and opens the share sheet (Save to Files, AirDrop, Mail…).
    func shareCaptionsSRT(track: Int? = nil) {
        pause()
        guard let pick = exportTrack(track) else { return }
        // a part set for export (In / Out): the file matches that part
        let text = CaptionExport.srt(pick.caps, duration: project.duration, part: project.exportPart)
        guard !text.isEmpty else { showToast(loc("No caption lines to export.")); return }
        do {
            let url = try CaptionExport.writeSRT(text, named: CaptionExport.fileName(project: project.name, language: pick.name))
            ShareSheet.present([url]) {
                try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
            }
        } catch {
            showToast(loc("Could not make the file."))
        }
    }

    /// Copy to clipboard: just the words as plain text (for a post or a description).
    func copyCaptionsText(track: Int? = nil) {
        guard let pick = exportTrack(track) else { return }
        let text = CaptionExport.plainText(pick.caps)
        guard !text.isEmpty else { showToast(loc("No caption lines to export.")); return }
        UIPasteboard.general.string = text
        // our own copy: the timeline's Paste button shouldn't offer it back as a text layer
        ClipboardWatch.shared.used()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        showToast(loc("Copied"))
    }
}

/// The Export button in the captions bottom bar. With one caption track it exports that one; with several, each
/// option asks which track (a submenu of languages).
struct CaptionExportButton: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        Menu {
            let tracks = model.captionExportTracks
            if tracks.count > 1 {
                Menu {
                    ForEach(tracks) { t in
                        Button(t.name) { model.shareCaptionsSRT(track: t.index) }
                    }
                } label: { Label(loc("Share file (SRT)"), systemImage: "doc.text") }
                Menu {
                    ForEach(tracks) { t in
                        Button(t.name) { model.copyCaptionsText(track: t.index) }
                    }
                } label: { Label(loc("Copy as text"), systemImage: "doc.on.doc") }
            } else {
                Button(loc("Share file (SRT)"), systemImage: "doc.text") { model.shareCaptionsSRT() }
                Button(loc("Copy as text"), systemImage: "doc.on.doc") { model.copyCaptionsText() }
            }
        } label: {
            ToolLabel(icon: "square.and.arrow.up", label: "Export")
        }
        .hoverEffect(.highlight)
        .toolGroup("Export")
        .toolItem(macItem)
    }

    /// Mac: the same menu as an entry in the Clip menu.
    private var macItem: ToolItem {
        let tracks = model.captionExportTracks
        let share = "Share file (SRT)", copy = "Copy as text"
        guard tracks.count > 1 else {
            return ToolItem(label: "Export", icon: "square.and.arrow.up", children: [
                ToolItem(label: share, icon: "doc.text") { model.shareCaptionsSRT() },
                ToolItem(label: copy, icon: "doc.on.doc") { model.copyCaptionsText() },
            ])
        }
        return ToolItem(label: "Export", icon: "square.and.arrow.up", children: [
            ToolItem(label: share, icon: "doc.text", children: tracks.map { t in
                ToolItem(label: t.name, icon: "doc.text") { model.shareCaptionsSRT(track: t.index) }
            }),
            ToolItem(label: copy, icon: "doc.on.doc", children: tracks.map { t in
                ToolItem(label: t.name, icon: "doc.on.doc") { model.copyCaptionsText(track: t.index) }
            }),
        ])
    }
}

/// The note itself: a dark capsule near the top of the picture, taps go through it.
struct EditorToastView: View {
    let toast: EditorToast

    var body: some View {
        Text(toast.text)
            .font(.pSubheadline.weight(.semibold))
            .foregroundStyle(.white)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Capsule().fill(.black.opacity(0.8)))
            .overlay(Capsule().stroke(.white.opacity(0.15), lineWidth: 1))
            .allowsHitTesting(false)
    }
}
