import Combine
import Foundation

/// One step of a guide: what to point at and what to tell the user. The Helper only shows, it never taps.
///
/// Two kinds of steps:
/// - an action step (`waits`): the user does something (a tap, a gesture, opening or closing a screen). Only
///   that control takes touches, there is no Next, doing it moves the guide on.
/// - an info step: the user only reads. Next moves on, every touch on the app is caught.
struct HelperStep {
    /// The control to outline (an id from `.helperAnchor`). nil: no pointing, just the card, and the user works
    /// on this screen freely (picking clips in the picker).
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
    /// The screen "Take me there" opens when the user is somewhere else (Settings, Export, a panel). The Helper
    /// never opens it by itself: the user taps the button, that's the step.
    var go: HelperGo? = nil
    /// Skipped quietly when its control isn't there (a tour: no projects yet, a tool only in Advanced).
    var optional = false
    /// What the user does with their finger (the ball acts it out). A swipe, pinch or hold makes the step an
    /// action: doing it on the control moves on. nil: a tap when the step is done on its control.
    var gesture: HelperGesture? = nil
    /// Only runs when this is on screen as the step begins (else it's skipped): the editor part of the home tour.
    var when: String? = nil
    /// Done once this is gone (a panel closed, by its check or by itself).
    var untilGone: String? = nil
    /// While the step's control isn't on screen, this area takes touches so the user can get to it (the
    /// timeline, to scroll to a clip's edge).
    var seek: String? = nil
    /// The screen the step belongs to, when its anchor doesn't say (`HelperPlace.of`).
    var on: HelperPlace? = nil
    /// A step to try out: the control takes touches (move a slider, tap a few tiles), Next moves on when the
    /// user is done (Krystof 2026-12-16: guides should go inside the features, not only show them).
    var tryIt = false

    /// What tapping does this step.
    var tapTargets: [String] {
        if let taps { return taps }
        guard let anchor, HelperAnchor.taps(anchor) else { return [] }
        return [anchor]
    }

    /// A Play step: the reward. Playing doesn't move on, Bombo steps aside and the user watches as often as they
    /// like, a tap on Bombo brings back the bubble with Next (Krystof 2026-12-18).
    var reward: Bool { anchor == HelperAnchor.editorPlay }

    /// A step inside an open panel: once the user works there, Bombo steps aside so the video stays in view.
    var inPanel: Bool { anchor.map { $0.hasPrefix("panel.") || $0 == HelperAnchor.editorPanel } ?? false }

    /// The step's gesture is something to do, not just shown (a swipe, pinch or hold).
    var gestureAction: Bool {
        guard let gesture else { return false }
        return gesture != .tap
    }

    /// An action step: the user does it (a tap, a gesture, something that shows up or goes away), so there is no
    /// Next. Steps that only show something keep Next.
    var waits: Bool { until != nil || untilGone != nil || !tapTargets.isEmpty || gestureAction }

    /// The screen this step happens on. The card only shows there.
    var place: HelperPlace { on ?? anchor.map(HelperPlace.of) ?? .anywhere }

    /// The text as shown, in the app's language.
    var display: String {
        guard let arg else { return loc(text) }
        return String(format: loc(text), loc(arg))
    }
}

/// The screens a guide step can belong to.
enum HelperPlace: Equatable {
    case home, editor, settings, storage, export
    /// Another of the app's screens (a picker, About): no step belongs there.
    case other
    /// The step doesn't care (it has nothing to point at).
    case anywhere

    /// Where a control lives, from its id.
    static func of(_ anchor: String) -> HelperPlace {
        if anchor.hasPrefix("home.") { return .home }
        if anchor.hasPrefix("editor.") || anchor.hasPrefix("tool.") || anchor.hasPrefix("panel.") { return .editor }
        if anchor.hasPrefix("settings.") { return .settings }
        if anchor.hasPrefix("storage.") { return .storage }
        if anchor.hasPrefix("export.") { return .export }
        return .anywhere
    }

    /// One of the screens that open over home or the editor.
    var isSheet: Bool { self == .settings || self == .storage || self == .export || self == .other }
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
    /// Runs in Bombo's practice project (`HelperSandbox`), not in the user's own: a hands-on walk that needs
    /// clips (two at least for a cut), a song, a selection. Questions and "Show me" stay in the user's project.
    var practice = false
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
    /// Closes the screen that's open over home or the editor (Settings, Storage, Export), like its Done does.
    case closeSheet
    /// Closes the editor's open panel, like its check does (only the screenshot robot asks, `HelperDemo`).
    case closePanel

    /// Opened from the home screen (else from the editor).
    var fromHome: Bool { self == .settings || self == .storage }
}

/// Carries a screen the Helper wants opened to the view that can open it (home: Settings, Storage; the
/// editor: Export, panels, back home). Not kept: a view that comes later never gets an old request.
@MainActor
final class HelperRouter {
    static let shared = HelperRouter()
    let requests = PassthroughSubject<HelperGo, Never>()
    /// A control the Helper points at is scrolled out of view: the list or bar it is in scrolls to it.
    let reveals = PassthroughSubject<String, Never>()

    func go(_ g: HelperGo) { requests.send(g) }
    func reveal(_ id: String) { reveals.send(id) }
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
    /// "[ In" and "Out ]" next to Play (nothing selected): export part of the timeline.
    static let editorRange = "editor.range"
    static let editorFullscreen = "editor.fullscreen"
    static let editorTimeline = "editor.timeline"
    static let editorAdd = "editor.add"
    static let editorTools = "editor.tools"
    /// The clips themselves (the main strip), the caption lanes, the row of texts and pictures, the sound row.
    static let editorClips = "editor.clips"
    static let editorCaptions = "editor.captions"
    static let editorLayers = "editor.layers"
    static let editorSounds = "editor.sounds"
    /// An open editor panel (it covers the tools and the timeline) and its button that closes it.
    static let editorPanel = "editor.panel"
    static let editorPanelDone = "editor.panel.done"
    /// The same button while it is a cross (`PanelEnd.close`), so the bubble calls it by its right name.
    static let editorPanelCross = "editor.panel.cross"
    /// The right edge (trim handle) of the selected clip.
    static let editorTrim = "editor.trim"
    /// The red bin that deletes what's selected.
    static let editorDelete = "editor.delete"
    /// The round transition button on the first cut on screen (nothing selected, Advanced), and the half button on
    /// the video's start (the way in from black).
    static let editorCut = "editor.cut"
    static let editorFadeIn = "editor.fadeIn"
    /// Something is being worked out over the video (tracking): the guide waits.
    static let editorWorking = "editor.working"
    /// Inside screens that open over the app: Settings, Storage, Export.
    static let settingsMode = "settings.mode"
    static let settingsLanguage = "settings.language"
    static let settingsDone = "settings.done"
    static let settingsICloud = "settings.icloud"
    static let settingsDefaults = "settings.defaults"
    static let settingsSubtitles = "settings.subtitles"
    static let storageTotal = "storage.total"
    static let storageClean = "storage.clean"
    static let storageModels = "storage.models"
    static let storageDone = "storage.done"
    static let exportPresets = "export.presets"
    static let exportStart = "export.start"
    /// The keyframe diamond next to Play, and the same only while a keyframe is under the playhead.
    static let editorKey = "editor.key"
    static let editorKeyHere = "editor.keyHere"
    /// The selected item has two keyframes or more.
    static let editorKeyTwo = "editor.keyTwo"
    /// Inside an open editor panel ("panel."): never covered by it. Some only show in a state (`if:`), so a
    /// step knows the user did it (a transition is on, a subject is picked, the captions are made).
    static let panelKeys = "panel.keys"
    static let panelKeyHere = "panel.keyHere"
    static let panelTransitions = "panel.transitions"
    static let panelTransitionOn = "panel.transitionOn"
    static let panelTransitionLength = "panel.transitionLength"
    static let panelAdjustParams = "panel.adjustParams"
    static let panelAdjustSlider = "panel.adjustSlider"
    static let panelAdjustAdvanced = "panel.adjustAdvanced"
    static func panelAdjustTab(_ i: Int) -> String { "panel.adjustTab\(i)" }
    static func panelAdjustIn(_ i: Int) -> String { "panel.adjustIn\(i)" }
    static let panelSpeedConstant = "panel.speedConstant"
    static let panelSpeedCurve = "panel.speedCurve"
    static func panelSpeedTab(_ i: Int) -> String { "panel.speedTab\(i)" }
    static let panelCaptionsLanguage = "panel.captionsLanguage"
    static let panelCaptionsGenerate = "panel.captionsGenerate"
    static let panelCaptionsTabs = "panel.captionsTabs"
    static let panelTrackMethod = "panel.trackMethod"
    static let panelTrackStart = "panel.trackStart"
    static let panelTrackReady = "panel.trackReady"
    static let panelTrackFollow = "panel.trackFollow"
    static let panelPinSelect = "panel.pinSelect"
    static let panelPinFollow = "panel.pinFollow"

    static func tool(_ label: String) -> String { "tool." + (before[label] ?? label) }

    /// The label of the tool an anchor marks.
    static func label(_ id: String) -> String? {
        guard id.hasPrefix("tool.") else { return nil }
        let name = String(id.dropFirst(5))
        return before.first { $0.value == name }?.key ?? name
    }

    /// A Stack is called Group since 1.6. The tools' anchors keep their names, the ones in Knowledge.json too.
    private static let before = ["Group": "Stack", "Open group": "Open stack", "Close group": "Close stack", "Ungroup": "Unstack"]

    /// Buttons: tapping one is what its step asks for. The rest (the video, the timeline) are only looked at
    /// or used with gestures.
    static func taps(_ id: String) -> Bool {
        id.hasPrefix("tool.") || [homePhotos, homeFiles, homeSettings, homeStorage, editorExport, editorPlay, editorBack,
                                  editorCut, settingsDone, storageDone, exportStart].contains(id)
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
            text = "Tap a group on the timeline to select it."
            anchor = HelperAnchor.editorClips
        case "gap":
            text = "Tap an empty place on the timeline to select it."
            anchor = HelperAnchor.editorClips
            missing = "No empty place on the timeline now. One is there when a text or GIF starts the video or ends it."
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
    // Every guide is a walk through a whole topic (not one small task): the user does the actions, the Helper
    // shows the rest. Action steps say what to do to go on; info steps have Next.

    /// Storage, from home: open it, what's inside, close it.
    private static let storageWalk: [HelperStep] = [
        HelperStep(anchor: HelperAnchor.homeStorage, text: "Storage lives behind the drive icon. Tap it.", icon: "internaldrive",
                   until: HelperAnchor.storageTotal, go: .storage),
        HelperStep(anchor: HelperAnchor.storageTotal, text: "This is how much space BOMBOCUT takes on your iPhone right now.", icon: "internaldrive"),
        HelperStep(anchor: HelperAnchor.storageClean, text: "Clean up: old exports, unused videos and caches. Clean all does it in one go, your projects stay.", icon: "sparkles"),
        HelperStep(anchor: HelperAnchor.storageModels, text: "AI models for captions and voice. Delete the ones you don't use, they download again when you need them.", icon: "cpu"),
        HelperStep(anchor: HelperAnchor.storageDone, text: "Tap the check to close Storage.", icon: "checkmark", untilGone: HelperAnchor.storageDone),
    ]

    /// Settings, from home: open them, what's inside, close them.
    private static let settingsWalk: [HelperStep] = [
        HelperStep(anchor: HelperAnchor.homeSettings, text: "Settings are behind the gear. Tap it.", icon: "gearshape",
                   until: HelperAnchor.settingsDone, go: .settings),
        HelperStep(anchor: HelperAnchor.settingsMode, text: "Basic shows the tools you need most, Advanced shows all of them. Switch any time.", icon: "slider.horizontal.3"),
        HelperStep(anchor: HelperAnchor.settingsICloud, text: "iCloud: turn it on here and your projects, presets and fonts are on all your devices. It goes to your own iCloud, never to us.", icon: "icloud"),
        HelperStep(anchor: HelperAnchor.settingsLanguage, text: "The app's language.", icon: "globe"),
        HelperStep(anchor: HelperAnchor.settingsDefaults, text: "Defaults: how new clips start out, like how long transitions and photos last. There's more lower down.", icon: "slider.horizontal.below.rectangle"),
        HelperStep(anchor: HelperAnchor.settingsSubtitles, text: "Subtitle languages: the languages BOMBOCUT makes captions in.", icon: "captions.bubble"),
        HelperStep(anchor: HelperAnchor.settingsDone, text: "Tap the check to close Settings.", icon: "checkmark", untilGone: HelperAnchor.settingsDone),
    ]

    /// A panel the step before opened: the user works in it, the guide goes on when it closes.
    private static func panel(_ text: String, icon: String) -> HelperStep {
        HelperStep(anchor: HelperAnchor.editorPanel, text: text, icon: icon, optional: true, untilGone: HelperAnchor.editorPanel)
    }

    /// Something inside the open panel. `tryIt`: the user plays with it, then Next. `until` / `untilGone`: done
    /// once the user did it. `taps`: tapping it is the step. `go`: "Take me there" opens the panel again.
    private static func inside(_ anchor: String, _ text: String, icon: String, tryIt: Bool = false, until: String? = nil,
                               untilGone: String? = nil, taps: [String]? = nil, go: HelperGo? = nil,
                               optional: Bool = false) -> HelperStep {
        HelperStep(anchor: anchor, text: text, icon: icon, until: until, missing: "Open the panel again, I'll carry on.",
                   taps: taps ?? [], go: go, optional: optional, untilGone: untilGone, tryIt: tryIt)
    }

    /// The panel's check closes it (a cross while there is nothing made in it: `Helper.text(for:)` says that).
    private static func closePanel(_ text: String = "Tap the check to close the panel.") -> HelperStep {
        HelperStep(anchor: HelperAnchor.editorPanelDone, text: text, icon: "checkmark", optional: true,
                   untilGone: HelperAnchor.editorPanel)
    }

    /// A text of the user's own, then selected: the start of the text parts of Keyframes and Tracking.
    private static let addText: [HelperStep] = [
        .selectNothing,
        HelperStep(anchor: HelperAnchor.tool("Text"), text: "Now the same on a text: tap Text.", icon: "textformat"),
        panel("Type a word if you like, then tap the check.", icon: "textformat"),
        HelperStep.select("layer", until: HelperAnchor.tool("Composite"))!,
    ]

    /// A tool to look at (Next): it's there, this is what it does. Skipped when the tool isn't in this bar.
    private static func look(_ tool: String, _ text: String, icon: String) -> HelperStep {
        HelperStep(anchor: HelperAnchor.tool(tool), text: text, icon: icon, taps: [], optional: true)
    }

    static let all: [HelperGuide] = [
        HelperGuide(id: "welcome", title: "Tour of the home screen", icon: "hand.wave",
                    keywords: "home screen tour welcome hello first menu storage settings domovska uvodni obrazovka prohlidka uvod ahoj vitej poprve menu uloziste nastaveni",
                    steps: [
                        HelperStep(anchor: HelperAnchor.homeHelp, text: "Hi, I'm Bombo! I'll show you around. Tap only what I point at, I'll lead the way.", icon: "hand.wave", taps: []),
                        HelperStep(anchor: HelperAnchor.homeNew, text: "Every video starts here: pick your clips from Photos, or from Files.", icon: "plus.rectangle.on.rectangle", taps: []),
                        HelperStep(anchor: HelperAnchor.homeProjects, text: "Your projects. Tap one to keep editing, hold it to rename, duplicate, share or delete it.", icon: "film.stack", taps: [], optional: true),
                    ] + storageWalk + settingsWalk + [
                        HelperStep(anchor: HelperAnchor.homeHelp, text: "Stuck? Tap the magnifying glass: I have a tour for every part of the app, and you can ask me.", icon: "magnifyingglass", taps: []),
                        HelperStep(anchor: HelperAnchor.homeProjects, text: "Now open a project: tap it.", icon: "film.stack",
                                   until: HelperAnchor.editorTimeline, optional: true),
                        HelperStep(anchor: HelperAnchor.editorHelp, text: "This is the editor. Tap the magnifying glass here any time for the editor tour. Have fun editing!", icon: "magnifyingglass",
                                   taps: [], when: HelperAnchor.editorTimeline),
                    ],
                    skippable: true),
        HelperGuide(id: "tour", title: "Tour of the editor", icon: "sparkles",
                    keywords: "start begin basics overview editor tour prohlidka zaklady editor zacatek jak zacit",
                    steps: [
                        .openProject,
                        HelperStep(anchor: HelperAnchor.editorPreview, text: "This is your video. Everything you change shows here right away.", icon: "play.rectangle"),
                        HelperStep(anchor: HelperAnchor.editorPlay, text: "Play and pause. Tap Play to try it.", icon: "play.fill"),
                        HelperStep(anchor: HelperAnchor.editorClips, text: "Your clips, one after another. Swipe them sideways to move through the video.", icon: "film", gesture: .swipe),
                        HelperStep(anchor: HelperAnchor.editorTimeline, text: "Pinch the timeline with two fingers to zoom in and out.", icon: "arrow.up.left.and.arrow.down.right", gesture: .pinch),
                        HelperStep(anchor: HelperAnchor.editorAdd, text: "Right next to your clips you add more: clips, texts, pictures and music.", icon: "plus", taps: []),
                        HelperStep(anchor: HelperAnchor.editorTools, text: "Tools. Select a clip and they change to tools for that clip.", icon: "slider.horizontal.3"),
                        HelperStep(anchor: HelperAnchor.editorUndo, text: "Made a mistake? Undo and Redo.", icon: "arrow.uturn.backward"),
                        HelperStep(anchor: HelperAnchor.editorExport, text: "When you're happy, Export saves the video to Photos.", icon: "square.and.arrow.up", taps: []),
                        HelperStep(anchor: HelperAnchor.editorHelp, text: "Need me again? I'm right here, with a tour for every part of the editor.", icon: "magnifyingglass"),
                    ],
                    practice: true),
        HelperGuide(id: "newProject", title: "Start a new project", icon: "plus.rectangle.on.rectangle",
                    keywords: "new project import clips photos files novy projekt import klipy fotky soubory",
                    steps: [
                        HelperStep(anchor: HelperAnchor.homeNew, text: "Where are your clips? Tap Photos, or Files for clips in the Files app or on a drive.",
                                   icon: "photo.on.rectangle",
                                   taps: [HelperAnchor.homePhotos, HelperAnchor.homeFiles]),
                        HelperStep(anchor: nil, text: "Pick your clips in the order you want them and add them. Then name the project, or keep the name I suggest.",
                                   icon: "hand.tap", until: HelperAnchor.editorTimeline, redo: HelperAnchor.homeNew),
                    ]),
        HelperGuide(id: "cutting", title: "Cutting and trimming", icon: "scissors",
                    keywords: "split cut trim shorten move reorder delete zoom timeline gestures scissors rozdelit strih stribnout zkratit trimovani posunout presunout smazat zoom gesta nuzky rozstrihnout",
                    steps: [
                        .openProject,
                        HelperStep(anchor: HelperAnchor.editorTimeline, text: "Pinch the timeline with two fingers to zoom in, so you can cut exactly.", icon: "arrow.up.left.and.arrow.down.right", gesture: .pinch),
                        HelperStep(anchor: HelperAnchor.editorTimeline, text: "Swipe the timeline until the white line sits where you want the cut.", icon: "arrow.left.and.right", gesture: .swipe),
                        .selectClip,
                        HelperStep(anchor: HelperAnchor.tool("Split"), text: "Tap Split. The clip is cut in two at the white line.", icon: "scissors"),
                        HelperStep(anchor: HelperAnchor.editorTrim, text: "The lime edges of a selected clip trim it. Drag this edge to make the clip shorter or longer.",
                                   icon: "arrow.left.and.right", missing: "Swipe the timeline to the lime edge of the selected clip, or tap a clip first.", gesture: .swipe,
                                   seek: HelperAnchor.editorTimeline),
                        // Slide (a roll edit): hold the handle still, then drag (TimelineView.handleGesture)
                        HelperStep(anchor: HelperAnchor.editorTrim, text: "Slide: hold the lime edge still for a moment, then drag. The cut moves: this clip gets longer, the next one shorter, and the video stays the same length.",
                                   icon: "arrow.left.and.right.square", missing: "Swipe the timeline to the lime edge of the selected clip, or tap a clip first.", gesture: .hold,
                                   seek: HelperAnchor.editorTimeline),
                        HelperStep(anchor: HelperAnchor.editorClips, text: "To move a clip, hold it, then drag it where you want it.", icon: "hand.draw", gesture: .hold),
                        HelperStep(anchor: HelperAnchor.editorDelete, text: "The red bin deletes what's selected.", icon: "trash", optional: true),
                        look("Duplicate", "Duplicate makes a copy of the clip right after it.", icon: "plus.square.on.square"),
                        look("Copy as overlay", "Copy as overlay puts a muted copy on a layer above. Dragging a selected clip up does the same.", icon: "square.on.square.dashed"),
                        look("Disable", "Disable turns the clip off: it keeps its place but shows and plays nothing.", icon: "eye.slash"),
                        HelperStep(anchor: HelperAnchor.editorUndo, text: "Cut something you wanted? Undo brings it back, as many steps as you need.", icon: "arrow.uturn.backward"),
                    ],
                    practice: true),
        HelperGuide(id: "transitions", title: "Transitions", icon: "circle.lefthalf.filled",
                    keywords: "transition crossfade fade dissolve cut black prolnuti prechod prechody stmivani z cerne do cerne strih",
                    steps: [
                        .openProject,
                        .selectNothing,
                        HelperStep(anchor: HelperAnchor.editorCut, text: "Between two clips sits a round button. Tap it and the transitions open. Pick one, or leave None.",
                                   icon: "circle.lefthalf.filled", until: HelperAnchor.editorPanel,
                                   missing: "Transitions need Advanced mode (Settings) and two clips. Then, with nothing selected, a round button sits on every cut.",
                                   seek: HelperAnchor.editorTimeline),
                        inside(HelperAnchor.panelTransitions, "Tap a transition to put it on this cut. The video plays the cut right away.",
                               icon: "hand.tap", until: HelperAnchor.panelTransitionOn),
                        inside(HelperAnchor.panelTransitions, "Try a few more. The heart keeps one in Favorites, Fine-tune on a tile changes how it moves.",
                               icon: "heart", tryIt: true),
                        inside(HelperAnchor.panelTransitionLength, "Length: drag it to make the transition shorter or longer. Lower down, Apply to puts it on all cuts or the ones you pick.",
                               icon: "timer", tryIt: true, optional: true),
                        closePanel(),
                        .selectNothing,
                        HelperStep(anchor: HelperAnchor.editorFadeIn, text: "The half button at the very start opens the way in from black, the one at the end the way out to black. White means a transition is on.",
                                   icon: "circle.righthalf.filled", taps: [], optional: true),
                    ],
                    practice: true),
        HelperGuide(id: "speed", title: "Speed and time", icon: "speedometer",
                    keywords: "speed slow motion fast ramp curve freeze reverse rychlost cas zpomalit zrychlit zpomalenka krivka zmrazit pozpatku",
                    steps: [
                        .openProject,
                        .selectClip,
                        HelperStep(anchor: HelperAnchor.tool("Speed"), text: "Tap Speed.", icon: "speedometer"),
                        inside(HelperAnchor.panelSpeedTab(0), "Constant: one speed for the whole clip. Tap it.", icon: "hand.tap",
                               until: HelperAnchor.panelSpeedConstant, taps: [HelperAnchor.panelSpeedTab(0)], optional: true),
                        inside(HelperAnchor.panelSpeedConstant, "Pick a speed: under 1x is slow motion, over 1x is fast. Try a few, the clip plays.",
                               icon: "speedometer", tryIt: true),
                        inside(HelperAnchor.panelSpeedTab(1), "Curve: a speed that changes inside the clip. Tap it.", icon: "hand.tap",
                               until: HelperAnchor.panelSpeedCurve, taps: [HelperAnchor.panelSpeedTab(1)], optional: true),
                        inside(HelperAnchor.panelSpeedCurve, "Drag a point up to speed up, down to slow down. Tap the line to add a point. That's a speed ramp.",
                               icon: "point.topleft.down.to.point.bottomright.curvepath", tryIt: true, optional: true),
                        closePanel("Smooth slow motion lower down makes slowed down clips fluid. Tap the check when you're done."),
                        look("Freeze", "Freeze holds the frame under the white line, like a photo in your video.", icon: "snowflake"),
                        look("Reverse", "Reverse plays the clip backwards.", icon: "backward"),
                    ],
                    practice: true),
        HelperGuide(id: "captions", title: "Captions and text", icon: "captions.bubble",
                    keywords: "captions subtitles transcribe speech text title font write titulky podtitulky prepis titulkovani text napis titulek pismo",
                    steps: [
                        .openProject,
                        .selectNothing,
                        HelperStep(anchor: HelperAnchor.tool("Captions"), text: "Tap Captions. I talk in the first clip, so BOMBOCUT has something to write.", icon: "captions.bubble"),
                        inside(HelperAnchor.panelCaptionsLanguage, "Pick the language people speak. In my clip I speak the app's language.",
                               icon: "globe", tryIt: true, optional: true),
                        inside(HelperAnchor.panelCaptionsGenerate, "Tap Generate captions. BOMBOCUT listens right on your phone, it takes a moment.",
                               icon: "captions.bubble.fill", until: HelperAnchor.panelCaptionsTabs),
                        inside(HelperAnchor.panelCaptionsTabs, "Your captions! Text fixes words, Style changes the look, Translate makes another language, Presets are ready-made looks. Try them.",
                               icon: "captions.bubble", tryIt: true),
                        closePanel(),
                        .selectNothing,
                        HelperStep(anchor: HelperAnchor.tool("Text"), text: "Now a text of your own: tap Text.", icon: "textformat"),
                        panel("Type your text. Style changes the look and the animation, Presets are ready-made looks. Tap the check when you're done.", icon: "textformat"),
                        HelperStep(anchor: HelperAnchor.editorPreview, text: "On the video, drag a text to move it and pinch it to make it bigger.", icon: "hand.draw"),
                    ],
                    practice: true),
        HelperGuide(id: "sound", title: "Sound and music", icon: "music.note",
                    keywords: "music song audio sound voiceover volume fades beats silence hudba pisnicka zvuk audio komentar hlasitost slabnuti beaty ticho autotune echo reverb ozvena dozvuk robot",
                    steps: [
                        .openProject,
                        .selectNothing,
                        look("Add sound", "Add sound puts in a song from Files, or the sound of a video from Photos.", icon: "music.note"),
                        look("Sound library", "The Sound library in the tools: music and sounds that come with BOMBOCUT.", icon: "music.note.list"),
                        look("Voiceover", "Voiceover records your voice while the video plays.", icon: "mic.fill"),
                        look("Auto Mix", "Auto Mix sets the volumes for you: the music goes down while someone speaks.", icon: "music.note"),
                        look("Remove silence", "Remove silence cuts out the quiet parts of your clips.", icon: "waveform.path.badge.minus"),
                        HelperStep(anchor: HelperAnchor.editorSounds, text: "Tap a sound or song on the timeline to select it.", icon: "hand.tap",
                                   until: HelperAnchor.tool("Fades"), optional: true),
                        look("Volume", "Volume: louder or quieter.", icon: "speaker.wave.2"),
                        look("Fades", "Fades: the sound comes in and goes out softly.", icon: "waveform.path"),
                        look("Beats", "Beats finds the beat of the song, so your cuts can land on it.", icon: "metronome"),
                        look("Audio FX", "Audio FX: Autotune, echo, reverb, a phone line and more. Tap one and it plays right away. The tool is lit while one is on.", icon: "waveform.path.ecg"),
                    ],
                    practice: true),
        HelperGuide(id: "look", title: "Look: adjust, filters, effects", icon: "camera.filters",
                    keywords: "filter look color grade grading wheels primaries lift gamma gain curves hsl lut adjust effect shake vhs blur filtr barvy barevne korekce kolecka krivky vzhled upravy efekt tres vhs rozmazani",
                    steps: [
                        .openProject,
                        .selectClip,
                        HelperStep(anchor: HelperAnchor.tool("Filters"), text: "Tap Filters.", icon: "camera.filters"),
                        panel("Pick a look. Your own .cube LUTs go in here too. Tap the check when you're done.", icon: "camera.filters"),
                        HelperStep(anchor: HelperAnchor.tool("Adjust"), text: "Now Adjust: light, color and effects by hand. Tap Adjust.", icon: "slider.horizontal.3",
                                   optional: true),
                        inside(HelperAnchor.panelAdjustTab(0), "Adjust has three tabs. Start with Basic: tap it.", icon: "hand.tap",
                               until: HelperAnchor.panelAdjustIn(0), taps: [HelperAnchor.panelAdjustTab(0)], optional: true),
                        inside(HelperAnchor.panelAdjustParams, "Basic: light and color. Tap what to change, like Exposure, Contrast or Temp. Swipe the row for more.",
                               icon: "sun.max", tryIt: true, optional: true),
                        inside(HelperAnchor.panelAdjustSlider, "Drag the slider to change it. Double tap it to go back to zero.",
                               icon: "slider.horizontal.3", tryIt: true, optional: true),
                        inside(HelperAnchor.panelAdjustTab(1), "Now Advanced: tap it.", icon: "hand.tap",
                               until: HelperAnchor.panelAdjustIn(1), taps: [HelperAnchor.panelAdjustTab(1)], optional: true),
                        inside(HelperAnchor.panelAdjustAdvanced, "Curves bend the light of shadows, midtones and highlights. HSL changes one color at a time. Wheels tint the shadows, midtones and highlights and set how bright they are. Try all three.",
                               icon: "chart.line.uptrend.xyaxis", tryIt: true, optional: true),
                        inside(HelperAnchor.panelAdjustTab(2), "And Effects: tap it.", icon: "hand.tap",
                               until: HelperAnchor.panelAdjustIn(2), taps: [HelperAnchor.panelAdjustTab(2)], optional: true),
                        inside(HelperAnchor.panelAdjustParams, "Effects: clarity, texture, bloom, halation, vignette and grain. Pick one and drag its slider.",
                               icon: "sparkles", tryIt: true, optional: true),
                        inside(HelperAnchor.panelKeys, "The diamond on the left: with it, any of these values can change over time. The Keyframes guide shows how.",
                               icon: "diamond", optional: true),
                        closePanel(),
                        look("Crop", "Crop cuts away the edges, as a rectangle, an ellipse or your own shape: in Curve, draw around something with one finger and drag its points. It snaps to the center and the edges.", icon: "crop"),
                        HelperStep(anchor: HelperAnchor.tool("Effects"), text: "Now tap Effects.", icon: "wand.and.rays"),
                        panel("Tap effects to put them on, they stack. Tap one again to take it off. Fine-tune on a tile opens its settings. With two or more, Order changes their order, and Apply to puts them on other clips. Tap the check when you're happy.", icon: "wand.and.rays"),
                    ],
                    practice: true),
        HelperGuide(id: "keyframes", title: "Keyframes", icon: "diamond",
                    keywords: "keyframe keyframes animate animation move over time diamond zoom in out klicovy snimek klicove snimky keyframy animace pohyb v case kosoctverec diamant priblizeni",
                    steps: [
                        .openProject,
                        .selectClip,
                        HelperStep(anchor: HelperAnchor.editorKey, text: "Keyframes make things change over time. The diamond next to Play saves where the clip is and how big it is at the white line. Tap it.",
                                   icon: "diamond", until: HelperAnchor.editorKeyHere, missing: "The diamond shows in Advanced mode (Settings), with a clip selected.", taps: []),
                        HelperStep(anchor: HelperAnchor.editorTimeline, text: "Swipe the timeline a little, so the white line moves on inside the same clip.",
                                   icon: "arrow.left.and.right", gesture: .swipe, untilGone: HelperAnchor.editorKeyHere),
                        HelperStep(anchor: HelperAnchor.editorPreview, text: "Now just pinch the video to make it bigger. No need to tap the diamond: the change makes the second keyframe by itself.",
                                   icon: "arrow.up.left.and.arrow.down.right", until: HelperAnchor.editorKeyTwo, gesture: .pinch),
                        HelperStep(anchor: HelperAnchor.editorClips, text: "The diamonds on the clip are its keyframes. In between, the clip blends smoothly from one to the other. Tap a diamond to jump to it.",
                                   icon: "diamond", taps: [], tryIt: true),
                        HelperStep(anchor: HelperAnchor.editorPlay, text: "Tap Play and watch the clip grow.", icon: "play.fill"),
                        HelperStep(anchor: HelperAnchor.tool("Adjust"), text: "Adjust and Crop can change over time too. Each has a diamond on its left and keyframes of its own, so they never touch the clip's moves. Tap Adjust.",
                                   icon: "slider.horizontal.3"),
                        inside(HelperAnchor.panelKeys, "Here it is. Tap it: the first keyframe of Adjust. The arrows next to it jump to the previous and the next one.",
                               icon: "diamond", until: HelperAnchor.panelKeyHere),
                        inside(HelperAnchor.panelAdjustSlider, "Move the slider. On a keyframe it changes that keyframe, anywhere else it adds a new one.",
                               icon: "slider.horizontal.3", tryIt: true, optional: true),
                        inside(HelperAnchor.panelKeyHere, "A lime diamond means you're on a keyframe. Tap it to delete that keyframe.", icon: "trash",
                               untilGone: HelperAnchor.panelKeyHere, taps: [HelperAnchor.panelKeyHere], optional: true),
                        closePanel(),
                    ] + addText + [
                        HelperStep(anchor: HelperAnchor.editorKey, text: "Tap the diamond: the text's first keyframe.", icon: "diamond",
                                   until: HelperAnchor.editorKeyHere, taps: []),
                        HelperStep(anchor: HelperAnchor.editorTimeline, text: "Swipe the timeline a little again.",
                                   icon: "arrow.left.and.right", gesture: .swipe, untilGone: HelperAnchor.editorKeyHere),
                        HelperStep(anchor: HelperAnchor.editorPreview, text: "Just drag the text to another spot on the video. The second keyframe comes by itself.",
                                   icon: "hand.draw", until: HelperAnchor.editorKeyTwo, gesture: .swipe),
                        HelperStep(anchor: HelperAnchor.editorPlay, text: "Play it: the text glides from one spot to the other.", icon: "play.fill"),
                    ],
                    practice: true),
        HelperGuide(id: "tracking", title: "Tracking", icon: "scope",
                    keywords: "track tracking follow subject pin stick motion tracking sledovani sledovat objekt pripnout prilepit pohyb",
                    steps: [
                        .openProject,
                        .selectClip,
                        HelperStep(anchor: HelperAnchor.tool("Track"), text: "Tracking follows something that moves, like the white ball. Tap Track.", icon: "scope"),
                        HelperStep(anchor: HelperAnchor.editorPreview, text: "Draw a box around the white ball with your finger, or just tap it.",
                                   icon: "hand.draw", until: HelperAnchor.panelTrackReady),
                        inside(HelperAnchor.panelTrackMethod, "Fast is quick and good with people. Precise follows flat, textured things.",
                               icon: "hare", optional: true),
                        inside(HelperAnchor.panelTrackStart, "Tap Start tracking. I'll follow the ball through the whole clip.", icon: "scope",
                               until: HelperAnchor.panelTrackFollow),
                        inside(HelperAnchor.panelTrackFollow, "Done! Follow picks what the picture does with the ball. Try the options.",
                               icon: "scope", tryIt: true),
                        closePanel(),
                        HelperStep(anchor: HelperAnchor.editorPlay, text: "Play it: the picture follows the ball.", icon: "play.fill"),
                    ] + addText + [
                        HelperStep(anchor: HelperAnchor.tool("Track"), text: "A text can stick to the ball too. Tap Track.", icon: "scope"),
                        inside(HelperAnchor.panelPinSelect, "Tap Select point.", icon: "viewfinder", until: HelperAnchor.panelTrackStart,
                               taps: [HelperAnchor.panelPinSelect]),
                        HelperStep(anchor: HelperAnchor.editorPreview, text: "Tap the white ball on the video: that's the spot the text sticks to.",
                                   icon: "hand.tap", until: HelperAnchor.panelTrackReady),
                        inside(HelperAnchor.panelTrackStart, "Tap Start tracking.", icon: "scope", until: HelperAnchor.panelPinFollow),
                        inside(HelperAnchor.panelPinFollow, "The text sticks to the ball now. Follow picks if it moves, turns and grows with it.",
                               icon: "scope", tryIt: true),
                        closePanel(),
                        HelperStep(anchor: HelperAnchor.editorPlay, text: "Play it and watch the text ride the ball.", icon: "play.fill"),
                    ],
                    practice: true),
        HelperGuide(id: "export", title: "Export and sharing", icon: "square.and.arrow.up",
                    keywords: "export save share render quality 4k ulozit export sdilet vyrenderovat kvalita",
                    steps: [
                        .openProject,
                        HelperStep(anchor: HelperAnchor.editorExport, text: "Export is at the top right. Tap it.", icon: "square.and.arrow.up",
                                   until: HelperAnchor.exportStart, go: .export),
                        HelperStep(anchor: HelperAnchor.exportPresets, text: "Pick the quality: the same as your first clip, or Full HD or 4K at 30 or 60 fps.", icon: "dial.medium"),
                        HelperStep(anchor: HelperAnchor.exportStart, text: "Export saves the video to Photos, from there you share it anywhere. Tap it when you're ready.", icon: "square.and.arrow.up"),
                    ],
                    practice: true),
        HelperGuide(id: "settings", title: "Settings", icon: "gearshape",
                    keywords: "settings language basic advanced mode icloud defaults nastaveni jazyk zakladni pokrocily rezim icloud vychozi",
                    steps: settingsWalk),
        HelperGuide(id: "storage", title: "Storage and free space", icon: "internaldrive",
                    keywords: "storage space full memory clean delete models uloziste misto plny pamet uklidit smazat modely",
                    steps: storageWalk),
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
