import AVFoundation
import UIKit

/// Everything Claude can do in BOMBOCUT over MCP. Each edit goes through the editor like a tap would, so it is
/// one undo step, saved, and shown at once.
@MainActor
enum BomboTools {
    static var all: [BomboTool] { reading + editing }

    // MARK: Looking

    static var reading: [BomboTool] {
        [
            BomboTool(name: "list_projects", title: "List projects",
                      description: "All projects in BOMBOCUT, newest first: id, name, length in seconds, number of clips, and which one is open.",
                      schema: noArgs, readOnly: true) { _ in
                guard let store = BomboLink.store else { throw ToolError("BOMBOCUT is still starting. Try again in a moment.") }
                let open = BomboLink.editor?.project.id
                let list = store.projects.sorted { $0.modified > $1.modified }.map { p -> [String: Any] in
                    ["id": p.id.uuidString, "name": p.name, "duration": round3(p.duration), "clips": p.clips.count,
                     "modified": iso(p.modified), "open": p.id == open]
                }
                return .json(["projects": list])
            },
            BomboTool(name: "get_timeline", title: "Read the timeline",
                      description: "The open project: canvas, length, playhead, the clips in order (number, timeline start and end, source file and the part of it used, speed, volume, whether it is off) and the texts, pictures, sounds and caption tracks on top.",
                      schema: noArgs, readOnly: true) { _ in
                .json(timeline(try BomboLink.requireEditor()))
            },
            BomboTool(name: "get_captions", title: "Read captions",
                      description: "The lines of a caption track with their id, start, end and text (the spoken words, as transcribed). Use the ids with edit_caption and delete_caption. Set words to true to get the time of every word too.",
                      schema: object([
                        "track": prop("integer", "Caption track number from get_timeline (default: the active one)."),
                        "words": prop("boolean", "Also list every word with its start and end."),
                      ]), readOnly: true) { args in
                let e = try BomboLink.requireEditor()
                let k = try captionTrack(e, args["track"])
                let c = e.project.captionTracks[k]
                let words = (args["words"] as? Bool) == true
                var out: [String: Any] = [
                    "track": k, "language": c.language, "off": c.isOff,
                    "cues": c.cues.map { q -> [String: Any] in
                        var d: [String: Any] = ["id": q.id.uuidString, "start": round3(q.start), "end": round3(q.end),
                                                "text": q.text]
                        if q.disabled == true { d["off"] = true }
                        if words { d["words"] = q.words.map { ["text": $0.text, "start": round3($0.start), "end": round3($0.end)] } }
                        return d
                    },
                ]
                if let job = e.captionJob { out["job"] = String(describing: job.phase) }
                return .json(out)
            },
            BomboTool(name: "get_frame", title: "Look at a frame",
                      description: "A picture of the video at a time on the timeline (default: the playhead), as the editor plays it with effects and speed. Texts and captions may be missing from the picture.",
                      schema: object(["time": prop("number", "Seconds on the timeline.")]), readOnly: true) { args in
                let e = try BomboLink.requireEditor()
                let t = try time(args["time"], e) ?? e.currentTime
                guard let item = e.player.currentItem else { throw ToolError("The video is still loading. Try again in a moment.") }
                let gen = AVAssetImageGenerator(asset: item.asset)
                gen.videoComposition = item.videoComposition
                gen.requestedTimeToleranceBefore = .zero
                gen.requestedTimeToleranceAfter = .zero
                gen.maximumSize = CGSize(width: 768, height: 768)
                guard let (cg, _) = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)),
                      let jpg = UIImage(cgImage: cg).jpegData(compressionQuality: 0.7) else {
                    throw ToolError("Could not get a picture at \(round3(t)) s.")
                }
                return .image(jpg, mime: "image/jpeg", note: "Frame at \(round3(t)) s.")
            },
        ]
    }

    // MARK: Changing

    static var editing: [BomboTool] {
        [
            BomboTool(name: "open_project", title: "Open a project",
                      description: "Opens a project in the editor (by id from list_projects). Closes the one that is open.",
                      schema: object(["id": prop("string", "Project id.")], required: ["id"]), readOnly: false) { args in
                guard let store = BomboLink.store, let open = BomboLink.openProject else {
                    throw ToolError("BOMBOCUT is still starting. Try again in a moment.")
                }
                guard let s = args["id"] as? String, let id = UUID(uuidString: s),
                      let p = store.projects.first(where: { $0.id == id }) else { throw ToolError("No project with that id.") }
                if BomboLink.editor?.project.id == id { return .text("\(p.name) is already open.") }
                open(p)
                for _ in 0..<40 {
                    if BomboLink.editor?.project.id == id { return .text("Opened \(p.name).") }
                    try? await Task.sleep(nanoseconds: 150_000_000)
                }
                throw ToolError("BOMBOCUT did not open the project (something may be covering the screen, like the Photos picker).")
            },
            BomboTool(name: "seek", title: "Move the playhead",
                      description: "Moves the playhead to a time on the timeline.",
                      schema: object(["time": prop("number", "Seconds on the timeline.")], required: ["time"]), readOnly: false) { args in
                let e = try BomboLink.requireEditor()
                guard let t = try time(args["time"], e) else { throw ToolError("time is missing.") }
                e.pause()
                e.scrub(to: t)
                return .text("Playhead at \(round3(e.currentTime)) s.")
            },
            BomboTool(name: "split", title: "Split a clip",
                      description: "Cuts the clip under a time on the timeline in two.",
                      schema: object(["time": prop("number", "Seconds on the timeline.")], required: ["time"]), readOnly: false) { args in
                let e = try BomboLink.requireEditor()
                guard let t = try time(args["time"], e) else { throw ToolError("time is missing.") }
                let before = e.project.clips.count
                e.pause()
                e.scrub(to: t)
                e.split()
                guard e.project.clips.count > before else { throw ToolError("Nothing to split there (too close to a cut, or no clip).") }
                return .text("Split at \(round3(t)) s. The project now has \(e.project.clips.count) clips.")
            },
            BomboTool(name: "remove_range", title: "Cut out a part",
                      description: "Removes everything on the main track between two times and closes the gap (for example a pause, a slip of the tongue, or a part found in the captions). Captions, texts and sounds follow the footage.",
                      schema: object(["start": prop("number", "Seconds on the timeline."),
                                      "end": prop("number", "Seconds on the timeline.")], required: ["start", "end"]),
                      readOnly: false) { args in
                let e = try BomboLink.requireEditor()
                guard let a = try time(args["start"], e), let b = try time(args["end"], e), b - a > 0.02 else {
                    throw ToolError("start and end are needed, end after start.")
                }
                let old = e.project.duration
                guard let clips = cutOut(e.project, from: a, to: b) else { throw ToolError("Nothing to remove there.") }
                e.pause()
                e.mutate { $0.clips = clips }
                e.selectedClipID = nil
                e.scrub(to: min(a, e.project.duration))
                return .text("Removed \(round3(old - e.project.duration)) s. The project is now \(round3(e.project.duration)) s long.")
            },
            BomboTool(name: "delete_clip", title: "Delete a clip",
                      description: "Deletes a clip (by its number from get_timeline) and closes the gap.",
                      schema: object(["clip": prop("integer", "Clip number.")], required: ["clip"]), readOnly: false) { args in
                let e = try BomboLink.requireEditor()
                let i = try clipIndex(e, args["clip"])
                e.selectedClipID = e.project.clips[i].id
                e.deleteSelected()
                return .text("Deleted clip \(i). \(e.project.clips.count) clips left.")
            },
            BomboTool(name: "move_clip", title: "Move a clip",
                      description: "Moves a clip to another place in the order.",
                      schema: object(["clip": prop("integer", "Clip number now."),
                                      "to": prop("integer", "Its number after the move.")], required: ["clip", "to"]),
                      readOnly: false) { args in
                let e = try BomboLink.requireEditor()
                let i = try clipIndex(e, args["clip"])
                let to = try clipIndex(e, args["to"])
                guard i != to else { return .text("It is already there.") }
                e.moveClip(from: i, to: to)
                return .text("Moved clip \(i) to \(to).")
            },
            BomboTool(name: "set_speed", title: "Set a clip's speed",
                      description: "Sets a clip's constant speed (1 = normal, 2 = twice as fast, 0.5 = slow motion). Replaces a speed curve.",
                      schema: object(["clip": prop("integer", "Clip number."),
                                      "speed": prop("number", "0.1 to 100.")], required: ["clip", "speed"]),
                      readOnly: false) { args in
                let e = try BomboLink.requireEditor()
                let i = try clipIndex(e, args["clip"])
                guard let v = number(args["speed"]), v > 0 else { throw ToolError("speed must be a number above 0.") }
                e.selectedClipID = e.project.clips[i].id
                e.setSpeed(v)
                return .text("Clip \(i) plays at \(e.project.clips[i].speed)x, \(round3(e.project.clips[i].duration)) s long.")
            },
            BomboTool(name: "set_volume", title: "Set a clip's volume",
                      description: "Sets a clip's sound volume, 0 (silent) to 1 (as recorded).",
                      schema: object(["clip": prop("integer", "Clip number."),
                                      "volume": prop("number", "0 to 1.")], required: ["clip", "volume"]),
                      readOnly: false) { args in
                let e = try BomboLink.requireEditor()
                let i = try clipIndex(e, args["clip"])
                guard let v = number(args["volume"]) else { throw ToolError("volume must be a number from 0 to 1.") }
                e.mutate { $0.clips[i].volume = min(max(v, 0), 1) }
                return .text("Clip \(i) volume \(e.project.clips[i].volume).")
            },
            BomboTool(name: "set_clip_off", title: "Turn a clip off or on",
                      description: "A clip that is off stays on the timeline but shows and plays nothing.",
                      schema: object(["clip": prop("integer", "Clip number."),
                                      "off": prop("boolean", "true = off, false = on.")], required: ["clip", "off"]),
                      readOnly: false) { args in
                let e = try BomboLink.requireEditor()
                let i = try clipIndex(e, args["clip"])
                guard let off = args["off"] as? Bool else { throw ToolError("off must be true or false.") }
                e.mutate { $0.clips[i].disabled = off ? true : nil }
                return .text("Clip \(i) is \(off ? "off" : "on").")
            },
            BomboTool(name: "edit_caption", title: "Change a caption",
                      description: "Replaces the text of one caption line (by its id from get_captions). Use \\n for a line break.",
                      schema: object(["id": prop("string", "Caption line id."),
                                      "text": prop("string", "The new text."),
                                      "track": prop("integer", "Caption track number (default: the active one).")],
                                     required: ["id", "text"]), readOnly: false) { args in
                let e = try BomboLink.requireEditor()
                let k = try captionTrack(e, args["track"])
                guard let text = args["text"] as? String, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    throw ToolError("text is empty. To remove a line, use delete_caption.")
                }
                let q = try cueIndex(e, k, args["id"])
                e.mutateLook { $0.captionTracks[k].cues[q].setText(text) }
                return .text("Changed.")
            },
            BomboTool(name: "delete_caption", title: "Delete a caption",
                      description: "Removes one caption line (by its id from get_captions). The video stays as it is.",
                      schema: object(["id": prop("string", "Caption line id."),
                                      "track": prop("integer", "Caption track number (default: the active one).")],
                                     required: ["id"]), readOnly: false) { args in
                let e = try BomboLink.requireEditor()
                let k = try captionTrack(e, args["track"])
                let q = try cueIndex(e, k, args["id"])
                e.mutateLook { $0.captionTracks[k].cues.remove(at: q) }
                return .text("Deleted.")
            },
            BomboTool(name: "add_text", title: "Add a text",
                      description: "Puts a text on the video, starting at a time on the timeline.",
                      schema: object(["text": prop("string", "The text."),
                                      "start": prop("number", "Seconds on the timeline (default: the playhead)."),
                                      "duration": prop("number", "How long it shows, in seconds.")], required: ["text"]),
                      readOnly: false) { args in
                let e = try BomboLink.requireEditor()
                guard let text = args["text"] as? String, !text.isEmpty else { throw ToolError("text is empty.") }
                guard !e.project.clips.isEmpty else { throw ToolError("The project has no clips yet.") }
                e.pause()
                if let t = try time(args["start"], e) { e.scrub(to: t) }
                let known = Set(e.project.overlays.map(\.id))
                e.addText(text)
                if let d = number(args["duration"]), d > 0,
                   let k = e.project.overlays.firstIndex(where: { !known.contains($0.id) }) {
                    let start = e.project.overlays[k].start
                    e.mutateLook { $0.overlays[k].duration = min(d, max(0.1, $0.duration - start)) }
                }
                return .text("Added the text.")
            },
            BomboTool(name: "undo", title: "Undo", description: "Undoes the last edit, like Cmd+Z.",
                      schema: noArgs, readOnly: false) { _ in
                let e = try BomboLink.requireEditor()
                guard e.canUndo else { throw ToolError("Nothing to undo.") }
                e.undo()
                return .text("Undone.")
            },
            BomboTool(name: "redo", title: "Redo", description: "Does the last undone edit again.",
                      schema: noArgs, readOnly: false) { _ in
                let e = try BomboLink.requireEditor()
                guard e.canRedo else { throw ToolError("Nothing to redo.") }
                e.redo()
                return .text("Redone.")
            },
            BomboTool(name: "show_export", title: "Show the export screen",
                      description: "Opens the export screen in the app. The user picks the settings and starts the export there.",
                      schema: noArgs, readOnly: false) { _ in
                _ = try BomboLink.requireEditor()
                guard let show = BomboLink.showExport else { throw ToolError("The editor is not ready.") }
                show()
                return .text("The export screen is open in BOMBOCUT.")
            },
        ]
    }

    // MARK: The timeline as Claude reads it

    static func timeline(_ e: EditorModel) -> [String: Any] {
        let p = e.project
        let starts = p.clipStarts
        let clips = p.clips.enumerated().map { i, c -> [String: Any] in
            var d: [String: Any] = [
                "clip": i, "id": c.id.uuidString,
                "start": round3(starts[i]), "end": round3(starts[i] + c.duration), "duration": round3(c.duration),
                "file": c.mediaFile, "source_in": round3(c.inPoint), "source_out": round3(c.outPoint),
                "volume": c.volume,
            ]
            if c.hasCurve { d["speed"] = "curve" } else if abs(c.speed - 1) > 1e-6 { d["speed"] = c.speed }
            if c.isOff { d["off"] = true }
            if c.still { d["still"] = true }
            if c.reversed != nil { d["reversed"] = true }
            var extras: [String] = []
            if c.filter != nil { extras.append("filter") }
            if !c.fxs.isEmpty { extras.append(c.fxs.count > 1 ? "effects" : "effect") }
            if c.mask != nil { extras.append("subject mask") }
            if c.key != nil { extras.append("chroma key") }
            if !c.keyframes.isEmpty { extras.append("keyframes") }
            if !c.transform.isIdentity { extras.append("moved or scaled") }
            if c.cut != nil { extras.append("transition in") }
            if c.speech != nil { extras.append("speech cleanup") }
            if c.stack != nil { extras.append("stack") }
            if !extras.isEmpty { d["has"] = extras }
            if c.id == e.selectedClipID { d["selected"] = true }
            return d
        }
        let layers = p.overlays.map { o -> [String: Any] in
            var d: [String: Any] = ["id": o.id.uuidString, "start": round3(o.start), "end": round3(o.start + o.duration)]
            switch o.kind {
            case .text(let t): d["kind"] = "text"; d["text"] = t
            case .image: d["kind"] = "picture"
            case .video: d["kind"] = "video"
            case .adjustment: d["kind"] = "adjustment"
            case .sticker: d["kind"] = "sticker"
            }
            if o.disabled == true { d["off"] = true }
            return d
        }
        let sounds = p.audio.map { a -> [String: Any] in
            ["id": a.id.uuidString, "name": a.name, "start": round3(a.start), "end": round3(a.start + a.duration),
             "volume": a.volume, "off": a.isOff]
        }
        let captions = p.captionTracks.enumerated().map { k, c -> [String: Any] in
            ["track": k, "language": c.language, "lines": c.cues.count, "active": k == p.activeCaption, "off": c.isOff]
        }
        return [
            "name": p.name, "id": p.id.uuidString, "canvas": "\(fmt(p.canvas.ratioW)):\(fmt(p.canvas.ratioH))",
            "duration": round3(p.duration), "playhead": round3(e.currentTime),
            "clips": clips, "layers": layers, "sounds": sounds, "caption_tracks": captions,
        ]
    }

    /// The clips with the part between `a` and `b` (timeline seconds) taken out; nil when nothing is in there.
    static func cutOut(_ p: Project, from a: Double, to b: Double) -> [Clip]? {
        let starts = p.clipStarts
        var out: [Clip] = []
        var changed = false
        for (i, c) in p.clips.enumerated() {
            let s = starts[i], e = s + c.duration
            guard e > a + 0.01, s < b - 0.01 else { out.append(c); continue }
            changed = true
            let srcA = c.retime.source(atLocal: max(0, a - s))
            let srcB = c.retime.source(atLocal: min(c.duration, b - s))
            if s < a {
                // keep the part before a (all of it when a is right at its end)
                if c.outPoint - srcA <= 0.05 { out.append(c); continue }
                if let (left, _) = EditorModel.clipHalves(c, at: srcA) { out.append(left) }
            }
            if e > b {
                // keep the part after b (all of it when b is right at its start)
                if srcB - c.inPoint <= 0.05 { out.append(c); continue }
                if let (_, right) = EditorModel.clipHalves(c, at: srcB) { out.append(right) }
            }
        }
        return changed ? out : nil
    }

    // MARK: Arguments

    static let noArgs: [String: Any] = ["type": "object", "properties": [String: Any]()]

    static func object(_ props: [String: [String: Any]], required: [String] = []) -> [String: Any] {
        var o: [String: Any] = ["type": "object", "properties": props]
        if !required.isEmpty { o["required"] = required }
        return o
    }

    static func prop(_ type: String, _ description: String) -> [String: Any] {
        ["type": type, "description": description]
    }

    static func number(_ v: Any?) -> Double? {
        if let d = v as? Double { return d.isFinite ? d : nil }
        if let i = v as? Int { return Double(i) }
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    static func time(_ v: Any?, _ e: EditorModel) throws -> Double? {
        guard let v else { return nil }
        guard let t = number(v) else { throw ToolError("Times are numbers of seconds.") }
        return min(max(0, t), e.project.duration)
    }

    static func clipIndex(_ e: EditorModel, _ v: Any?) throws -> Int {
        guard let d = number(v), d == d.rounded() else { throw ToolError("clip must be a clip number from get_timeline.") }
        let i = Int(d)
        guard e.project.clips.indices.contains(i) else {
            throw ToolError("There is no clip \(i). The project has \(e.project.clips.count) clips (0 to \(e.project.clips.count - 1)).")
        }
        return i
    }

    static func captionTrack(_ e: EditorModel, _ v: Any?) throws -> Int {
        guard !e.project.captionTracks.isEmpty else { throw ToolError("The project has no captions yet.") }
        guard let v else { return min(max(0, e.project.activeCaption), e.project.captionTracks.count - 1) }
        guard let d = number(v), e.project.captionTracks.indices.contains(Int(d)) else {
            throw ToolError("No caption track \(v). There are \(e.project.captionTracks.count).")
        }
        return Int(d)
    }

    static func cueIndex(_ e: EditorModel, _ k: Int, _ v: Any?) throws -> Int {
        guard let s = v as? String, let id = UUID(uuidString: s),
              let q = e.project.captionTracks[k].cues.firstIndex(where: { $0.id == id }) else {
            throw ToolError("No caption line with that id in track \(k). Read them with get_captions.")
        }
        return q
    }

    static func round3(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }

    private static func fmt(_ v: Double) -> String {
        v == v.rounded() ? String(Int(v)) : String(v)
    }

    private static func iso(_ d: Date) -> String { ISO8601DateFormatter().string(from: d) }
}
