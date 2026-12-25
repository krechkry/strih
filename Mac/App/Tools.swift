import SwiftUI
@testable import Bombocut

/// The groups of the tool bar, in its order: the same ones as on the iPhone, with the same colors.
enum ToolGroup: Int, CaseIterable, Comparable {
    // `rare`: used now and then, after everything else (as on the iPhone, Krystof 2026-12-15)
    case cut, text, frame, look, sound, rare, other
    static func < (a: ToolGroup, b: ToolGroup) -> Bool { a.rawValue < b.rawValue }

    var name: String {
        switch self {
        case .cut: L("Cut", "Střih")
        case .text: L("Text & captions", "Text a titulky")
        case .frame: L("Frame", "Rámeček")
        case .look: L("Adjustments", "Úpravy")
        case .sound: L("Sound", "Zvuk")
        case .rare, .other: L("Other", "Ostatní")
        }
    }
    /// In the bar the captions have a button of their own.
    var short: String { self == .text ? loc("Text") : name }
    var icon: String {
        switch self { case .cut: "scissors"; case .text: "text.bubble"; case .frame: "crop"; case .look: "paintpalette"; case .sound: "waveform"; case .rare, .other: "ellipsis.circle" }
    }
    var tint: Color {
        switch self { case .look: Ink.groupLook; case .frame: Ink.groupFrame; case .text: Ink.groupText; case .sound: Ink.groupSound; case .cut, .rare, .other: Ink.text }
    }
}

/// One tool of the bar. Its name and icon are the iPhone's; what it sets has one place in the window, and that place
/// carries the same name and icon.
enum Tool: String, CaseIterable {
    // (written in the order they stand in, inside a group the same as on the iPhone)
    case split, merge, slip, speed, duplicate, stack, openStack, unstack
    case text, nameTag, gifs, words, style, captions
    /// (`keyframes` isn't in the bar: its diamond is next to Play, as on the iPhone)
    case crop, transform, zoom, area, track, fill, shape, keyframes
    case blend, adjust, filters, effects, mask, key, steady, blur, transition, moves, layer, back
    case soundOut, speech, audioFX, volume, silence, fades, beats, addSound, library, voice, tempo, mix
    case freeze, reverse, copyOver
    case off, trash

    /// The iPhone's English name: the catalog of the app has the Czech one.
    var english: String {
        switch self {
        case .split: "Split"
        case .merge: "Merge"
        case .slip: "Slip"
        case .stack: "Stack"
        case .openStack: "Open stack"
        case .unstack: "Unstack"
        case .layer: "Adjustment"
        case .gifs: "GIFs"
        case .blur: "Motion blur"
        case .steady: "Stabilize"
        case .silence: "Remove silence"
        case .keyframes: "Keyframes"
        case .speed: "Speed"
        case .duplicate: "Duplicate"
        case .freeze: "Freeze"
        case .reverse: "Reverse"
        case .copyOver: "Copy as overlay"
        case .text: "Text"
        case .nameTag: "Name"
        case .words: "Edit text"
        case .style: "Style"
        case .captions: "Captions"
        case .transform: "Transform"
        case .crop: "Crop"
        case .fill: "Fill"
        case .zoom: "AutoZoom"
        case .area: "Area"
        case .track: "Track"
        case .shape: "Aspect"
        case .adjust: "Adjust"
        case .filters: "Filters"
        case .effects: "Effects"
        case .transition: "Transition"
        case .moves: "In and out"
        case .key: "Chroma Key"
        case .mask: "Mask"
        case .blend: "Composite"
        case .back: "Background"
        case .volume: "Volume"
        case .speech: "Speech"
        case .audioFX: "Audio FX"
        case .fades: "Fades"
        case .beats: "Beats"
        case .soundOut: "Sound from video"
        case .addSound: "Add sound"
        case .library: "Sound library"
        case .voice: "Voiceover"
        case .tempo: "BPM"
        case .mix: "Auto Mix"
        case .off: "Disable"
        case .trash: "Delete"
        }
    }
    /// (no picture is an overlay here, every track is the same. And the purple tools are called Adjustments here, so the
    /// colors and the layer among them say what they are.)
    var name: String {
        switch self {
        case .copyOver: L("Copy above", "Kopie nad klip")
        case .moves: L("In and out", "Příchod a odchod")
        case .nameTag: L("Name tag", "Jmenovka")
        case .adjust: L("Colors", "Barvy")
        case .layer: L("Adjustment layer", "Vrstva úprav")
        default: loc(english)
        }
    }
    /// Its place in the bar. A longer name gets more, so it doesn't shrink.
    func wide(_ w: Double) -> Double { self == .copyOver || self == .layer || self == .transform && Tongue.czech ? max(w, 78) : w }

    var icon: String {
        switch self {
        case .split: "scissors"
        case .merge: "arrow.triangle.merge"
        case .slip: "arrow.left.and.line.vertical.and.arrow.right"
        case .stack: "square.stack.3d.up"
        case .openStack: "square.stack.3d.up.badge.automatic"
        case .unstack: "square.stack.3d.up.slash"
        case .layer: "slider.horizontal.3"
        case .gifs: "face.smiling"
        case .blur: "wind"
        case .steady: "gyroscope"
        case .silence: "waveform.path.badge.minus"
        case .keyframes: "diamond"
        case .speed: "speedometer"
        case .duplicate: "plus.square.on.square"
        case .freeze: "snowflake"
        case .reverse: "backward"
        case .copyOver: "square.on.square.dashed"
        case .text: "textformat"
        case .nameTag: "person.text.rectangle"
        case .words: "text.cursor"
        case .style: "paintbrush"
        case .captions: "captions.bubble"
        case .transform: "arrow.up.and.down.and.arrow.left.and.right"
        case .crop: "crop"
        case .fill: "arrow.up.left.and.arrow.down.right"
        case .zoom: "plus.magnifyingglass"
        case .area: "rectangle.dashed"
        case .track: "scope"
        case .shape: "aspectratio"
        case .adjust: "slider.horizontal.3"
        case .filters: "camera.filters"
        case .effects: "wand.and.rays"
        case .transition: "arrow.left.and.right.square"
        case .moves: "arrow.right.to.line.compact"
        case .key: "person.and.background.dotted"
        case .mask: "person.crop.rectangle"
        case .blend: "square.on.square.intersection.dashed"
        case .back: "square.fill.on.square"
        case .volume: "speaker.wave.2"
        case .speech: "person.wave.2"
        case .audioFX: "waveform.path.ecg"
        case .fades: "waveform.path"
        case .beats, .tempo: "metronome"
        case .soundOut: "waveform.badge.plus"
        case .addSound, .mix: "music.note"
        case .library: "folder"
        case .voice: "mic"
        case .off: "eye.slash"
        case .trash: "trash"
        }
    }

    var group: ToolGroup {
        switch self {
        case .split, .merge, .slip, .speed, .duplicate, .stack, .openStack, .unstack: .cut
        case .freeze, .reverse, .copyOver: .rare
        case .text, .nameTag, .gifs, .words, .style, .captions: .text
        case .transform, .crop, .fill, .zoom, .area, .track, .shape, .keyframes: .frame
        case .adjust, .filters, .effects, .transition, .moves, .key, .mask, .steady, .blur, .blend, .layer, .back: .look
        case .volume, .speech, .audioFX, .silence, .fades, .beats, .soundOut, .addSound, .library, .voice, .tempo, .mix: .sound
        case .off, .trash: .other
        }
    }

    /// What it does, for the mouse that waits over it.
    @MainActor var help: String { [note, keyAct?.keyName ?? Command.tool(self).strokes.first?.name].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "  ") }
    /// The command of the window that does the same, or brings its panel.
    var act: Act? { switch self { case .split: .split; case .slip: .slip; case .duplicate: .duplicate; case .stack: .stack; case .unstack: .unstack; case .text: .text; case .off: .off; case .trash: .delete; default: nil } }
    /// One of the filters, in the name of a step.
    static var oneFilter: String { L("Filter", "Filtr") }
    private var keyAct: Act? { switch self { case .captions: .tabCaptions; case .filters, .effects, .transition: .tabEffects; case .gifs: .tabShots; case .library: .tabMusic; default: act } }
    var note: String {
        switch self {
        case .split: L("Cuts at the playhead", "Rozdělí na playheadu")
        case .merge: L("With the line before it", "S titulkem před ním")
        case .slip: L("Drag inside a clip: it stays where it is and what plays in it moves", "Táhni uvnitř klipu, klip zůstane a posune se, co v něm hraje")
        case .stack: L("Selected things hold together and act as one clip", "Vybrané věci drží pohromadě a chovají se jako jeden klip")
        case .openStack: L("Change what is in it one by one, Esc closes it", "Upravovat po jednom, co je uvnitř. Esc ji zavře")
        case .unstack: L("What is in it stands by itself again", "Co je uvnitř, bude zase samo za sebe")
        case .layer: L("Colors, filters and effects over more clips at once", "Barvy, filtry a efekty přes víc klipů najednou")
        case .gifs: L("Arrows, circles and the green guy in the picture", "Šipky, kroužky a zelenej týpek do obrazu")
        case .steady: L("Takes the shake of the camera out", "Odstraní třes kamery")
        case .blur: L("A soft trail behind what moves", "Měkká stopa za tím, co se hýbe")
        case .audioFX: L("Echo, reverb, a phone, a robot, Autotune and other effects on the sound", "Echo, dozvuk, telefon, robot, Autotune a další efekty na zvuk")
        case .silence: L("Finds the pauses and cuts them out at once", "Najde pauzy a vystřihne je najednou")
        case .keyframes: L("Size, place, colors and crop that change over time", "Velikost, místo, barvy a ořez, které se v čase mění")
        case .speed: L("Slower or faster", "Zpomalit nebo zrychlit")
        case .duplicate: L("The same once more, right after it", "To samé ještě jednou, hned za tím")
        case .freeze: L("The picture at the playhead stops for two seconds", "Obraz na playheadu se na dvě vteřiny zastaví")
        case .reverse: L("The clip plays from its end to its start, without sound", "Klip hraje od konce k začátku, bez zvuku")
        case .copyOver: L("The same shot once more on a track above, without sound", "Ten samý záběr ještě jednou o stopu výš, bez zvuku")
        case .text: L("A text in the picture, at the playhead", "Text do obrazu, na playhead")
        case .nameTag: L("Somebody's name and who they are, over the picture", "Kdo to mluví: jméno a pod ním funkce, přes obraz")
        case .words: L("Rewrite what it says", "Přepsat, co v něm stojí")
        case .style: L("Font, colors, outline, movement", "Písmo, barvy, obrys, pohyb")
        case .captions: L("Captions from what is said", "Titulky z toho, co kdo říká")
        case .transform: L("Size, place and rotation", "Velikost, místo a natočení")
        case .crop: L("Only a part of the picture", "Jen část obrazu")
        case .fill: L("Fill the frame, or show the whole shot", "Vyplnit celý obraz, nebo ukázat celý záběr")
        case .zoom: L("A slow move closer", "Pomalé přiblížení")
        case .area: L("Only a part of the picture changes", "Mění se jen část obrazu")
        case .track: L("Follows somebody or something, or sticks to it", "Sleduje člověka nebo věc, nebo se jí drží")
        case .shape: L("Vertical, horizontal or square", "Na výšku, na šířku nebo čtverec")
        case .adjust: L("Light and colors", "Světlo a barvy")
        case .filters: L("Ready filters and LUTs", "Hotové filtry a LUTy")
        case .effects: L("Effects over the shot", "Efekty na záběr")
        case .transition: L("Between two clips", "Mezi dvěma klipy")
        case .moves: L("How it comes into the picture and how it leaves", "Jak přijde do obrazu a jak z něj odejde")
        case .key: L("A green or blue screen goes away", "Zelené nebo modré pozadí zmizí")
        case .mask: L("A person apart from the background", "Člověk zvlášť, pozadí zvlášť")
        case .blend: L("Opacity, and how it mixes with what is under it", "Krytí a jak se smíchá s tím, co je pod ním")
        case .back: L("The color where no picture is", "Barva tam, kde není obraz")
        case .volume: L("How loud", "Jak nahlas")
        case .speech: L("Clean the voice of noise", "Vyčistit hlas od šumu")
        case .fades: L("The sound comes in and goes out slowly", "Zvuk pomalu začne a pomalu skončí")
        case .beats: L("Marks on the beat that cuts snap to", "Značky v rytmu, na které se chytají střihy")
        case .soundOut: L("The sound as a thing of its own on a sound track", "Zvuk zvlášť na zvukové stopě")
        case .addSound: L("Music or a sound from this Mac", "Hudba nebo zvuk z tohohle Macu")
        case .library: L("Free music and sounds", "Hudba a zvuky zadarmo")
        case .tempo: L("A grid of beats and bars that cuts, texts and sounds catch at", "Mřížka dob a taktů, na kterou se chytají střihy, texty a zvuky")
        case .voice: L("Speak into the microphone while the video plays", "Namluvit hlas do mikrofonu, zatímco video hraje")
        case .mix: L("Voices equally loud, music quieter under them", "Hlasy stejně nahlas, hudba pod nimi tišeji")
        case .off: L("Stays on the timeline, but isn't seen or heard", "Zůstane na timeline, ale není vidět ani slyšet")
        case .trash: L("Out of the video. The footage stays on the left.", "Pryč z videa. Záběr zůstane vlevo.")
        }
    }
    /// Other words people look for it by.
    var words: String {
        switch self {
        case .split: "cut blade razor strih strihnout rozstrihnout nuz"
        case .slip: "slide shift content part posunout posun obsah uvnitr zaberu"
        case .stack: "group compound nest together skupina seskupit spojit dohromady stack"
        case .openStack: "group edit inside skupina otevrit upravit uvnitr stack"
        case .unstack: "ungroup separate skupina zrusit rozdelit rozpustit stack"
        case .layer: "adjustment layer upravy vrstva barvy pres vsechno grade"
        case .gifs: "sticker stickers meme emoji arrow circle samolepka samolepky nalepka sipka kruh krouzek mem"
        case .speed: "slow motion slowmo slowmotion fast timelapse curve ramp zpomalit zrychlit zpomaleni krivka"
        case .duplicate: "copy repeat kopie zkopirovat znovu"
        case .freeze: "hold still stop frame stopka zastavit obraz fotka"
        case .reverse: "backwards rewind zpet obratit"
        case .copyOver: "overlay layer prekryti vrstva"
        case .text: "title caption napis nadpis popisek pismo"
        case .nameTag: "lower third jmeno prijmeni funkce titul popisek name caption kdo to je"
        case .words: "napis prepsat"
        case .style: "font color outline pismo barva obrys animace"
        case .captions: "subtitles transcribe srt prepis rec"
        case .transform: "size position scale rotate mirror flip zoom velikost zvetsit zmensit pozice posunout natocit otocit zrcadlit 3d tilt perspective naklonit perspektiva hloubka stretch roztahnout pivot anchor kotva bod otaceni anamorphic desqueeze"
        case .crop: "trim cut orez oriznuti vyrez"
        case .fill: "fit cover cele okraje"
        case .zoom: "ken burns zoom priblizeni priblizit pohyb"
        case .area: "power window vignette shape part oblast cast vyrez okno maska"
        case .track: "tracking tracker follow pin stick subject object point sledovani sledovat drzet prilepit pripnout objekt bod clovek"
        case .shape: "aspect ratio format vertical square canvas platno na vysku na sirku reels"
        case .adjust: "color grading correction light barvy barva svetlo expozice jas korekce curves krivky krivka hsl hue odstin wheels barva po barve save filter"
        case .filters: "lut look preset"
        case .effects: "fx vhs favorites oblibene sada poradi order stack"
        case .transition: "dissolve fade prolnuti prolinacka"
        case .moves: "animation animace fade in out slide pop nastup prichod odchod prolnuti vyjet black cerna"
        case .key: "green screen greenscreen zelene platno pozadi klic klicovani"
        case .mask: "background remove person cutout pozadi clovek vyriznout osoba matte alpha pruhledne ulozit vyrez"
        case .steady: "stabilization stabilizer stabilizace stabilizovat shake shaky smooth gimbal tripod warp tres trese roztresene stativ gyro gyroskop gyroscope steadyshot"
        case .blur: "shutter rozmazani rozmazat pohyb zaverka"
        case .blend: "opacity transparent transparency alpha kryti pruhlednost pruhledny pruhledne blend mode screen multiply rezim prolnuti michani"
        case .back: "color canvas platno barva"
        case .volume: "loud quiet mute gain level zvuk nahlas tise ztlumit"
        case .speech: "noise denoise voice clean sum hlas vycistit"
        case .audioFX: "autotune echo reverb pitch vocoder robot phone telefon megafon komar ozvena dozvuk vyska hlasu efekt na hlas"
        case .silence: "pauses jump cut pauzy mezery ticho"
        case .fades: "fade in out nabeh ztrata doznit"
        case .beats: "rhythm tempo rytmus doby"
        case .soundOut: "detach separate audio odpojit oddelit"
        case .addSound: "music audio import hudba pisnicka mp3"
        case .library: "free music songs hudba pisnicky zdarma"
        case .tempo: "tempo beat grid rhythm metronome rytmus doby takt mrizka"
        case .voice: "record recording microphone mic narration komentar nahravat nahrat mikrofon namluvit dabing"
        case .mix: "ducking loudness hlasitost vyrovnat"
        case .trash: "remove trash kos odstranit pryc vymazat"
        default: ""
        }
    }
}

/// A tool whose place in the window lights up now.
struct Aim: Equatable { var tool: Tool; var n: Int }

extension EnvironmentValues { @Entry var aim: Aim? = nil }

extension Session {
    /// `mixed`: texts together with something else, or more of them: what they share can be changed.
    /// `stack`: only whole closed Stacks.
    enum Kind { case clips, layers, text, mixed, words, sounds, stack, none }
    /// What is selected decides which tools there are.
    var kind: Kind {
        if !p.stacks.isEmpty, case let n = pickedStacks.count, n > 0 { return n == picked.count ? .stack : .mixed }
        if p.overlays.contains(where: { picked.contains($0.id) && $0.isText }) {
            // (almost always one thing is selected, the rest is looked at only when it isn't)
            return picked.count > 1 && pickedClips.count + pickedLayers.filter { !$0.kind.isVideo }.count + p.audio.filter({ picked.contains($0.id) }).count > 1 ? .mixed : .text
        }
        if !pickedClips.isEmpty { return .clips }
        if p.overlays.contains(where: { picked.contains($0.id) }) { return .layers }
        if p.audio.contains(where: { picked.contains($0.id) }) { return .sounds }
        if p.captionTracks.contains(where: { $0.cues.contains { picked.contains($0.id) } }) { return .words }
        return .none
    }
    /// The selected clips, on any track.
    var pickedClips: [Clip] { picked.isEmpty ? [] : p.footage.map(\.clip).filter { picked.contains($0.id) } }
    private var chosenCut: Project.Joint? { pickedCut.flatMap { id in p.joints.first { $0.id == id } } }
    var pickedLayers: [Overlay] { p.overlays.filter { picked.contains($0.id) } }
    /// More kinds of things are selected: "5 things", and what they are. nil: all of them are one kind.
    var pickedWords: (title: String, note: String)? {
        guard picked.count > 1 else { return nil }
        let whole = pickedStacks.count
        let texts = pickedLayers.filter(\.isText).count, pictures = p.clips.filter { picked.contains($0.id) && !$0.isGap }.count + pickedLayers.count - texts, sounds = p.audio.filter { picked.contains($0.id) }.count
        var all: [String] = []
        if pictures > 0 { all.append(Tongue.count(pictures, ("clip", "clips"), ("klip", "klipy", "klipů"))) }
        if whole > 0 { all.append(Tongue.count(whole, ("Stack", "Stacks"), ("skupina", "skupiny", "skupin"))) }
        if texts > 0 { all.append(Tongue.count(texts, ("text", "texts"), ("text", "texty", "textů"))) }
        if sounds > 0 { all.append(Tongue.count(sounds, ("sound", "sounds"), ("zvuk", "zvuky", "zvuků"))) }
        if all.count == 1 { return texts > 0 || whole > 0 ? (all[0], "") : nil }
        return (Tongue.count(pictures + whole + texts + sounds, ("thing", "things"), ("věc", "věci", "věcí")), all.joined(separator: ", "))
    }

    /// Only what really does something with what is selected.
    var tools: [Tool] {
        var more: [Tool] = []
        if picked.count > 1, pickedCut == nil, whyNoStack == nil { more.append(.stack) }
        if kind != .stack, stackAround != nil { more.append(.openStack) }
        guard !more.isEmpty, case let some = ownTools, let k = some.firstIndex(of: .duplicate) else { return ownTools }
        var all = some
        all.insert(contentsOf: more, at: k + 1)
        return all
    }
    /// A whole Stack: what goes over all of it, as on the iPhone.
    func stackTools(_ some: [ClipStack]) -> [Tool] {
        let own = Set(some.flatMap(\.clipIDs)), clips = p.clips.filter { own.contains($0.id) && !$0.isGap }, moves = clips.contains { !$0.still }
        let off = clips.contains { abs(($0.aspect ?? p.canvas.aspect) - p.canvas.aspect) > 0.02 }, opens: [Tool] = some.count == 1 ? [.openStack, .unstack] : [.unstack]
        guard !clips.isEmpty else { return [.split, .duplicate] + opens + [.text, .captions, .crop, .transform, .zoom, .blend, .adjust, .filters, .effects, .mask, .key, .off, .trash] }
        let look: [Tool] = [.text, .captions, .crop, .transform, .zoom] + (off ? [.fill] : []) + (moves && some.count == 1 ? [.track] : [])
        let light: [Tool] = [.blend, .adjust, .filters, .effects, .mask, .key] + (moves ? [.steady] : []) + [.blur, .transition, .moves]
        return [.split, .speed, .duplicate] + opens + look + light + (moves ? [.soundOut, .speech, .audioFX, .volume, .fades, .freeze] : []) + [.off, .trash]
    }
    private var ownTools: [Tool] {
        switch kind {
        case .stack: return stackTools(pickedStacks)
        case .clips: return clipTools(pickedClips)
        case .layers:
            if picksLayer { return [.split, .duplicate, .text, .captions, .area] + (canFollow ? [.track] : []) + [.blend, .adjust, .filters, .effects, .moves, .off, .trash] }
            if picksDrawn { return [.split, .duplicate, .text, .captions, .transform, .zoom] + (canFollow ? [.track] : []) + [.blend, .adjust, .effects, .moves, .off, .trash] }
            let moves = pickedLayers.contains { $0.kind.isVideo }
            return [.split, .duplicate, .text, .captions, .crop, .transform, .zoom] + (canFollow ? [.track] : []) + [.fill, .blend, .adjust, .filters, .effects, .moves, .mask, .key] + (moves ? [.audioFX, .volume] : []) + [.off, .trash]
        case .text: return [.split, .duplicate, .words, .style, .captions, .transform] + (canFollow ? [.track] : []) + [.blend, .adjust, .effects, .moves, .off, .trash]
        case .mixed: return [.split, .duplicate, .text, .captions, .transform, .blend] + (pages.contains(.sound) ? [.volume] : []) + [.off, .trash]
        case .words: return [.split, .merge, .text, .words, .style, .captions, .off, .trash]
        case .sounds: return [.split] + (slipping || p.audio.contains { picked.contains($0.id) && $0.canSlip } ? [.slip] : []) + [.speed, .duplicate, .text, .captions, .speech, .audioFX, .volume, .fades, .beats, .reverse, .off, .trash]
        // (a cut: what can be done with it)
        case .none where pickedCut != nil: return [.split, .text, .captions, .transition] + (chosenCut?.cut == nil ? [] : [.trash])
        case .none: return [.split, .text, .nameTag, .gifs, .captions, .filters, .effects, .transition, .layer, .back, .addSound, .library, .voice, .tempo] + (talking.isEmpty || p.rig != nil ? [] : [.silence]) + [.mix] + (part == nil ? [] : [.trash])
        }
    }
    func clipTools(_ some: [Clip]) -> [Tool] {
        let moves = some.contains { !$0.still }
        // (the shot has another shape than the video)
        let off = some.contains { abs(($0.aspect ?? p.canvas.aspect) - p.canvas.aspect) > 0.02 }
        return [.split] + (slipping || some.contains(where: \.canSlip) ? [.slip] : []) + (moves && some.contains { $0.gifLoop == nil } ? [.speed] : []) + [.duplicate, .text, .captions, .crop, .transform, .zoom] + (some.count == 1 && moves && some[0].gifLoop == nil ? [.track] : []) + (off ? [.fill] : [])
            + [.blend, .adjust, .filters, .effects, .mask, .key] + (some.contains { !$0.still && $0.gifLoop == nil } ? [.steady] : []) + (moves ? [.blur] : []) + [.transition, .moves]
            + (some.contains { !$0.still && $0.gifLoop == nil } ? [.soundOut, .speech, .audioFX, .volume, .silence, .fades] : []) + (moves && some.contains { $0.gifLoop == nil } ? [.freeze, .reverse] : []) + [.copyOver, .off, .trash]
    }

    /// `some`: the clips it would be used on.
    func can(_ t: Tool, _ some: [Clip]? = nil) -> Bool {
        let n = p.footage.count, clips = some ?? pickedClips
        return switch t {
        case .addSound, .library, .shape, .back, .gifs: true
        case .captions, .text, .nameTag: n > 0 || !p.audio.isEmpty || !p.overlays.isEmpty
        case .transition: !p.joints.isEmpty
        case .stack: whyNoStack == nil
        case .soundOut where kind == .stack: stackedClips.contains { !$0.still && $0.volume > 0.001 && !$0.hasCurve && $0.reversed == nil }
        case .soundOut: clips.contains { $0.volume > 0.001 && !$0.hasCurve && $0.reversed == nil }
        case .reverse: kind == .sounds || clips.contains(where: \.canTurn)
        case .layer: n > 0
        case .merge: picked.count == 1 && captions?.previous(before: picked.first!) != nil
        case .mix: n > 1 || !p.audio.isEmpty
        case .voice: p.duration > 0.3
        default: n > 0 || !p.overlays.isEmpty || !p.audio.isEmpty
        }
    }

    /// It changes something on what is selected right now.
    func isOn(_ t: Tool) -> Bool {
        let looks = p.looks(picked, at: keyTime), sounds = p.audio.filter { picked.contains($0.id) }
        return switch t {
        case .slip: slipping
        case .speed: pickedClips.contains(where: \.isSpeedChanged) || pickedStacks.contains { abs($0.speed - 1) > 0.001 } || sounds.contains { abs($0.speed - 1) > 0.001 }
        case .reverse: pickedClips.contains { $0.reversed != nil } || sounds.contains { $0.reverse != nil }
        case .transform: looks.contains { l in l.transform != usual(l.id) || l.crop.map { $0.flipX || $0.flipY } == true }
        case .zoom: looks.contains { $0.autoZoom != nil }
        case .moves: looks.contains { !$0.anim.isNone }
        case .area: pickedLayers.contains { $0.isAdjustment && $0.area != nil }
        case .track: isFollowing
        case .steady: steeredPicks.contains { $0.stabilization != nil || $0.holds && added[$0.id]?.contains(.steady) == true }
        case .adjust: looks.contains { l in (Self.light + Self.film).contains { !l.effects.isPlain($0) } || l.effects.hasCurves || l.effects.hasHSL }
        case .filters: looks.contains { $0.filter != nil }
        case .effects: looks.contains { !$0.fxs.isEmpty }
        case .transition: pickedClips.contains { $0.cut != nil } || chosenCut?.cut != nil
        case .crop: looks.contains { $0.crop?.keepsAll == false }
        case .key: looks.contains { $0.key != nil }
        case .mask: looks.contains { $0.mask != nil }
        case .blur: pickedClips.contains { $0.motionBlurOn } || pickedStacks.contains(where: \.motionBlurOn)
        case .blend: looks.contains { $0.opacity < 0.999 || $0.blend ?? .normal != .normal } || pickedLayers.contains(where: \.behindSubject)
        case .back: p.background != nil
        case .speech: looks.contains { $0.speech?.cleans == true } || sounds.contains { $0.speech?.cleans == true }
        case .audioFX: looks.contains { $0.speech?.autotune != nil || $0.audioFX?.known.isEmpty == false } || sounds.contains { $0.speech?.autotune != nil || $0.audioFX?.known.isEmpty == false }
        case .volume: looks.contains { abs($0.volume - 1) > 0.001 } || sounds.contains { abs($0.volume - 1) > 0.001 }
        case .fades: pickedStacks.contains { $0.fadeIn + $0.fadeOut > 0.001 } || pickedClips.contains { $0.fades.in + $0.fades.out > 0.001 } || sounds.contains { $0.fades.in + $0.fades.out > 0.001 }
        case .beats: sounds.contains { $0.beatsOn == true }
        case .mix: p.autoMix != nil
        case .tempo: p.tempo?.on == true
        case .off: isPickedOff
        default: false
        }
    }
    /// Where a picture is when nobody has moved it. (A drawn GIF comes smaller.)
    func usual(_ id: UUID) -> ClipTransform { var t = ClipTransform(); if let o = p.overlays.first(where: { $0.id == id }) { t.scale = o.usualScale }; return t }
    static let light: [LookParam] = [.exposure, .contrast, .saturation, .temperature, .tint, .highlights, .shadows], film: [LookParam] = [.clarity, .texture, .bloom, .halation, .vignette, .aberration, .grain]

    /// Everything selected is switched off.
    var isPickedOff: Bool {
        guard !picked.isEmpty else { return false }
        let picked = p.inside(picked), cues = p.captionTracks.flatMap(\.cues).filter { picked.contains($0.id) }
        return p.clips.allSatisfy { !picked.contains($0.id) || $0.isOff } && p.overlays.allSatisfy { !picked.contains($0.id) || $0.isOff } && p.audio.allSatisfy { !picked.contains($0.id) || $0.isOff } && cues.allSatisfy { $0.disabled == true }
    }

    /// Tools that change how the selected thing looks: the playhead comes to it, so the change is seen.
    private static let seen: Set<Tool> = [.words, .style, .crop, .transform, .zoom, .area, .track, .fill, .adjust, .filters, .effects, .mask, .key, .steady, .blur, .blend, .speed]
    func use(_ t: Tool) {
        guard can(t) else { return }
        if Self.seen.contains(t) { show(picked) }
        switch t {
        case .split: split()
        case .merge: if let id = picked.first, let to = joinLine(id) { picked = [to] }
        case .slip: slipping.toggle()
        case .duplicate: duplicate()
        case .stack: stackUp()
        case .unstack: unstack()
        case .openStack: if let x = pickedStack { open(stack: x.id, at: stage.time) } else if let x = stackAround { close(stack: x.id) }
        case .soundOut where kind == .stack: splitStackSound()
        case .freeze: freeze()
        case .reverse: if kind == .sounds { turnSounds(picked) } else { reverse() }
        case .copyOver: copyOver()
        case .text: addText(); textPage = .text
        case .nameTag: addName()
        case .layer: addLayer()
        case .soundOut: for c in pickedClips where c.volume > 0.001 && !c.hasCurve && c.reversed == nil { splitSound(c.id) }
        case .addSound: chooseSound()
        case .off: toggleOff()
        case .trash: removePicked()
        case .crop: point(t); if picked.count == 1, let id = picked.first { start(.crop(id)) }
        case .steady:
            // (the first press starts it, there is nothing to set before)
            if !has(t) { let ids = Set(steeredPicks.map(\.id)); for id in ids { added[id, default: []].insert(t) }; measureShake(ids) }
            point(t)
        case .area: if !isOn(.area) { setArea(.rect) }; point(t)
        case .track: if isFollowing { point(t) } else { startFollow() }
        case .words:
            if kind == .words, let id = picked.first { tab = .captions; picked = [id]; write(id) } else { point(t) }
        case .captions: tab = .captions; point(t)
        case .style: if kind == .words { let was = picked; tab = .captions; picked = was }; point(t)
        case .library: tab = .music; point(t)
        case .filters: open(0, t)
        case .transition: open(1, t)
        case .effects: open(2, t)
        case .gifs: openGifs()
        case .shape: shaping = true
        case .back, .mix: openWhole(t)
        case .tempo: openWhole(t)
        case .voice: if opened == .voice, Voice.shared.isOpen { Voice.shared.toggle() } else { openWhole(t) }
        case .silence where kind == .none: openWhole(t)
        case .zoom, .moves, .key, .mask, .blur, .speech, .audioFX, .fades, .beats, .silence: add(t); point(t)
        default: point(t)
        }
    }
    func open(_ part: Int, _ t: Tool) {
        UserDefaults.standard.set(part, forKey: "macEffects")
        tab = .effects
        point(t)
    }
    /// The place where the tool is set comes into view and lights up for a moment.
    func point(_ t: Tool) {
        if t != .captions, t != .style { brought = [] }
        turn(to: t == .moves && kind == .text ? .text : .of(t))
        let n = (aim?.n ?? 0) + 1
        aim = Aim(tool: t, n: n)
        Task { try? await Task.sleep(for: .milliseconds(1200)); if aim?.n == n { aim = nil } }
    }
}

// MARK: - The bar

/// Between the picture and the timeline: cutting tool by tool, every other group a button whose tools open under it (over
/// the timeline, so Play and what is set on the right stay in sight), under the mouse or on a click. What belongs to the timeline itself (snapping, gaps, zoom) sits quietly at its sides.
struct ToolBar: View {
    static let high = 60.0
    /// The timeline's own things at the left (its settings come first, before snapping) and at the right.
    static let left = 246.0, right = 154.0
    let s: Session
    @State private var way = ToolWay()
    @State private var looks = false

    var body: some View {
        let tools = s.tools
        ZStack {
            HStack(spacing: 2) {
                Button { looks.toggle() } label: { Image(systemName: "slider.horizontal.3").font(.system(size: 14)).foregroundStyle(looks ? Ink.pick : Ink.soft).frame(width: 32, height: 48).contentShape(Rectangle()) }
                    .buttonStyle(Plain(bare: true)).accessibilityLabel(L("How the timeline looks", "Nastavení timeline")).help(L("How the timeline looks: thumbnails, heights of the tracks", "Nastavení timeline: náhledy, výška stop"))
                    .popover(isPresented: $looks, arrowEdge: .bottom) { TrackLookPanel(s: s) }
                TimeSwitch(name: Act.snap.title, on: s.snapping, note: L("Things snap to cuts and to the playhead", "Věci se přichytávají ke střihům a k playheadu") + "  " + Act.snap.keyName, icon: Magnet().stroke(style: StrokeStyle(lineWidth: 1.7, lineCap: .butt)).frame(width: 12, height: 12)) { s.snapping.toggle() }
                TimeSwitch(name: Act.close.title, on: s.closeGaps, note: L("Close gaps: what you delete or shorten leaves no gap, the rest of its track moves up. Music stays. Off: gaps stay, \(Act.deleteClose.keyName) closes one.", "Zavírat mezery: co smažeš nebo zkrátíš, po tom nezůstane mezera, zbytek stopy se dosune. Hudba stojí. Vypnuté: mezery zůstávají, zavře je ⇧⌫."), icon: Image(systemName: "arrow.right.and.line.vertical.and.arrow.left").font(.system(size: 12, weight: .medium))) { s.closeGaps.toggle() }
                Spacer()
                Slide(value: Binding { s.zoom.level } set: { s.zoom.level = $0 }, range: 0...1).frame(width: 84).accessibilityLabel(L("Zoom", "Přiblížení"))
                Button(L("Fit", "Celé")) { s.zoom.fit() }.buttonStyle(Plain(bare: true)).help(Act.fit.hint())
            }.padding(.horizontal, 12)
            ViewThatFits(in: .horizontal) {
                row(tools, ToolButton.wide)
                row(tools, 58)
                row(tools, ToolButton.wide, folded: [.rare])
                row(tools, 58, folded: [.rare])
                row(tools, ToolButton.wide, folded: [.cut, .rare])
                row(tools, 58, folded: [.cut, .rare])
                row(tools, 52, folded: [.cut, .rare])
            }.padding(.leading, Self.left).padding(.trailing, Self.right)
        }
        .frame(height: Self.high)
        .overlay(alignment: .bottom) { Rectangle().fill(Ink.line).frame(height: 1) }
        .overlayPreferenceValue(ToolSpots.self) { spots in
            GeometryReader { g in
                if let open = way.open, let a = spots[open] {
                    let all = way.tools, wide = all.reduce(12) { $0 + $1.wide(ToolButton.wide) + 2 }, at = Double(g[a].midX)
                    ToolPanel(s: s, group: open, tools: all, way: way).frame(width: wide)
                        .offset(x: min(max(8, at - wide / 2), Double(g.size.width) - wide - 8), y: Self.high - 4)
                }
            }
        }
        .onChange(of: s.picked) { way.open = nil }
        .zIndex(6)
    }

    /// The tools behind the button of a group. Captions always stand beside it. `tight`: splitting and the speed stay at
    /// hand, the rest of cutting is with the other things.
    private static func folded(_ tools: [Tool], _ g: ToolGroup, tight: Bool = false) -> [Tool] {
        tools.filter { t in
            let away = tight && [.slip, .duplicate, .off].contains(t)
            return t != .captions && (away ? g == .rare : t.group == g)
        }
    }

    private func row(_ tools: [Tool], _ wide: Double, folded: Set<ToolGroup> = []) -> some View {
        let tight = folded.contains(.cut), groups = ToolGroup.allCases.filter { g in !Self.folded(tools, g, tight: tight).isEmpty || g == .text && tools.contains(.captions) }
        return HStack(spacing: 2) {
            ForEach(groups, id: \.self) { g in
                let all = Self.folded(tools, g, tight: tight), open = all.count == 1 || [.cut, .other].contains(g) || all.contains(.gifs) || g == .rare && !folded.contains(g)
                if [.rare, .other].contains(g), g != groups.first, g == .rare || !groups.contains(.rare) || folded.contains(.rare) { line }
                if open { ForEach(all, id: \.self) { t in button(t, wide) } } else { GroupButton(s: s, group: g, tools: all, way: way) }
                if g == .text, tools.contains(.captions) { button(.captions, wide) }
                if g == .cut, groups.count > 1 { line }
            }
        }.fixedSize()
    }
    private func button(_ t: Tool, _ wide: Double) -> some View {
        let tint = t.group.tint != Ink.text
        return ToolButton(s: s, tool: t, wide: tint && t.group != .text ? wide + 16 : wide, alone: tint) { s.use(t) }
    }
    private var line: some View { Rectangle().fill(Ink.line).frame(width: 1, height: 30).padding(.horizontal, 6) }
}

private struct ToolSpots: PreferenceKey {
    static let defaultValue: [ToolGroup: Anchor<CGRect>] = [:]
    static func reduce(value: inout [ToolGroup: Anchor<CGRect>], nextValue: () -> [ToolGroup: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}

/// Which group is open: a moment after the mouse comes over it (passing by opens nothing), right away on a click or when
/// another one is open. Closed a moment after the mouse left both the button and its panel.
@MainActor @Observable
private final class ToolWay {
    var open: ToolGroup? { didSet { if open != oldValue { since = Date() } } }
    /// What is in the open one: the bar as it stands now decides.
    var tools: [Tool] { open.flatMap { inside[$0] } ?? [] }
    var inside: [ToolGroup: [Tool]] = [:]
    @ObservationIgnored private var since = Date.distantPast
    @ObservationIgnored private var at: String?
    @ObservationIgnored private var wait: Task<Void, Never>?

    func hover(_ g: ToolGroup, _ on: Bool, panel: Bool = false) {
        let name = "\(g)\(panel)"
        if on {
            if at == name { return }
            at = name
            wait?.cancel()
            if panel || open == g { return }
            if open != nil { open = g } else { later(0.25) { $0.open = g } }
        } else if at == name {
            at = nil
            wait?.cancel()
            later(0.35) { $0.open = nil }
        }
    }
    func click(_ g: ToolGroup) {
        wait?.cancel()
        // the mouse has just opened it, the click that comes with it doesn't shut it
        if open == g, Date().timeIntervalSince(since) > 0.6 { open = nil } else { open = g }
    }
    private func later(_ s: Double, _ go: @escaping (ToolWay) -> Void) {
        wait = Task { try? await Task.sleep(for: .seconds(s)); if !Task.isCancelled { go(self) } }
    }
}

/// A switch of the timeline, written out: the icon alone said too little about something that changes how everything
/// behaves. The small switch and the color tell from afar whether it is on.
private struct TimeSwitch<Icon: View>: View {
    let name: String, on: Bool, note: String, icon: Icon, go: () -> Void
    @State private var over = false
    var body: some View {
        Button(action: go) {
            VStack(spacing: 3) {
                HStack(spacing: 6) {
                    icon.foregroundStyle(on ? Ink.pick : Ink.faint).frame(width: 15)
                    Knob(on: on).scaleEffect(0.78).frame(width: 24, height: 14)
                }.frame(height: 19)
                Text(name).font(.system(size: 10.5, weight: .medium)).lineLimit(1).foregroundStyle(on ? Ink.text : Ink.soft)
            }
            .padding(.top, ToolButton.top).padding(.horizontal, 6).frame(minWidth: 70).frame(height: ToolBar.high, alignment: .top)
            .background(alignment: .top) { RoundedRectangle(cornerRadius: 9).fill(over ? Ink.control : on ? Ink.pick.opacity(0.08) : .clear).frame(height: 48).padding(.top, 5) }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).mouseOver { over = $0 }.help(note).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The icon and the name under it.
private struct ToolFace: View {
    let icon: AnyView, name: String, tint: Color
    var body: some View {
        VStack(spacing: 3) {
            icon.frame(height: 19)
            Text(name).font(.system(size: 10.5, weight: .medium)).multilineTextAlignment(.center).lineLimit(2).lineSpacing(-1).minimumScaleFactor(0.9)
        }.foregroundStyle(tint)
    }
}

struct ToolButton: View {
    static let wide = 66.0
    /// Icons and names of the whole bar are on one line.
    static let top = 10.0
    let s: Session, tool: Tool
    var wide = Self.wide
    /// The only one of its group: it has the group's color under it, as the groups have.
    var alone = false
    let go: () -> Void
    @State private var over = false
    var body: some View {
        let on = s.isOn(tool), can = s.can(tool), back = tool == .off && on, cuts = tool == .trash && s.kind == .none && s.pickedCut == nil && s.part != nil
        let name = back ? loc("Enable") : tool == .openStack && s.kind != .stack ? loc("Close stack") : cuts ? L("Delete part", "Smazat úsek") : tool.name, tint = tool == .trash ? Ink.red : tool.group.tint
        Button(action: go) {
            ToolFace(icon: AnyView(ToolIcon(tool: tool, back: back)), name: name, tint: on ? Ink.pick : Ink.text)
                .overlay { if !on, tint != Ink.text { ToolFace(icon: AnyView(ToolIcon(tool: tool).foregroundStyle(tint)), name: name, tint: .clear) } }
                .padding(.top, Self.top).frame(width: tool.wide(wide), height: ToolBar.high, alignment: .top)
                .background(alignment: .top) { RoundedRectangle(cornerRadius: 9).fill(over && can ? alone ? tint.opacity(0.22) : Ink.control : alone ? tint.opacity(0.09) : .clear).frame(height: 48).padding(.top, 5) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!can).opacity(can ? 1 : 0.35).mouseOver { over = $0 }
        .help(cuts ? L("The marked part goes out of the video.", "Označený úsek vystřihne z videa.") + "  " + Act.delete.keyName : tool.help).accessibilityLabel(name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// The icon of a tool, also beside the name of its place on the right.
struct ToolIcon: View {
    let tool: Tool
    var size = 16.0, back = false
    var body: some View {
        Image(systemName: back ? "eye" : tool.icon).font(.system(size: size, weight: .medium)).overlay {
            // (these the iPhone draws by itself)
            switch tool {
            case .layer: HStack(spacing: size * 1.05) { Image(systemName: "chevron.left"); Image(systemName: "chevron.right") }.font(.system(size: size * 0.5, weight: .bold))
            case .addSound: Image(systemName: "plus").font(.system(size: size * 0.5, weight: .heavy)).offset(x: size * 0.62, y: -size * 0.4)
            case .mix: Image(systemName: "sparkles").font(.system(size: size * 0.55, weight: .bold)).offset(x: size * 0.65, y: -size * 0.35)
            case .library: Image(systemName: "music.note").font(.system(size: size * 0.45, weight: .bold)).offset(y: size * 0.08)
            default: EmptyView()
            }
        }
    }
}

private struct GroupButton: View {
    let s: Session, group: ToolGroup, tools: [Tool]
    let way: ToolWay
    var body: some View {
        let open = way.open == group, on = tools.contains { s.isOn($0) }
        Button { way.click(group) } label: {
            VStack(spacing: 3) {
                Image(systemName: group.icon).font(.system(size: 16, weight: .medium)).frame(height: 19).foregroundStyle(on ? Ink.pick : group.tint)
                HStack(spacing: 4) {
                    Text(group.short).font(.system(size: 10.5, weight: .medium)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold)).foregroundStyle(Ink.faint).rotationEffect(.degrees(open ? 180 : 0))
                }.foregroundStyle(on ? Ink.pick : Ink.text)
            }
            .padding(.top, ToolButton.top).padding(.horizontal, 12).frame(minWidth: 66).frame(height: ToolBar.high, alignment: .top)
            .background(alignment: .top) { RoundedRectangle(cornerRadius: 9).fill(group.tint.opacity(open ? 0.22 : 0.09)).frame(height: 48).padding(.top, 5) }.contentShape(Rectangle())
        }
        .buttonStyle(.plain).padding(.horizontal, 1)
        .mouseOver { way.hover(group, $0) }
        .onAppear { way.inside[group] = tools }.onChange(of: tools) { _, t in way.inside[group] = t }
        .anchorPreference(key: ToolSpots.self, value: .bounds) { [group: $0] }
        .accessibilityLabel(group.short).accessibilityAddTraits(open ? .isSelected : [])
    }
}

private struct ToolPanel: View {
    static let high = 64.0
    let s: Session, group: ToolGroup, tools: [Tool]
    let way: ToolWay
    var body: some View {
        HStack(spacing: 2) { ForEach(tools, id: \.self) { t in ToolButton(s: s, tool: t) { way.open = nil; s.use(t) } } }
            .frame(maxWidth: .infinity).frame(height: Self.high)
            .background(RoundedRectangle(cornerRadius: 12).fill(Ink.panel).shadow(color: .black.opacity(0.35), radius: 14, y: 5))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(group.tint.opacity(0.7)))
            // (the gap between the panel and its button belongs to it)
            .padding(.top, 8).contentShape(Rectangle()).padding(.top, -8)
            .mouseOver { way.hover(group, $0, panel: true) }
            .onTop("tools")
            .transition(.opacity)
    }
}

/// The sign of snapping. (SF Symbols have no magnet.)
private struct Magnet: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let w = r.width / 2 - 1
        p.move(to: CGPoint(x: r.midX - w, y: r.minY))
        p.addLine(to: CGPoint(x: r.midX - w, y: r.maxY - w))
        p.addArc(center: CGPoint(x: r.midX, y: r.maxY - w), radius: w, startAngle: .degrees(180), endAngle: .degrees(0), clockwise: true)
        p.addLine(to: CGPoint(x: r.midX + w, y: r.minY))
        p.move(to: CGPoint(x: r.midX - w - 2, y: r.minY + 3.4)); p.addLine(to: CGPoint(x: r.midX - w + 2, y: r.minY + 3.4))
        p.move(to: CGPoint(x: r.midX + w - 2, y: r.minY + 3.4)); p.addLine(to: CGPoint(x: r.midX + w + 2, y: r.minY + 3.4))
        return p
    }
}

// MARK: - Its place in the window

private struct Lit: ViewModifier {
    let tools: Set<Tool>, round: Double
    @Environment(\.aim) private var aim
    @State private var glow = 0.0
    func body(content: Content) -> some View {
        content
            .overlay { RoundedRectangle(cornerRadius: round).fill(Ink.pick.opacity(0.16 * glow)).stroke(Ink.pick.opacity(0.9 * glow), lineWidth: 1.5).allowsHitTesting(false) }
            .onChange(of: aim, initial: true) { _, a in
                guard let a, tools.contains(a.tool) else { return }
                glow = 1
                withAnimation(.easeOut(duration: 0.9).delay(0.25)) { glow = 0 }
            }
    }
}
extension View {
    /// The place of a tool: it comes into view and lights up when the tool is pressed in the bar.
    func place(_ t: Tool, round: Double = 7) -> some View { modifier(Lit(tools: [t], round: round)).id(t) }
    /// A whole panel that is the place of these tools.
    func lit(_ t: Set<Tool>) -> some View { modifier(Lit(tools: t, round: 0)) }
}

/// A group of the bar as a menu of the app: all its tools in their order. What can't be used now is grey, a tool for a
/// clip takes the one under the playhead when nothing is selected.
@MainActor
final class ToolMenu: NSObject, NSMenuDelegate {
    private static var all: [ToolMenu] = []
    private let group: ToolGroup, more: () -> [NSMenuItem]
    private init(_ g: ToolGroup, _ more: @escaping () -> [NSMenuItem]) { group = g; self.more = more }

    /// `more`: what comes under the tools.
    static func menu(_ g: ToolGroup, _ title: String, more: @escaping () -> [NSMenuItem] = { [] }) -> NSMenu {
        let d = ToolMenu(g, more), m = NSMenu(title: title)
        all.append(d)
        m.delegate = d
        d.menuNeedsUpdate(m)
        return m
    }
    static func forget() { all = [] }

    func menuNeedsUpdate(_ m: NSMenu) {
        let s: Session? = if case .edit(let s) = Desk.shared.place { s } else { nil }
        m.removeAllItems()
        for t in Tool.allCases where (t.group == group || group == .cut && t.group == .rare) && t != .keyframes && (t != .merge || s?.kind == .words) {
            let i: NSMenuItem
            if t == .freeze { m.addItem(.separator()) }
            if let a = t.act { i = Menus.act(a, title: t.name) } else {
                let c = ClosureItem(t.name) { s?.useAnywhere(t) }
                c.can = { s?.why(t) == nil && s != nil }
                c.on = { s?.isOn(t) == true }
                Menus.key(Command.tool(t).strokes.first, c)
                i = c
            }
            i.image = NSImage(systemSymbolName: t.icon, accessibilityDescription: nil)
            m.addItem(i)
        }
        more().forEach(m.addItem)
        // and what is too small for the bar
        var under: [String: NSMenu] = [:]
        for x in s?.extras ?? [] where x.group == group {
            let i = ClosureItem(x.short ?? x.title, x.go), why = x.why, on = x.isOn
            i.can = { why == nil }
            i.on = { on }
            i.toolTip = why
            if let n = x.under, let sub = under[n] { sub.addItem(i); continue }
            if x.apart { m.addItem(.separator()) }
            guard let n = x.under else { m.addItem(i); continue }
            let top = NSMenuItem(title: n, action: nil, keyEquivalent: ""), sub = NSMenu(title: n)
            sub.addItem(i)
            top.submenu = sub
            under[n] = sub
            m.addItem(top)
        }
    }
}
