import SwiftUI
import UIKit

extension EditorModel {
    // MARK: Import captions (.srt)

    /// Where "Import SRT" on the captions panel's generate page puts the file: a new track when the page is making
    /// one (or there are no captions yet), otherwise in place of the active track's lines ("Generate again").
    var srtModeForGenerator: CaptionImport.Mode {
        guard project.captions != nil, !captionsNewTrack else { return .newTrack }
        return .replace(project.captionTracks.indices.contains(project.activeCaption) ? project.activeCaption : 0)
    }

    /// Opens the Files picker for an .srt (the editor owns the one picker).
    func pickSRT(_ mode: CaptionImport.Mode) {
        pause()
        requestSRTImport = mode
    }

    /// Reads the .srt and puts its lines into the captions: a new track styled like freshly generated captions, or
    /// into an existing track in its style (replacing its lines or added to them). One undo step. A file that can't
    /// be read says why and changes nothing.
    func importCaptionsSRT(_ url: URL, mode: CaptionImport.Mode) {
        pause()
        do {
            let cues = try CaptionImport.read(url)
            let fallback = project.captions?.language
                ?? UserDefaults.standard.string(forKey: "lastCaptionLanguage") ?? Prefs.languages.sorted().first ?? "en"
            let language = CaptionImport.guessLanguage(cues) ?? fallback
            let duration = project.duration
            var count = 0
            switch mode {
            case .newTrack:
                let first = project.captionTracks.isEmpty
                let fresh = first ? CaptionTemplate.builtIns[0] : Self.newTrackTemplate(project)
                var style = CaptionPrefs.forNewTrack(fresh.style, canvas: project.canvas)
                if let a = project.captions?.style, abs(a.y - style.y) < 0.12 {
                    // it would sit right on the other captions, so it goes a line above them (like a generated track)
                    style.y = max(0.08, a.y - max(0.08, a.size * Double(a.lines) * 1.35))
                }
                let caps = try CaptionImport.captions(cues, language: language, style: style, templateID: fresh.id, duration: duration)
                count = caps.cues.count
                mutateLook { p in
                    p.captionTracks.append(caps)
                    p.activeCaption = p.captionTracks.count - 1
                }
            case .replace(let k):
                guard project.captionTracks.indices.contains(k) else { return }
                let old = project.captionTracks[k]
                var caps = try CaptionImport.captions(cues, language: CaptionImport.guessLanguage(cues) ?? old.language,
                                                      style: old.style, templateID: old.templateID, duration: duration)
                caps.disabled = old.disabled
                count = caps.cues.count
                let new = caps
                mutateLook { p in
                    p.captionTracks[k] = new
                    p.activeCaption = k
                }
            case .add(let k):
                guard project.captionTracks.indices.contains(k) else { return }
                let caps = try CaptionImport.adding(cues, to: project.captionTracks[k], duration: duration)
                count = cues.count
                mutateLook { p in
                    p.captionTracks[k] = caps
                    p.activeCaption = k
                }
            }
            captionsGenerator = false
            captionsNewTrack = false
            captionsSelected = true
            UINotificationFeedbackGenerator().notificationOccurred(.success)
            showToast(String(format: loc("Imported %lld subtitle lines"), count), seconds: 2)
        } catch {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            let text = (error as? CaptionImport.Failure)?.errorDescription ?? loc("Could not read the file.")
            showToast(text, seconds: 3)
        }
    }
}

/// "Import SRT" in the caption track's tools: replace this track's lines with the file, or add the file's lines.
struct CaptionImportButton: View {
    @ObservedObject var model: EditorModel

    var body: some View {
        Menu {
            let k = model.project.activeCaption
            Button(loc("Replace the captions in this track"), systemImage: "arrow.triangle.2.circlepath") {
                model.pickSRT(.replace(k))
            }
            Button(loc("Add to this track"), systemImage: "plus") { model.pickSRT(.add(k)) }
        } label: {
            ToolLabel(icon: "doc.badge.plus", label: "Import SRT")
        }
        .hoverEffect(.highlight)
        // Mac: in the tool bar's Text & captions category (block 26), the same two entries in the Clip menu
        .toolGroup("Import SRT")
        .toolItem(ToolItem(label: "Import SRT", icon: "doc.badge.plus", children: [
            ToolItem(label: "Replace the captions in this track", icon: "arrow.triangle.2.circlepath") {
                model.pickSRT(.replace(model.project.activeCaption))
            },
            ToolItem(label: "Add to this track", icon: "plus") { model.pickSRT(.add(model.project.activeCaption)) },
        ]))
    }
}
