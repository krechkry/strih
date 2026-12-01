import Combine
import Foundation

/// One step of a guide: what to point at and what to tell the user. The Helper only shows, it never taps.
struct HelperStep {
    /// The control to outline (an id from `.helperAnchor`). nil: no pointing, just the card.
    var anchor: String?
    /// English key, translated when shown.
    var text: String
    var icon = "lightbulb"
    /// The step is done by itself once this shows up (the user did it), so the guide moves on.
    /// A step whose `until` is already on screen is skipped.
    var until: String? = nil
    /// Said instead when the anchor isn't on this screen.
    var missing: String? = nil
    /// Goes into the text's %@ (an English UI name, translated too), for steps made from the knowledge.
    var arg: String? = nil
    /// Controls whose tap does this step (nil: the anchor itself, when it's a button, see `HelperAnchor.taps`).
    /// An empty list: a step to look at, done with Next.
    var taps: [String]? = nil
    /// Going back one step when this shows up again for a while (the user cancelled what the step before
    /// started, e.g. closed the Photos picker without picking).
    var redo: String? = nil
    /// The Helper opens this screen itself a moment after the step begins (Settings, Export, a panel), so the
    /// user lands where the next step happens. It only opens screens, it never changes the video.
    var go: HelperGo? = nil
    /// Skipped quietly when its control isn't on this screen (a tour: no projects yet, no project list).
    var optional = false
    /// What the user does with their finger (the ball acts it out). nil: a tap when the step is done on its
    /// control, nothing on steps that only show (`hint`).
    var gesture: HelperGesture? = nil

    /// What tapping does this step.
    var tapTargets: [String] {
        if let taps { return taps }
        guard let anchor, HelperAnchor.taps(anchor) else { return [] }
        return [anchor]
    }

    /// The user does this step (a tap, or something that shows up), so there is no Next: the Helper moves on
    /// by itself. Steps that only show something keep Next.
    var waits: Bool { until != nil || !tapTargets.isEmpty }

    /// The text as shown, in the app's language.
    var display: String {
        guard let arg else { return loc(text) }
        return String(format: loc(text), loc(arg))
    }
}

/// A ready-made walk through one task. Texts are English keys (`loc` translates them).
struct HelperGuide: Identifiable {
    let id: String
    let title: String
    let icon: String
    /// Extra words people might search with, in English and Czech (matched without accents).
    var keywords = ""
    let steps: [HelperStep]
    /// The card has Skip (the tour that opens by itself the first time).
    var skippable = false
}

/// A screen the Helper may open by itself when a guide needs it. Never an edit: only what tapping the same
/// button would open (`HelperRouter` hands it to the home screen or the editor).
enum HelperGo: Equatable {
    /// Back to the home screen from the editor (the arrow at the top left).
    case home
    case settings
    case storage
    case export
    /// An editor panel ("fx", the raw value of `EditorSheet`), opened like its tool in the bottom bar does.
    /// Only while that tool is there (the right thing is selected).
    case panel(String, tool: String)

    /// Opened from the home screen (else from the editor).
    var fromHome: Bool { self == .settings || self == .storage }
}

/// Carries a screen the Helper wants opened to the view that can open it (home: Settings, Storage; the
/// editor: Export, panels, back home). Not kept: a view that comes later never gets an old request.
@MainActor
final class HelperRouter {
    static let shared = HelperRouter()
    let requests = PassthroughSubject<HelperGo, Never>()

    func go(_ g: HelperGo) { requests.send(g) }
}

/// Anchor ids used by the guides. The views mark themselves with these (`.helperAnchor`).
/// Tools in the editor's bottom bar mark themselves as "tool." + their English label.
enum HelperAnchor {
    static let homeNew = "home.new"
    static let homePhotos = "home.photos"
    static let homeFiles = "home.files"
    static let homeSettings = "home.settings"
    static let homeHelp = "home.help"
    static let homeProjects = "home.projects"
    static let homeStorage = "home.storage"
    /// Clips are coming in (the import screen): the Helper steps aside.
    static let homeBusy = "home.busy"
    static let editorBack = "editor.back"
    static let editorExport = "editor.export"
    static let editorHelp = "editor.help"
    static let editorPreview = "editor.preview"
    static let editorPlay = "editor.play"
    static let editorUndo = "editor.undo"
    static let editorFullscreen = "editor.fullscreen"
    static let editorTimeline = "editor.timeline"
    static let editorAdd = "editor.add"
    static let editorTools = "editor.tools"
    /// The clips themselves (the main strip), the caption lanes, the row of texts and pictures, the sound row.
    static let editorClips = "editor.clips"
    static let editorCaptions = "editor.captions"
    static let editorLayers = "editor.layers"
    static let editorSounds = "editor.sounds"
    /// An open editor panel (it covers the tools and the timeline) and its check that closes it.
    static let editorPanel = "editor.panel"
    static let editorPanelDone = "editor.panel.done"
    /// Inside screens that open over the app: Settings, Storage, Export.
    static let settingsMode = "settings.mode"
    static let settingsLanguage = "settings.language"
    static let settingsDone = "settings.done"
    static let storageTotal = "storage.total"
    static let exportStart = "export.start"

    static func tool(_ label: String) -> String { "tool." + label }

    /// Buttons: tapping one is what its step asks for. The rest (the video, the timeline) are only looked at
    /// or used with gestures.
    static func taps(_ id: String) -> Bool {
        id.hasPrefix("tool.") || [homePhotos, homeFiles, homeSettings, homeStorage, editorExport, editorPlay, editorBack,
                                  settingsDone, exportStart].contains(id)
    }

    /// Lives on a screen that opens over the app (Settings, Storage, Export), not on home or in the editor.
    static func onSheet(_ id: String) -> Bool {
        ["settings.", "storage.", "export."].contains { id.hasPrefix($0) }
    }
}

extension HelperStep {
    /// First step of every editor guide: skipped when a project is already open.
    static let openProject = HelperStep(anchor: HelperAnchor.homeProjects,
                                        text: "Open one of your projects: tap it in the list.",
                                        icon: "film.stack", until: HelperAnchor.editorTimeline,
                                        missing: "No project yet? Start one with Photos or Files, then ask me again.")

    /// Select a clip; done once the clip tools show up (Filters is only there for a selected clip).
    static let selectClip = HelperStep(anchor: HelperAnchor.editorClips,
                                       text: "Tap a clip on the timeline to select it.",
                                       icon: "hand.tap", until: HelperAnchor.tool("Filters"))

    /// Getting to one of the editor's bottom bars ("clip", "layer"...); `until` is the tool only that bar has
    /// (from the knowledge, checked against the app in CI).
    static func select(_ context: String, until: String?) -> HelperStep? {
        let text: String
        let anchor: String
        var missing: String? = nil
        switch context {
        case "none": return .selectNothing
        case "clip": return .selectClip
        case "layer":
            text = "Tap a text, picture or video above your clips to select it."
            anchor = HelperAnchor.editorLayers
            missing = "No text, picture or video yet. Add one with the + left of your clips."
        case "captions":
            text = "Tap the captions on the timeline to select them."
            anchor = HelperAnchor.editorCaptions
            missing = "No captions yet. Make them first with Captions."
        case "sound":
            text = "Tap a sound or song on the timeline to select it."
            anchor = HelperAnchor.editorSounds
            missing = "No sound or song yet. Add one with the + left of your clips."
        case "stack":
            text = "Tap a Stack on the timeline to select it."
            anchor = HelperAnchor.editorClips
        case "adjustment":
            text = "Tap an adjustment layer on the timeline to select it."
            anchor = HelperAnchor.editorLayers
            missing = "No adjustment layer yet. Add one with Adjustment, with nothing selected."
        default: return nil
        }
        return HelperStep(anchor: anchor, text: text, icon: "hand.tap", until: until, missing: missing)
    }

    /// Nothing selected; done once the main tools are back (Text is only there with nothing selected).
    static let selectNothing = HelperStep(anchor: HelperAnchor.editorTimeline,
                                          text: "Tap an empty spot on the timeline, so nothing is selected.",
                                          icon: "hand.tap", until: HelperAnchor.tool("Text"))
}

enum HelperGuides {
    static let all: [HelperGuide] = [
        HelperGuide(id: "tour", title: "Quick tour of the editor", icon: "sparkles",
                    keywords: "start begin basics overview editor prohlidka zaklady editor zacatek jak zacit",
                    steps: [
                        .openProject,
                        HelperStep(anchor: HelperAnchor.editorPreview, text: "This is your video. Everything you change shows here right away.", icon: "play.rectangle"),
                        HelperStep(anchor: HelperAnchor.editorPlay, text: "Play and pause. Try it: tap Play.", icon: "play.fill"),
                        HelperStep(anchor: HelperAnchor.editorClips, text: "Your clips, one after another. Swipe to move through the video.", icon: "film", gesture: .swipe),
                        HelperStep(anchor: HelperAnchor.editorTimeline, text: "Pinch with two fingers to zoom the timeline in and out.", icon: "arrow.up.left.and.arrow.down.right", gesture: .pinch),
                        HelperStep(anchor: HelperAnchor.editorAdd, text: "Right next to your clips you add more: clips, texts, pictures and music.", icon: "plus"),
                        HelperStep(anchor: HelperAnchor.editorTools, text: "Tools. Select a clip and they change to tools for that clip.", icon: "slider.horizontal.3"),
                        HelperStep(anchor: HelperAnchor.editorUndo, text: "Made a mistake? Undo and Redo.", icon: "arrow.uturn.backward"),
                        HelperStep(anchor: HelperAnchor.editorExport, text: "When you're happy, Export saves the video to Photos.", icon: "square.and.arrow.up", taps: []),
                        HelperStep(anchor: HelperAnchor.editorHelp, text: "Need me again? I'm right here.", icon: "questionmark"),
                    ]),
        HelperGuide(id: "welcome", title: "Quick tour of the home screen", icon: "hand.wave",
                    keywords: "home screen tour welcome hello first domovska obrazovka prohlidka uvod ahoj vitej poprve",
                    steps: [
                        HelperStep(anchor: HelperAnchor.homeHelp, text: "Hi, I'm the Helper! Let me show you around, it takes a few seconds.", icon: "hand.wave", taps: []),
                        HelperStep(anchor: HelperAnchor.homeNew, text: "Every video starts here: pick your clips from Photos, or from Files.", icon: "plus.rectangle.on.rectangle", taps: []),
                        HelperStep(anchor: HelperAnchor.homeProjects, text: "Your projects. Tap one to keep editing, hold it to rename, share or delete it.", icon: "film.stack", taps: [], optional: true, gesture: .hold),
                        HelperStep(anchor: HelperAnchor.homeStorage, text: "Storage: how much space BOMBOCUT takes, and cleaning up when your phone is full.", icon: "internaldrive", taps: []),
                        HelperStep(anchor: HelperAnchor.homeSettings, text: "Settings: the app's language, Basic or Advanced, iCloud and more.", icon: "gearshape", taps: []),
                        HelperStep(anchor: HelperAnchor.homeHelp, text: "Stuck? Tap the question mark and ask me. Have fun editing!", icon: "questionmark", taps: []),
                    ],
                    skippable: true),
        HelperGuide(id: "newProject", title: "Start a new project", icon: "plus.rectangle.on.rectangle",
                    keywords: "new project import clips photos files novy projekt import klipy fotky soubory",
                    steps: [
                        HelperStep(anchor: HelperAnchor.homeNew, text: "Where are your clips? Tap Photos, or Files for clips in the Files app or on a drive.",
                                   icon: "photo.on.rectangle",
                                   taps: [HelperAnchor.homePhotos, HelperAnchor.homeFiles]),
                        HelperStep(anchor: nil, text: "Pick your clips in the order you want them and add them. Then name the project, or keep the name I suggest.",
                                   icon: "hand.tap", until: HelperAnchor.editorTimeline, redo: HelperAnchor.homeNew),
                    ]),
        HelperGuide(id: "split", title: "Cut a clip in two", icon: "scissors",
                    keywords: "split cut trim scissors rozdelit strih stribnout nuzky rozstrihnout",
                    steps: [
                        .openProject,
                        .selectClip,
                        HelperStep(anchor: HelperAnchor.editorTimeline, text: "Swipe the timeline until the white line sits where you want the cut.", icon: "arrow.left.and.right", gesture: .swipe),
                        HelperStep(anchor: HelperAnchor.tool("Split"), text: "Tap Split. The clip is cut in two at the white line.", icon: "scissors"),
                    ]),
        HelperGuide(id: "speed", title: "Speed up or slow down a clip", icon: "speedometer",
                    keywords: "speed slow motion fast ramp curve rychlost zpomalit zrychlit zpomalenka krivka",
                    steps: [
                        .openProject,
                        .selectClip,
                        HelperStep(anchor: HelperAnchor.tool("Speed"), text: "Tap Speed. Pick a speed, or draw your own ramp in Curve.", icon: "speedometer"),
                    ]),
        HelperGuide(id: "captions", title: "Add captions", icon: "captions.bubble",
                    keywords: "captions subtitles transcribe speech titulky podtitulky prepis titulkovani",
                    steps: [
                        .openProject,
                        .selectNothing,
                        HelperStep(anchor: HelperAnchor.tool("Captions"), text: "Tap Captions. BOMBOCUT listens to your video and writes the captions, right on your phone.", icon: "captions.bubble"),
                    ]),
        HelperGuide(id: "text", title: "Add a text", icon: "textformat",
                    keywords: "text title font write napis text titulek pismo",
                    steps: [
                        .openProject,
                        .selectNothing,
                        HelperStep(anchor: HelperAnchor.editorTimeline, text: "Swipe the timeline to where the text should start.", icon: "arrow.left.and.right", gesture: .swipe),
                        HelperStep(anchor: HelperAnchor.tool("Text"), text: "Tap Text. A new text appears on your video, ready to type.", icon: "textformat"),
                    ]),
        HelperGuide(id: "music", title: "Add music", icon: "music.note",
                    keywords: "music song audio sound hudba pisnicka zvuk audio",
                    steps: [
                        .openProject,
                        .selectNothing,
                        HelperStep(anchor: HelperAnchor.tool("Audio"), text: "Tap Audio and pick a song from Files, or the sound of a video in Photos.", icon: "music.note"),
                    ]),
        HelperGuide(id: "filters", title: "Give a clip a look", icon: "camera.filters",
                    keywords: "filter look color grade lut filtr barvy barevne korekce vzhled",
                    steps: [
                        .openProject,
                        .selectClip,
                        HelperStep(anchor: HelperAnchor.tool("Filters"), text: "Tap Filters and pick a look. Your own .cube LUTs go in here too.", icon: "camera.filters"),
                    ]),
        HelperGuide(id: "effects", title: "Add an effect", icon: "wand.and.rays",
                    keywords: "effect shake vhs mosaic blur efekt tres vhs mozaika rozmazani",
                    steps: [
                        .openProject,
                        .selectClip,
                        HelperStep(anchor: HelperAnchor.tool("Effects"), text: "Effects are in the tools. I'll open them for you.", icon: "wand.and.rays",
                                   until: HelperAnchor.editorPanel, go: .panel("fx", tool: "Effects")),
                        HelperStep(anchor: HelperAnchor.editorPanel, text: "Pick an effect. One per clip, and it remembers your last settings. Tap the check when you're happy.",
                                   icon: "wand.and.rays", taps: [HelperAnchor.editorPanelDone]),
                    ]),
        HelperGuide(id: "export", title: "Save the video", icon: "square.and.arrow.up",
                    keywords: "export save share render ulozit export sdilet vyrenderovat",
                    steps: [
                        .openProject,
                        HelperStep(anchor: HelperAnchor.editorExport, text: "Export is at the top right. I'll open it for you.", icon: "square.and.arrow.up",
                                   until: HelperAnchor.exportStart, go: .export),
                        HelperStep(anchor: HelperAnchor.exportStart, text: "Pick the quality, or keep what I chose for your clips. Then tap Export and the video goes to Photos.",
                                   icon: "square.and.arrow.up"),
                    ]),
        HelperGuide(id: "settings", title: "Change the settings", icon: "gearshape",
                    keywords: "settings language basic advanced mode nastaveni jazyk zakladni pokrocily rezim",
                    steps: [
                        HelperStep(anchor: HelperAnchor.homeSettings, text: "Settings are behind the gear. I'll open them for you.", icon: "gearshape",
                                   until: HelperAnchor.settingsMode, go: .settings),
                        HelperStep(anchor: HelperAnchor.settingsMode, text: "Basic shows the tools you need most, Advanced shows all of them. Switch any time.", icon: "slider.horizontal.3", taps: []),
                        HelperStep(anchor: HelperAnchor.settingsLanguage, text: "The app's language. Subtitles have their own languages further down.", icon: "globe", taps: []),
                        HelperStep(anchor: HelperAnchor.settingsDone, text: "Tap Done when you're finished.", icon: "checkmark"),
                    ]),
        HelperGuide(id: "storage", title: "Free up space", icon: "internaldrive",
                    keywords: "storage space full memory clean delete uloziste misto plny pamet uklidit smazat",
                    steps: [
                        HelperStep(anchor: HelperAnchor.homeStorage, text: "Storage is behind the drive icon. I'll open it for you.", icon: "internaldrive",
                                   until: HelperAnchor.storageTotal, go: .storage),
                        HelperStep(anchor: HelperAnchor.storageTotal, text: "How much space BOMBOCUT takes. Below you can clean up temporary files and caches, and delete AI models you don't use. Your projects stay.",
                                   icon: "internaldrive", taps: []),
                    ]),
    ]

    /// Guides that fit the words typed, best first (all of them for an empty query). Accents, case and Czech
    /// endings don't matter (`HelperSearch`).
    static func search(_ query: String, loose: Bool = false) -> [HelperGuide] {
        let words = HelperSearch.words(query)
        guard !words.isEmpty else { return query.trimmingCharacters(in: .whitespaces).isEmpty ? all : [] }
        return all.compactMap { g -> (HelperGuide, Double)? in
            HelperSearch.score(words, title: loc(g.title) + " " + g.title, body: g.keywords, loose: loose).map { (g, $0) }
        }
        .sorted { $0.1 > $1.1 }
        .map(\.0)
    }
}
