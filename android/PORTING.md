# BOMBOCUT Android: port ledger

The iPhone app is the reference. Every Swift file gets a row: its Kotlin twin, the iOS commit the Kotlin
matches, and its status. When an iOS file changes after that commit, `git diff <commit> -- <swift file>`
is what the Android twin still needs. Plan: `strih/android-plan.md` (Project doc).

iOS base: ad3827a (1.3 with Beats, Remove silence, the speed-curve fix).

Status: 1:1 = same logic, parity-tested where a fixture exists. rework = Android machinery, same model.
stub = placeholder. - = not started.

| Swift | Kotlin | iOS commit | Status |
|---|---|---|---|
| App/BombocutApp.swift (Theme, Fmt, loc) | app/BombocutApp.kt | ad3827a | 1:1 (Fmt tested) |
| Model/Languages.swift (AppLanguage) | app/AppLanguage.kt | ad3827a | rework (reads the xcstrings asset) |
| Model/Languages.swift (CaptionLanguage) | model/Languages.kt | a28b16c | 1:1 (the 25 languages) |
| Engine/Speech.swift (Transcriber, SpeechEngine) | engine/Transcriber.kt | a28b16c | `words` 1:1; rework: Transformer 16 kHz mono export, sherpa-onnx (Parakeet Ultra int8), ~20 s pieces cut at quiet spots; Regenerate one line (CaptionLineSheet, Captions.replacingWords); not yet: SpellCheck, typed names |
| Engine/Speech.swift (SpellCheck) | model/SpellCheck.kt + engine/CzechWords.kt | a28b16c | applyNames, czech 1:1 (Czech dictionary = bundled word list, 49,756 words); `fix` not ported: needs per-word confidence, which sherpa-onnx's Android API doesn't give (measured harmful without it, strih/android-captions-real-test.md) |
| Engine/ModelDownload.swift + SpeechModels | engine/SpeechModel.kt + engine/SpeechDownload.kt | a28b16c | rework: HTTPS Range resume, size + SHA-256 per file, own GitHub release first (Hugging Face fallback); one app-wide download with pause / resume / delete, mobile-data question |
| Editor/CaptionsSheet.swift (generate page) | editor/CaptionsSheet.kt | 71fe979 | rework: language, names, Generate / Generate again (replace warning) / the new track, phases, cancel, Captions for this clip (listens to it only, the track picked by chips); not yet: Selected clips (pick mode), Translate (Apple Translation framework, not ported) |
| Editor/CaptionsSheet.swift (editor: Text, Style, Presets) | editor/CaptionsPanel.kt | 71fe979 | rework, one panel everywhere: Text (type, hear again, delete per line, Edit text scrolls to and types in the line), Style (Layout: lines, characters, commas, natural breaks, behind subject; Font: font, size, letter / line spacing, caps; Color; Outline; Shadow; Box; Animation), Presets (apply, Save, hold: update / delete), Regenerate, a chip per track; the playhead goes to a line shown in full for Style / Presets; not yet: app fonts (FontMenu), eyedropper / spectrum, live animation tiles, preview of an animation on tap, the wheel's live recut, Translate tab |
| Editor/CaptionTrackPicker.swift | editor/CaptionsSheet.kt (CaptionTrackChips) + model/CaptionEdits.kt (captionTrackName) | 71fe979 | rework: chips on the generate page instead of a card over the picture, same notes |
| Editor/CaptionAnimTile.swift | editor/CaptionsPanel.kt (AnimTile) | a6dae6e | stub: still tile (sample in your font and colors, the name), no live loop |
| Home/HomeView.swift | home/HomeView.kt | fa5f1a1 | partly: trial pill, new project from videos and photos, list, sort, rename, share / open .bbc, delete; About / Storage / Settings in the top bar (not yet: iCloud rows, select several, naming a new project, import checklist and ball game) |
| Home/StorageView.swift | home/StorageView.kt | fa5f1a1 | rework: junk first with Clean up all (temporary files, unused videos, caches = pictures of stills), Automatic Captions model, kept media and projects (no iCloud, voice model, translation packs yet) |
| Model/Models.swift | model/Models.kt + model/Project.kt | ad3827a | 1:1 (parity: timing.json, projects.json); ClipTransform with every 1.3.1 value (stretch, anchor, 3D, written only when set) and Clip.desqueeze at 20653a3 |
| Model/Models.swift ClipTransform geometry + TransformEdits.swift anchor math + FrameCompositor.placement | model/Placement.kt | 20653a3 | 1:1 (PlacementTest): Affine (CGAffineTransform), anchorPoint / picture / onCanvas / anchorOnCanvas / moved(by:) / withAnchor / anchored, ClipPlacement.sourceToCanvas, applyLook, toggleKeyframe, fitClip's fill fold |
| Engine/FrameCompositor.swift (clipImage, place, cropped, CropShapeMask ellipse) | engine/ClipPicture.kt | 20653a3 | rework as one GL shader per clip: crop (rectangle with softness and corners, ellipse with feather / invert), fit / fill, de-squeeze, mirror, stretch, scale and turn around the anchor, keyframes at the frame's source time, in / out animation, opacity, over the project background; both the single roll and the A / B rolls. Not yet: drawn curve crop, 3D turn, stabilization, tracking, AutoZoom, Spin, subject mask, the faint picture around the crop while editing |
| Editor/CropSheet.swift + TransformSheet.swift (Transform, Crop tabs) | editor/TransformSheet.kt + editor/TransformEdits.kt | 20653a3 | main-track clips: mirror, position, scale, stretch (linked), rotation, anchor, de-squeeze, keyframe add / remove / previous / next in the panel, reset per tab; crop Rectangle (sliders for the sides, softness, corners) and Ellipse (position, size, feather, invert). Values commit when the finger lifts. Not yet: 3D tab, Spin, Curve crop, typing a value, Apply to, the preview handles (crop edges, crosshair), Stacks and layers |
| Editor/Sheets.swift (CanvasSheet, BackgroundSheet) | editor/TransformSheet.kt | 20653a3 | 1:1 shapes row; background: swatches plus hue / saturation / brightness (iOS: the full color menu) |
| Home/Onboarding.swift (TrialPill) | home/TrialPill.kt | fa5f1a1 | 1:1 (days left with Czech plurals via app/Plural.kt, expired card with Buy / Restore); no beta card |
| Home/Onboarding.swift (OnboardingView) + Home/LanguageSetupView.swift | home/Onboarding.kt | fa5f1a1 | welcome + app language, caption languages + model card (Download now / Later), then the paywall; not yet: Basic / Advanced, iCloud pages, the meme; debug builds skip it unless `--ez onboarding true` |
| Home/UIMode.swift (SettingsView) + Home/DefaultsSettings.swift | home/SettingsView.kt | fa5f1a1 | app language (switches every text live), Defaults 1:1 (steps: Defaults.stepped, tested), Battery saver, Subtitle languages; not yet: Interface (Basic / Advanced), iCloud, Quick menu, Smooth playback, Sound |
| Home/AboutView.swift | home/AboutView.kt | fa5f1a1 | version, feedback mail, restore, privacy + policy link, credits for what Android uses (sherpa-onnx, Media3) |
| Engine/PowerSaver.swift | engine/PowerSaver.kt | fa5f1a1 | 1:1 (same key, under 6.5 GB on by itself, Battery Saver mode / severe heat); the preview's short side 720 / 1080 |
| Engine/Speech.swift (Prefs) + Languages.swift suggestedSet | model/CaptionPrefs.kt | fa5f1a1 | 1:1 (same key `captionLanguages`; the country from the phone's region, no store country); CaptionsSheet doesn't read it yet |
| Engine/StillVideo.swift | model/StillVideo.kt + engine/StillMaker.kt + engine/StillClip.kt | fa5f1a1 | same stored clip (still = true, 60 s 1 fps still video in Media/, 2 s or Settings > Photo length); made with Transformer from the picture; Android plays the picture (kept in no_backup/Stills, taken from the video for iPhone stills) as a Media3 image input at the project's frame rate |
| Editor/EditorModel.swift (freezeFrame) | editor/FreezeFrame.kt + model/Freeze.kt | fa5f1a1 | 1:1 (OPTION_CLOSEST frame, between the halves or at the ends, look / fill / mask, silent, Stack keyframes move; tested) |
| Import/LegacyImport.swift (ImportedFiles, checkPicked) | model/ImportedFiles.kt + home/MediaImport.kt | fa5f1a1 | 1:1 memory (name, size, change date; newest 3000), "already in BOMBOCUT" skip / use again, for Photos and Files; old camera formats not converted |
| Home/MediaPicker.swift + Home/ImportWait.swift | (system pickers) | | - (Android's photo picker and Files; no checklist, no ball game) |
| Model/Look.swift | model/Look.kt | ad3827a | 1:1 data + math (LookState for the compositor comes with the look engine) |
| Model/Motion.swift | model/Motion.kt | ad3827a | 1:1 |
| Model/Overlay.swift | model/Overlay.kt + Project.kt (rows) + LayerEdits.kt (placeNewOverlay) | 1.3.2 | 1:1 incl. `disabled`, placeNewOverlay; not yet: moveOverlay |
| Model/Anim.swift | model/Anim.kt | ad3827a | 1:1 |
| Model/Audio.swift | model/Audio.kt | 1.3.2 | Fade, AudioItem 1:1 (with `disabled`, `beatNote`); AudioExtract: rework (a sound from a video reads the video file itself, no m4a; not for speed-curve clips yet) |
| Model/Captions.swift | model/Captions.kt + Color.kt + CaptionCutter.kt + CaptionEdits.kt + Remap.kt | 71fe979 | 1:1: data (disabled lines and tracks), cutter, recut (off lines stay off), splitCue, mergeCue, previous / next, restyle, replaceWords, CaptionPrefs, TemplateStore (caption-templates.json, seeded once), remap (CaptionEditsTest) |
| Model/Stack.swift | model/Stack.kt + Project.kt | ad3827a | 1:1 |
| Model/Filter.swift | model/Filter.kt + model/FilterLibrary.kt | fa5f1a1 | 1:1: stored types, FilterLibrary (same ids and names), FilterLooks formulas, CubeLUT (.cube 3D / 1D / domains), LUTLibrary (imported LUTs as .cube text in files/LUTs, id "lut:<file>"), MyFilterStore (my-filters.json); FilterTest; Apple Log LUTs copied from Bombocut/Resources into assets/luts at build |
| Model/FilterFolders.swift | model/FilterFolders.kt | fa5f1a1 | 1:1 (same UserDefaults keys and JSON text: filterFolders, filterCategories) |
| Engine/FilterRenderer.swift | engine/FilterRenderer.kt + engine/ClipColor.kt + engine/ColorTimeline.kt | fa5f1a1 | colors 1:1 (LUT trilinear, strength mix, saved looks through LookMath), `effects` / `merged` 1:1; rework: Adjust + filter baked into one 33-point LUT (LookColor.cube), Media3 ColorLut when nothing moves, own GL shader mixing two LUTs when Adjust has color keyframes (8 samples between keyframes, easing exact); parity: FilterParityTest against shared/parity/filters.json (ParityFixtures.testWriteFilters, not written yet); not yet: the filter's grain / vignette / halation (film effects not drawn on Android) |
| Editor/FiltersSheet.swift | editor/FiltersSheet.kt | fa5f1a1 | rework: tiles with the frame at the playhead, Mine / Liked / All / Apple Log / your categories (rename, delete), Import (.cube, several at once, asks the category), tap / tap again / double tap like iOS, strength, Reset, Remove LUT, Delete filter, All clips / All overlays; hold a filter for Liked and Put it in (iOS drags it onto a category); for clips and video layers; not yet: film effect sliders, saved filters' own sliders, Pick clips, pictures, Stacks, adjustment layers |
| Model/ChromaKey.swift | model/ChromaKey.kt | ad3827a | 1:1 |
| Model/Pin.swift | model/Pin.kt | ad3827a | stored types; PinPath math with tracking |
| Model/SafeZone.swift | model/SafeZone.kt | | - |
| Model/FrameGuides.swift | model/FrameGuides.kt | | - |
| Model/Defaults.swift | model/Defaults.kt + app/PrefsSettings.kt | fa5f1a1 | 1:1, Settings > Defaults screen (QuickAction with the editor) |
| Model/FontCatalogData.swift | model/FontCatalogData.kt | | - |
| Model/ProjectFile.swift | model/ProjectFile.kt | | - |
| Model/Storage.swift | model/Storage.kt + home/MediaImport.kt | fa5f1a1 | rework: same folders and JSON; photos become still clips (makeClips); cleanupMedia(keepRecent) |
| Engine/SpeechCleanup.swift (SpeechFX) | model/Speech.kt | ad3827a | stored settings 1:1; engine: rework |
| Engine/Beats.swift (BeatDetector) | engine/Beats.kt | | - |
| Engine/Silence.swift | engine/Silence.kt | | - |
| Editor/EditEffort.swift | editor/EditEffort.kt | | - |
| Editor/EditorModel.swift | editor/EditorModel.kt | ad3827a | part 1: undo / redo, split, delete, duplicate, move, ripple trim, speed, volume, adjust; fitClip / fitAll / resetTransform / keyframes / crop / canvas / background in editor/TransformEdits.kt (20653a3) |
| Editor/EditorModel.swift (captions) | editor/CaptionEditing.kt + EditorModel.kt (startCaptions scope, pickCaptionTrack) | fa5f1a1 | splitCaption, mergeCaption by the playhead or a tap on a neighbour, toggle one line off, resetCaptionPlacement, delete one line / the whole track, tapCaption (picks the track, playhead to the line), cueTiming (move / trim a line in its lane), snapping to caption edges (snapped), openClipCaptions, the scoped run (other clips silent, lines outside kept); not yet: whole-track Disable (Android picks lines, not the track), cueToText, moveClipCaptions, merge ignores the playhead while playing |
| Engine/CompositionBuilder.swift | engine/CompositionBuilder.kt | ad3827a | rework on Media3: clips, speed curves, pitch, volume / fades, fit / fill, sound items (audio sequences), transitions as A / B rolls through the compositor (every iOS shape, handles, sound crossfade; Pop on top via roll choice), video layers as their own compositor inputs (placement, keyframes, in / out animations, speed / curve, volume); video inputs never use Media3 gaps (black filler clip); disabled clips black and silent, disabled layers and sounds left out (engine/ClipOff.kt); not yet: video layers' look / crop / mask / blend mode / z-order among picture and text layers, motion blur in transitions, clips' own in / out animations (way in from / out to black) |
| Engine/EffectsRenderer.swift (color) | engine/LookMath.kt + ClipColor.kt | ad3827a | 1:1 math as a 33-point LUT (with the filter, following keyframes, ClipColor; LookLut.kt unused now): exposure, contrast, saturation, temperature, tint, shadows, highlights match colors.json within 3 levels (4 for white balance) |
| Engine/CaptionRenderer.swift + OverlayRenderer text | engine/TextRenderer.kt + TextLayer.kt | ad3827a | rework on Canvas: size, wrap, box, outline, shadow, keyframes, in / out animations, caption fade / pop / slide, disabled layers skipped; not yet: app fonts, per-word animations, pinned texts, blend modes (the layers are one bitmap over the video: a blend needs a shader that reads the frame under it) |
| Model/Captions.swift CaptionCutter, absorbEdits, restyle | model/CaptionCutter.kt | ad3827a | 1:1, captions.json parity (130 cuts, wraps, edit-then-recut); split / merge / cueTiming have no iPhone fixture yet (hand-checked tests in CaptionEditsTest) |
| Editor/EditorModel.swift (layers, sounds, cuts) | editor/LayerTools.kt + model/LayerEdits.kt + editor/LayerSheets.kt | 1.3.2 | 1:1 (math tested, LayerEditsTest): selectionOff / toggleDisabled (clips, layers, sounds; not caption lines / tracks, Stacks), openTransitionForSelection / openTransition / openTransitionEdge, setCutTransition, cut length, applyCutToAll, setClipAnim, copyClipAsOverlay (overlay(from:at:)), extractClipAudio (rework, see Audio), slip for clips / video layers / sounds (startSlip, slipDrag, finishSlip; no first / last frame pictures in the preview yet), setAudioSpeed, Fades to all sounds, setBeats / setBeatNote, setOverlaySpeed, overlay opacity at the playhead, duplicateOverlay / duplicateAudio as iOS; not yet: Pick sounds / clips / layers (Apply to pick mode), reverseAudio, previews that play once (the playhead goes there) |
| Editor/EditorView.swift (toolbars) | editor/Toolbars.kt | 1.3.2 | layers / sounds / clip sound tools in iOS order: Transition, Composite, Volume, Speed, Slip, Duplicate, Disable; sound Fades, Speed, Beats, Slip; clip Slip, Transition, Copy as overlay, Sound from video, Volume, Disable; slip bar (✕ / ✓) |
| Editor/OverlaySheet.swift (Animation, Blend, Speed, AnimEditor) | editor/LayerPanels.kt | 1.3.2 | Animation (in / out, lengths), Blend (mode + opacity; keyframed at the playhead), Speed (log slider, ticks); not yet: Behind subject, Apply to; Text / Font / Style / Presets tabs: TextSheet |
| Editor/MotionBlurSheet.swift (ClipAnimSheet, AudioSheet, FadeSliders) | editor/LayerPanels.kt (TransitionSheet) + editor/LayerSheets.kt (SoundSheet, FadeSliders) | 1.3.2 | transition picker for a cut (every kind, length, Same on every cut), Start / End edges, clip's own way in / out; sound volume, fades, All sounds, speed; MotionBlurSheet itself: - |
| Editor/BeatsSheet.swift | editor/LayerPanels.kt (BeatsSheet) | 1.3.2 | Off / 1/1 to 1/16, BPM note, the 4-bar strip with marks and playhead (no waveform yet) |
| Editor/Sheets.swift VolumeSheet | editor/SpeedSheet.kt (clips) + LayerPanels.kt (LayerVolumeSheet) | 1.3.2 | clip volume + fades; a video layer's volume |
| Editor/TimelineView.swift (cuts, DisabledLook, slip) | editor/TimelineView.kt | 1.3.2 | TransitionMark (diagonal over the transition, a small mark on a plain cut, tap for the picker), disabled blocks faded, slip drag over the whole timeline |
| Engine/Silence.swift | engine/Silence.kt | ad3827a | 1:1 math + MediaCodec loudness, silence.json parity |
| Engine/Beats.swift BeatDetector, BeatCache | engine/BeatDetector.kt | ad3827a | 1:1 (plain FFT), beats.json parity |
| Engine/Beats.swift BeatGrid, AudioItem.timelineBeats | model/LayerEdits.kt (BeatGrid) + engine/BeatDetector.kt | 1.3.2 | 1:1 (1/1 to 1/16 marks, tested) |
| Model/ProjectFile.swift (.bbc) | model/ProjectFile.kt | ad3827a | open + share (format 1, everything inside); fonts / LUTs / light files not yet |
| App/Purchases.swift + PaywallView | app/Purchases.kt + home/Paywall.kt | ad3827a | rework on Play Billing 8.3: trial kept on the phone (Play trials are subscription-only), one-time product cz.krechler.bombocut.full |

## Notes for the JSON contract
- Swift's default JSONEncoder: dates are seconds since 2001-01-01 (Double), UUIDs upper case, CGPoint / CGSize as `[a, b]`, CGRect as `[[x, y], [w, h]]`.
- Decoding is tolerant on iOS (missing keys get defaults): Kotlin uses `ignoreUnknownKeys` and default values the same way.
- Swift `String(format:)` always writes a dot: Kotlin uses `fmt(...)` (Locale.ROOT), never plain `String.format`.

## Decode tolerance (known difference)
iOS reads many nested values with `try?` (a broken value becomes nil, the project still opens). kotlinx.serialization
fails the whole project on a broken nested value. Fine for files iOS wrote; revisit if a real project fails to open.

## Photos and freeze frames (still clips)
iOS stores a photo as a still video (`still-<UUID>.mov`, 60 s, 1 fps, no sound) and a clip with `still: true`,
`sourceDuration` 60, `outPoint` 2. Android stores exactly the same (`still-<UUID>.mp4`, made by Transformer), so
projects and .bbc files open on both phones unchanged. Playback differs: a Media3 composition makes its output frames
from its inputs, so a 1 fps video would hold texts, captions and transitions over it to one frame a second. Android
therefore plays the picture (a JPEG cache in `no_backup/Stills/<mediaFile>.jpg`, made at import, or taken from the
still video before the editor opens) as an image input at the project's frame rate. Without the picture the video
plays as it is.

