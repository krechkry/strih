// Ported from Bombocut/Helper/HelperGuides.swift (the same guides, the same English keys). Made from the Swift list
// by a script, so a change on iOS goes in here line by line.
package cz.krechler.bombocut.helper

import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.setValue
import cz.krechler.bombocut.app.loc

object HelperGuides {
    // Every guide is a walk through a whole topic (not one small task): the user does the actions, the Helper
    // shows the rest. Action steps say what to do to go on; info steps have Next.

    /** Storage, from home: open it, what's inside, close it. */
    private val storageWalk: List<HelperStep> = listOf(
        HelperStep(anchor = HelperAnchor.homeStorage, text = "Storage lives behind the drive icon. Tap it.", icon = "internaldrive",
                   until = HelperAnchor.storageTotal, go = HelperGo.Storage),
        HelperStep(anchor = HelperAnchor.storageTotal, text = "This is how much space BOMBOCUT takes on your phone right now.", icon = "internaldrive"),
        HelperStep(anchor = HelperAnchor.storageClean, text = "Clean up: old exports, unused videos and caches. Clean all does it in one go, your projects stay.", icon = "sparkles"),
        HelperStep(anchor = HelperAnchor.storageModels, text = "AI models for captions and voice. Delete the ones you don't use, they download again when you need them.", icon = "cpu"),
        HelperStep(anchor = HelperAnchor.storageDone, text = "Tap Done to close Storage.", icon = "checkmark", untilGone = HelperAnchor.storageDone),
    )

    /** Settings, from home: open them, what's inside, close them. */
    private val settingsWalk: List<HelperStep> = listOf(
        HelperStep(anchor = HelperAnchor.homeSettings, text = "Settings are behind the gear. Tap it.", icon = "gearshape",
                   until = HelperAnchor.settingsDone, go = HelperGo.Settings),
        HelperStep(anchor = HelperAnchor.settingsMode, text = "Basic shows the tools you need most, Advanced shows all of them. Switch any time.", icon = "slider.horizontal.3"),
        HelperStep(anchor = HelperAnchor.settingsICloud, text = "iCloud: your projects, presets and fonts on all your devices. It goes to your own iCloud, never to us.", icon = "icloud"),
        HelperStep(anchor = HelperAnchor.settingsLanguage, text = "The app's language.", icon = "globe"),
        HelperStep(anchor = HelperAnchor.settingsDefaults, text = "Defaults: how new clips start out, like how long transitions and photos last. There's more lower down.", icon = "slider.horizontal.below.rectangle"),
        HelperStep(anchor = HelperAnchor.settingsSubtitles, text = "Subtitle languages: the languages BOMBOCUT makes captions in.", icon = "captions.bubble"),
        HelperStep(anchor = HelperAnchor.settingsDone, text = "Tap Done to close Settings.", icon = "checkmark", untilGone = HelperAnchor.settingsDone),
    )

    /** A panel the step before opened: the user works in it, the guide goes on when it closes. */
    private fun panel(text: String, icon: String) =
        HelperStep(HelperAnchor.editorPanel, text, icon = icon, optional = true, untilGone = HelperAnchor.editorPanel)

    /** Something inside the open panel. `tryIt`: the user plays with it, then Next. `until` / `untilGone`: done
     *  once the user did it. `taps`: tapping it is the step. `go`: "Take me there" opens the panel again. */
    private fun inside(anchor: String, text: String, icon: String, tryIt: Boolean = false, until: String? = null,
                       untilGone: String? = null, taps: List<String>? = null, go: HelperGo? = null, optional: Boolean = false) =
        HelperStep(anchor, text, icon = icon, until = until, missing = "Open the panel again, I'll carry on.",
            taps = taps ?: emptyList(), go = go, optional = optional, untilGone = untilGone, tryIt = tryIt)

    /** The panel's check closes it. */
    private fun closePanel(text: String = "Tap the check to close the panel.") =
        HelperStep(HelperAnchor.editorPanelDone, text, icon = "checkmark", optional = true, untilGone = HelperAnchor.editorPanel)

    /** A text of the user's own, then selected: the start of the text parts of Keyframes and Tracking. */
    private val addText: List<HelperStep> = listOf(
        HelperStep.selectNothing,
        HelperStep(anchor = HelperAnchor.tool("Text"), text = "Now the same on a text: tap Text.", icon = "textformat"),
        panel("Type a word if you like, then tap the check.", icon = "textformat"),
        HelperStep.select("layer", until = HelperAnchor.tool("Composite"))!!,
    )

    /** A tool to look at (Next): it's there, this is what it does. Skipped when the tool isn't in this bar. */
    private fun look(tool: String, text: String, icon: String) =
        HelperStep(HelperAnchor.tool(tool), text, icon = icon, taps = emptyList(), optional = true)

    val all: List<HelperGuide> = listOf(
        HelperGuide(id = "welcome", title = "Tour of the home screen", icon = "hand.wave",
                    keywords = "home screen tour welcome hello first menu storage settings domovska uvodni obrazovka prohlidka uvod ahoj vitej poprve menu uloziste nastaveni",
                    steps = listOf(
                        HelperStep(anchor = HelperAnchor.homeHelp, text = "Hi, I'm Bombo! I'll show you around. Tap only what I point at, I'll lead the way.", icon = "hand.wave", taps = listOf()),
                        HelperStep(anchor = HelperAnchor.homeNew, text = "Every video starts here: pick your clips from Photos, or from Files.", icon = "plus.rectangle.on.rectangle", taps = listOf()),
                        HelperStep(anchor = HelperAnchor.homeProjects, text = "Your projects. Tap one to keep editing, hold it to rename, duplicate, share or delete it.", icon = "film.stack", taps = listOf(), optional = true),
                    ) + storageWalk + settingsWalk + listOf(
                        HelperStep(anchor = HelperAnchor.homeHelp, text = "Stuck? Tap the magnifying glass: I have a tour for every part of the app, and you can ask me.", icon = "magnifyingglass", taps = listOf()),
                        HelperStep(anchor = HelperAnchor.homeProjects, text = "Now open a project: tap it.", icon = "film.stack",
                                   until = HelperAnchor.editorTimeline, optional = true),
                        HelperStep(anchor = HelperAnchor.editorHelp, text = "This is the editor. Tap the magnifying glass here any time for the editor tour. Have fun editing!", icon = "magnifyingglass",
                                   taps = listOf(), `when` = HelperAnchor.editorTimeline),
                    ),
                    skippable = true),
        HelperGuide(id = "tour", title = "Tour of the editor", icon = "sparkles",
                    keywords = "start begin basics overview editor tour prohlidka zaklady editor zacatek jak zacit",
                    steps = listOf(
                        HelperStep.openProject,
                        HelperStep(anchor = HelperAnchor.editorPreview, text = "This is your video. Everything you change shows here right away.", icon = "play.rectangle"),
                        HelperStep(anchor = HelperAnchor.editorPlay, text = "Play and pause. Tap Play to try it.", icon = "play.fill"),
                        HelperStep(anchor = HelperAnchor.editorClips, text = "Your clips, one after another. Swipe them sideways to move through the video.", icon = "film", gesture = HelperGesture.SWIPE),
                        HelperStep(anchor = HelperAnchor.editorTimeline, text = "Pinch the timeline with two fingers to zoom in and out.", icon = "arrow.up.left.and.arrow.down.right", gesture = HelperGesture.PINCH),
                        HelperStep(anchor = HelperAnchor.editorAdd, text = "Right next to your clips you add more: clips, texts, pictures and music.", icon = "plus", taps = listOf()),
                        HelperStep(anchor = HelperAnchor.editorTools, text = "Tools. Select a clip and they change to tools for that clip.", icon = "slider.horizontal.3"),
                        HelperStep(anchor = HelperAnchor.editorUndo, text = "Made a mistake? Undo and Redo.", icon = "arrow.uturn.backward"),
                        HelperStep(anchor = HelperAnchor.editorExport, text = "When you're happy, Export saves the video to Photos.", icon = "square.and.arrow.up", taps = listOf()),
                        HelperStep(anchor = HelperAnchor.editorHelp, text = "Need me again? I'm right here, with a tour for every part of the editor.", icon = "magnifyingglass"),
                    ),
                    practice = true),
        HelperGuide(id = "newProject", title = "Start a new project", icon = "plus.rectangle.on.rectangle",
                    keywords = "new project import clips photos files novy projekt import klipy fotky soubory",
                    steps = listOf(
                        HelperStep(anchor = HelperAnchor.homeNew, text = "Where are your clips? Tap Photos, or Files for clips in the Files app or on a drive.",
                                   icon = "photo.on.rectangle",
                                   taps = listOf(HelperAnchor.homePhotos, HelperAnchor.homeFiles)),
                        HelperStep(anchor = null, text = "Pick your clips in the order you want them and add them. Then name the project, or keep the name I suggest.",
                                   icon = "hand.tap", until = HelperAnchor.editorTimeline, redo = HelperAnchor.homeNew),
                    )),
        HelperGuide(id = "cutting", title = "Cutting and trimming", icon = "scissors",
                    keywords = "split cut trim shorten move reorder delete zoom timeline gestures scissors rozdelit strih stribnout zkratit trimovani posunout presunout smazat zoom gesta nuzky rozstrihnout",
                    steps = listOf(
                        HelperStep.openProject,
                        HelperStep(anchor = HelperAnchor.editorTimeline, text = "Pinch the timeline with two fingers to zoom in, so you can cut exactly.", icon = "arrow.up.left.and.arrow.down.right", gesture = HelperGesture.PINCH),
                        HelperStep(anchor = HelperAnchor.editorTimeline, text = "Swipe the timeline until the white line sits where you want the cut.", icon = "arrow.left.and.right", gesture = HelperGesture.SWIPE),
                        HelperStep.selectClip,
                        HelperStep(anchor = HelperAnchor.tool("Split"), text = "Tap Split. The clip is cut in two at the white line.", icon = "scissors"),
                        HelperStep(anchor = HelperAnchor.editorTrim, text = "The lime edges of a selected clip trim it. Drag this edge to make the clip shorter or longer.",
                                   icon = "arrow.left.and.right", missing = "Swipe the timeline to the lime edge of the selected clip, or tap a clip first.", gesture = HelperGesture.SWIPE,
                                   seek = HelperAnchor.editorTimeline),
                        // Slide (a roll edit): hold the handle still, then drag (TimelineView.handleGesture)
                        HelperStep(anchor = HelperAnchor.editorTrim, text = "Slide: hold the lime edge still for a moment, then drag. The cut moves: this clip gets longer, the next one shorter, and the video stays the same length.",
                                   icon = "arrow.left.and.right.square", missing = "Swipe the timeline to the lime edge of the selected clip, or tap a clip first.", gesture = HelperGesture.HOLD,
                                   seek = HelperAnchor.editorTimeline),
                        HelperStep(anchor = HelperAnchor.editorClips, text = "To move a clip, hold it, then drag it where you want it.", icon = "hand.draw", gesture = HelperGesture.HOLD),
                        HelperStep(anchor = HelperAnchor.editorDelete, text = "The red bin deletes what's selected.", icon = "trash", optional = true),
                        look("Duplicate", "Duplicate makes a copy of the clip right after it.", icon = "plus.square.on.square"),
                        look("Copy as overlay", "Copy as overlay puts a muted copy on a layer above. Dragging a selected clip up does the same.", icon = "square.on.square.dashed"),
                        look("Disable", "Disable turns the clip off: it keeps its place but shows and plays nothing.", icon = "eye.slash"),
                        HelperStep(anchor = HelperAnchor.editorUndo, text = "Cut something you wanted? Undo brings it back, as many steps as you need.", icon = "arrow.uturn.backward"),
                    ),
                    practice = true),
        HelperGuide(id = "transitions", title = "Transitions", icon = "circle.lefthalf.filled",
                    keywords = "transition crossfade fade dissolve cut black prolnuti prechod prechody stmivani z cerne do cerne strih",
                    steps = listOf(
                        HelperStep.openProject,
                        HelperStep.selectNothing,
                        HelperStep(anchor = HelperAnchor.editorCut, text = "Between two clips sits a round button. Tap it and the transitions open. Pick one, or leave None.",
                                   icon = "circle.lefthalf.filled", until = HelperAnchor.editorPanel,
                                   missing = "Transitions need Advanced mode (Settings) and two clips. Then, with nothing selected, a round button sits on every cut.",
                                   seek = HelperAnchor.editorTimeline),
                        inside(HelperAnchor.panelTransitions, "Tap a transition to put it on this cut. The video plays the cut right away.",
                               icon = "hand.tap", until = HelperAnchor.panelTransitionOn),
                        inside(HelperAnchor.panelTransitions, "Try a few more. The heart keeps one in Favorites, Fine-tune on a tile changes how it moves.",
                               icon = "heart", tryIt = true),
                        inside(HelperAnchor.panelTransitionLength, "Length: drag it to make the transition shorter or longer. Lower down, Apply to puts it on all cuts or the ones you pick.",
                               icon = "timer", tryIt = true, optional = true),
                        closePanel(),
                        HelperStep.selectNothing,
                        HelperStep(anchor = HelperAnchor.editorFadeIn, text = "The half button at the very start opens the way in from black, the one at the end the way out to black. White means a transition is on.",
                                   icon = "circle.righthalf.filled", taps = listOf(), optional = true, seek = HelperAnchor.editorTimeline),   // seek: Android only
                    ),
                    practice = true),
        HelperGuide(id = "speed", title = "Speed and time", icon = "speedometer",
                    keywords = "speed slow motion fast ramp curve freeze reverse rychlost cas zpomalit zrychlit zpomalenka krivka zmrazit pozpatku",
                    steps = listOf(
                        HelperStep.openProject,
                        HelperStep.selectClip,
                        HelperStep(anchor = HelperAnchor.tool("Speed"), text = "Tap Speed.", icon = "speedometer"),
                        inside(HelperAnchor.panelSpeedTab(0), "Constant: one speed for the whole clip. Tap it.", icon = "hand.tap",
                               until = HelperAnchor.panelSpeedConstant, taps = listOf(HelperAnchor.panelSpeedTab(0)), optional = true),
                        inside(HelperAnchor.panelSpeedConstant, "Pick a speed: under 1x is slow motion, over 1x is fast. Try a few, the clip plays.",
                               icon = "speedometer", tryIt = true),
                        inside(HelperAnchor.panelSpeedTab(1), "Curve: a speed that changes inside the clip. Tap it.", icon = "hand.tap",
                               until = HelperAnchor.panelSpeedCurve, taps = listOf(HelperAnchor.panelSpeedTab(1)), optional = true),
                        inside(HelperAnchor.panelSpeedCurve, "Drag a point up to speed up, down to slow down. Tap the line to add a point. That's a speed ramp.",
                               icon = "point.topleft.down.to.point.bottomright.curvepath", tryIt = true, optional = true),
                        closePanel("Smooth slow motion lower down makes slowed down clips fluid. Tap the check when you're done."),
                        look("Freeze", "Freeze holds the frame under the white line, like a photo in your video.", icon = "snowflake"),
                        look("Reverse", "Reverse plays the clip backwards.", icon = "backward"),
                    ),
                    practice = true),
        HelperGuide(id = "captions", title = "Captions and text", icon = "captions.bubble",
                    keywords = "captions subtitles transcribe speech text title font write titulky podtitulky prepis titulkovani text napis titulek pismo",
                    steps = listOf(
                        HelperStep.openProject,
                        HelperStep.selectNothing,
                        HelperStep(anchor = HelperAnchor.tool("Captions"), text = "Tap Captions. I talk in the first clip, so BOMBOCUT has something to write.", icon = "captions.bubble"),
                        inside(HelperAnchor.panelCaptionsLanguage, "Pick the language people speak. In my clip I speak the app's language.",
                               icon = "globe", tryIt = true, optional = true),
                        inside(HelperAnchor.panelCaptionsGenerate, "Tap Generate captions. BOMBOCUT listens right on your phone, it takes a moment.",
                               icon = "captions.bubble.fill", until = HelperAnchor.panelCaptionsTabs),
                        inside(HelperAnchor.panelCaptionsTabs, "Your captions! Text fixes words, Style changes the look, Translate makes another language, Presets are ready-made looks. Try them.",
                               icon = "captions.bubble", tryIt = true),
                        closePanel(),
                        HelperStep.selectNothing,
                        HelperStep(anchor = HelperAnchor.tool("Text"), text = "Now a text of your own: tap Text.", icon = "textformat"),
                        panel("Type your text. Font, color and animation are right here. Tap the check when you're done.", icon = "textformat"),
                        HelperStep(anchor = HelperAnchor.editorPreview, text = "On the video, drag a text to move it and pinch it to make it bigger.", icon = "hand.draw"),
                    ),
                    practice = true),
        HelperGuide(id = "sound", title = "Sound and music", icon = "music.note",
                    keywords = "music song audio sound voiceover volume fades beats silence hudba pisnicka zvuk audio komentar hlasitost slabnuti beaty ticho",
                    steps = listOf(
                        HelperStep.openProject,
                        HelperStep.selectNothing,
                        look("Add sound", "Add sound puts in a song from Files, or the sound of a video from Photos.", icon = "music.note"),
                        look("Sound library", "The Sound library in the tools: music and sounds that come with BOMBOCUT.", icon = "music.note.list"),
                        look("Voiceover", "Voiceover records your voice while the video plays.", icon = "mic.fill"),
                        look("Auto Mix", "Auto Mix sets the volumes for you: the music goes down while someone speaks.", icon = "music.note"),
                        look("Remove silence", "Remove silence cuts out the quiet parts of your clips.", icon = "waveform.path.badge.minus"),
                        HelperStep(anchor = HelperAnchor.editorSounds, text = "Tap a sound or song on the timeline to select it.", icon = "hand.tap",
                                   until = HelperAnchor.tool("Fades"), optional = true),
                        look("Volume", "Volume: louder or quieter.", icon = "speaker.wave.2"),
                        look("Fades", "Fades: the sound comes in and goes out softly.", icon = "waveform.path"),
                        look("Beats", "Beats finds the beat of the song, so your cuts can land on it.", icon = "metronome"),
                        look("Autotune", "Autotune snaps a voice onto the notes of a key. It's lime while it's on.", icon = "music.mic"),
                    ),
                    practice = true),
        HelperGuide(id = "look", title = "Look: adjust, filters, effects", icon = "camera.filters",
                    keywords = "filter look color grade lut adjust effect shake vhs blur filtr barvy barevne korekce vzhled upravy efekt tres vhs rozmazani",
                    steps = listOf(
                        HelperStep.openProject,
                        HelperStep.selectClip,
                        HelperStep(anchor = HelperAnchor.tool("Filters"), text = "Tap Filters.", icon = "camera.filters"),
                        panel("Pick a look. Your own .cube LUTs go in here too. Tap the check when you're done.", icon = "camera.filters"),
                        HelperStep(anchor = HelperAnchor.tool("Adjust"), text = "Now Adjust: light, color and effects by hand. Tap Adjust.", icon = "slider.horizontal.3",
                                   optional = true),
                        inside(HelperAnchor.panelAdjustTab(0), "Adjust has three tabs. Start with Basic: tap it.", icon = "hand.tap",
                               until = HelperAnchor.panelAdjustIn(0), taps = listOf(HelperAnchor.panelAdjustTab(0)), optional = true),
                        inside(HelperAnchor.panelAdjustParams, "Basic: light and color. Tap what to change, like Exposure, Contrast or Temp. Swipe the row for more.",
                               icon = "sun.max", tryIt = true, optional = true),
                        inside(HelperAnchor.panelAdjustSlider, "Drag the slider to change it. Double tap it to go back to zero.",
                               icon = "slider.horizontal.3", tryIt = true, optional = true),
                        inside(HelperAnchor.panelAdjustTab(1), "Now Advanced: tap it.", icon = "hand.tap",
                               until = HelperAnchor.panelAdjustIn(1), taps = listOf(HelperAnchor.panelAdjustTab(1)), optional = true),
                        inside(HelperAnchor.panelAdjustAdvanced, "Curves bend the light of shadows, midtones and highlights. HSL changes one color at a time. Try both.",
                               icon = "chart.line.uptrend.xyaxis", tryIt = true, optional = true),
                        inside(HelperAnchor.panelAdjustTab(2), "And Effects: tap it.", icon = "hand.tap",
                               until = HelperAnchor.panelAdjustIn(2), taps = listOf(HelperAnchor.panelAdjustTab(2)), optional = true),
                        inside(HelperAnchor.panelAdjustParams, "Effects: clarity, texture, bloom, halation, vignette and grain. Pick one and drag its slider.",
                               icon = "sparkles", tryIt = true, optional = true),
                        inside(HelperAnchor.panelKeys, "The diamond on the left: with it, any of these values can change over time. The Keyframes guide shows how.",
                               icon = "diamond", optional = true),
                        closePanel(),
                        look("Crop", "Crop cuts away the edges, as a rectangle, an ellipse or your own shape: in Curve, draw around something with one finger and drag its points. It snaps to the center and the edges.", icon = "crop"),
                        HelperStep(anchor = HelperAnchor.tool("Effects"), text = "Now tap Effects.", icon = "wand.and.rays"),
                        panel("Tap effects to put them on, they stack. Tap one again to take it off. Fine-tune on a tile opens its settings. With two or more, Order changes their order, and Apply to puts them on other clips. Tap the check when you're happy.", icon = "wand.and.rays"),
                    ),
                    practice = true),
        HelperGuide(id = "keyframes", title = "Keyframes", icon = "diamond",
                    keywords = "keyframe keyframes animate animation move over time diamond zoom in out klicovy snimek klicove snimky keyframy animace pohyb v case kosoctverec diamant priblizeni",
                    steps = listOf(
                        HelperStep.openProject,
                        HelperStep.selectClip,
                        HelperStep(anchor = HelperAnchor.editorKey, text = "Keyframes make things change over time. The diamond next to Play saves how the clip looks at the white line. Tap it.",
                                   icon = "diamond", until = HelperAnchor.editorKeyHere, missing = "The diamond shows in Advanced mode (Settings), with a clip selected.", taps = listOf()),
                        HelperStep(anchor = HelperAnchor.editorTimeline, text = "Swipe the timeline a little, so the white line moves on inside the same clip.",
                                   icon = "arrow.left.and.right", gesture = HelperGesture.SWIPE, untilGone = HelperAnchor.editorKeyHere),
                        HelperStep(anchor = HelperAnchor.editorPreview, text = "Now just pinch the video to make it bigger. No need to tap the diamond: the change makes the second keyframe by itself.",
                                   icon = "arrow.up.left.and.arrow.down.right", until = HelperAnchor.editorKeyTwo, gesture = HelperGesture.PINCH),
                        HelperStep(anchor = HelperAnchor.editorClips, text = "The diamonds on the clip are its keyframes. In between, the clip blends smoothly from one to the other. Tap a diamond to jump to it.",
                                   icon = "diamond", taps = listOf(), tryIt = true),
                        HelperStep(anchor = HelperAnchor.editorPlay, text = "Tap Play and watch the clip grow.", icon = "play.fill"),
                        HelperStep(anchor = HelperAnchor.tool("Adjust"), text = "Every panel with the diamond on its left can change over time too: Adjust, Transform, Crop, and the panel of a text or picture. Tap Adjust.",
                                   icon = "slider.horizontal.3"),
                        inside(HelperAnchor.panelKeys, "Here it is. The arrows jump to the previous and next keyframe. Try them.", icon = "diamond", tryIt = true),
                        inside(HelperAnchor.panelAdjustSlider, "Move the slider. On a keyframe it changes that keyframe, anywhere else it adds a new one.",
                               icon = "slider.horizontal.3", tryIt = true, optional = true),
                        inside(HelperAnchor.panelKeyHere, "A lime diamond means you're on a keyframe. Tap it to delete that keyframe.", icon = "trash",
                               untilGone = HelperAnchor.panelKeyHere, taps = listOf(HelperAnchor.panelKeyHere), optional = true),
                        closePanel(),
                    ) + addText + listOf(
                        HelperStep(anchor = HelperAnchor.editorKey, text = "Tap the diamond: the text's first keyframe.", icon = "diamond",
                                   until = HelperAnchor.editorKeyHere, taps = listOf()),
                        HelperStep(anchor = HelperAnchor.editorTimeline, text = "Swipe the timeline a little again.",
                                   icon = "arrow.left.and.right", gesture = HelperGesture.SWIPE, untilGone = HelperAnchor.editorKeyHere),
                        HelperStep(anchor = HelperAnchor.editorPreview, text = "Just drag the text to another spot on the video. The second keyframe comes by itself.",
                                   icon = "hand.draw", until = HelperAnchor.editorKeyTwo, gesture = HelperGesture.SWIPE),
                        HelperStep(anchor = HelperAnchor.editorPlay, text = "Play it: the text glides from one spot to the other.", icon = "play.fill"),
                    ),
                    practice = true),
        HelperGuide(id = "tracking", title = "Tracking", icon = "scope",
                    keywords = "track tracking follow subject pin stick motion tracking sledovani sledovat objekt pripnout prilepit pohyb",
                    steps = listOf(
                        HelperStep.openProject,
                        HelperStep.selectClip,
                        HelperStep(anchor = HelperAnchor.tool("Track"), text = "Tracking follows something that moves, like the white ball. Tap Track.", icon = "scope"),
                        HelperStep(anchor = HelperAnchor.editorPreview, text = "Draw a box around the white ball with your finger, or just tap it.",
                                   icon = "hand.draw", until = HelperAnchor.panelTrackReady),
                        inside(HelperAnchor.panelTrackMethod, "Fast is quick and good with people. Precise follows flat, textured things.",
                               icon = "hare", optional = true),
                        inside(HelperAnchor.panelTrackStart, "Tap Start tracking. I'll follow the ball through the whole clip.", icon = "scope",
                               until = HelperAnchor.panelTrackFollow),
                        inside(HelperAnchor.panelTrackFollow, "Done! Follow picks what the picture does with the ball. Try the options.",
                               icon = "scope", tryIt = true),
                        closePanel(),
                        HelperStep(anchor = HelperAnchor.editorPlay, text = "Play it: the picture follows the ball.", icon = "play.fill"),
                    ) + addText + listOf(
                        HelperStep(anchor = HelperAnchor.tool("Track"), text = "A text can stick to the ball too. Tap Track.", icon = "scope"),
                        inside(HelperAnchor.panelPinSelect, "Tap Select point.", icon = "viewfinder", until = HelperAnchor.panelTrackStart,
                               taps = listOf(HelperAnchor.panelPinSelect)),
                        HelperStep(anchor = HelperAnchor.editorPreview, text = "Tap the white ball on the video: that's the spot the text sticks to.",
                                   icon = "hand.tap", until = HelperAnchor.panelTrackReady),
                        inside(HelperAnchor.panelTrackStart, "Tap Start tracking.", icon = "scope", until = HelperAnchor.panelPinFollow),
                        inside(HelperAnchor.panelPinFollow, "The text sticks to the ball now. Follow picks if it moves, turns and grows with it.",
                               icon = "scope", tryIt = true),
                        closePanel(),
                        HelperStep(anchor = HelperAnchor.editorPlay, text = "Play it and watch the text ride the ball.", icon = "play.fill"),
                    ),
                    practice = true),
        HelperGuide(id = "export", title = "Export and sharing", icon = "square.and.arrow.up",
                    keywords = "export save share render quality 4k ulozit export sdilet vyrenderovat kvalita",
                    steps = listOf(
                        HelperStep.openProject,
                        HelperStep(anchor = HelperAnchor.editorExport, text = "Export is at the top right. Tap it.", icon = "square.and.arrow.up",
                                   until = HelperAnchor.exportStart, go = HelperGo.Export),
                        HelperStep(anchor = HelperAnchor.exportPresets, text = "Pick the quality: the same as your first clip, or Full HD or 4K at 30 or 60 fps.", icon = "dial.medium"),
                        HelperStep(anchor = HelperAnchor.exportStart, text = "Export saves the video to Photos, from there you share it anywhere. Tap it when you're ready.", icon = "square.and.arrow.up"),
                    ),
                    practice = true),
        HelperGuide(id = "settings", title = "Settings", icon = "gearshape",
                    keywords = "settings language basic advanced mode icloud defaults nastaveni jazyk zakladni pokrocily rezim icloud vychozi",
                    steps = settingsWalk),
        HelperGuide(id = "storage", title = "Storage and free space", icon = "internaldrive",
                    keywords = "storage space full memory clean delete models uloziste misto plny pamet uklidit smazat modely",
                    steps = storageWalk),
    )

    /** The app has the gear (its mark showed up once): without Settings their guide isn't offered. */
    var settings by mutableStateOf(false)

    /** The guides the user can pick. */
    val offered: List<HelperGuide> get() = if (settings) all else all.filter { it.id != "settings" }

    /** Guides that fit the words typed, best first (all of them for an empty query). Accents, case and Czech
     *  endings don't matter (`HelperSearch`). */
    fun search(query: String, loose: Boolean = false): List<HelperGuide> {
        val words = HelperSearch.words(query)
        if (words.isEmpty()) return if (query.isBlank()) offered else emptyList()
        return offered.mapNotNull { g ->
            HelperSearch.score(words, title = loc(g.title) + " " + g.title, body = g.keywords, loose = loose)?.let { g to it }
        }.sortedByDescending { it.second }.map { it.first }
    }
}
