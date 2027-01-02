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
| Editor/ToolGroups.swift (tool groups, soft icon colors) | editor/ToolGroups.kt | 7f5e280 | 1:1 groups + colors (tested); Mac-only sorting not ported |
| Editor/CaptionsSheet.swift (generate page) | editor/CaptionsSheet.kt | a28b16c | rework: language, Generate / Generate again / New captions track, phases, cancel; not yet: pick clips, names, translation |
| Home/HomeView.swift | home/HomeView.kt | ad3827a | partly: list, sort, new project, rename, delete, trial pill and the week-is-over card (export only), share as .bbc from a row, Select (select all / none, delete several) (not yet: iCloud rows, import game, the speech model banner, the already-imported question) |
| Home/StorageView.swift | home/StorageView.kt | a28b16c | rework: temporary files, Automatic Captions model, kept media and projects (no iCloud, voice model, translation packs yet) |
| Model/Models.swift | model/Models.kt + model/Project.kt | ad3827a | 1:1 (parity: timing.json, projects.json) |
| Model/Look.swift | model/Look.kt | ad3827a | 1:1 data + math (LookState for the compositor comes with the look engine) |
| Model/Motion.swift | model/Motion.kt | ad3827a | 1:1 |
| Model/Overlay.swift | model/Overlay.kt + Project.kt (rows) | ad3827a | 1:1 except placeNewOverlay / moveOverlay; remapOverlays is in Remap.kt |
| Model/Anim.swift | model/Anim.kt | ad3827a | 1:1 |
| Model/Audio.swift | model/Audio.kt | ad3827a | Fade, AudioItem 1:1; extractRetimed / sound engine: rework |
| Model/Captions.swift | model/Captions.kt + Color.kt | fa38194 | data incl. 1.4 presets (8 looks, same ids), wordColors / shadowColor / boxRadius / wordBox, Bounce and Pop words, unknown animation reads as Fade; preset migration of saved templates not yet; CaptionCutter, split / merge / restyle: next |
| Model/FollowFootage.swift, Captions / Overlay / Audio remap | model/Remap.kt | a1ec1329 | 1:1, tests with the same numbers (FollowFootageTest), shared/parity/edits.json |
| Model/Stack.swift + Stack tools | model/Stack.kt + Project.kt, editor/StackEdits.kt, ClipPlacement / LookLut | ad3827a | model 1:1; make (Stack tool, taps, ✓), pick by a tap on its clips, Transform (with keyframes), Filters, Unstack, delete; the Stack's placement and look drawn on top of each clip's (StackTest). Not yet: layers in Stacks, Open stack, Stack speed / crop / mask / AutoZoom / adjust panel, one clip + layer Stacks |
| Model/Filter.swift | model/Filter.kt + FilterLooks.kt + CubeLUT.kt + engine/LookLut.kt + FiltersSheet | b0b0c78 | stored types 1:1; the 11 built-in looks as formulas (FilterLooksTest) in the clip's LUT after Adjust, strength mix; Filters panel with swatches; the 3 Apple Log looks (bundled .cube) and your own .cube LUTs (Add LUT, kept in files/LUTs, CubeLUTTest); not yet: the filters' grain / vignette / halation, your own saved looks, removing a LUT, filters on layers and Stacks |
| Model/ChromaKey.swift | model/ChromaKey.kt | ad3827a | 1:1 |
| Model/Pin.swift | model/Pin.kt | ad3827a | stored types; PinPath math with tracking |
| Model/SafeZone.swift | model/SafeZone.kt + Preview.kt | b0b0c78 | 1:1 zones (SafeZoneTest); editor pill cycles the apps, the preview darkens the covered parts; not yet: the app mock (PlatformMock), titles snapping to it, remembered choice |
| Model/FrameGuides.swift + GuidesSheet | model/FrameGuides.kt + SpeedSheet.kt GuidesSheet + Preview.kt | b0b0c78 | 1:1 guides and "Frame for" shapes (FrameGuidesTest), remembered with the iOS keys (guides, guidesOn, guideFrame, safeZone, safeZoneAlways) |
| Model/Defaults.swift | model/Defaults.kt + app/PrefsSettings.kt | ad3827a | 1:1 (QuickAction with the editor) |
| Model/FontCatalogData.swift + FontCatalog.swift | model/FontCatalogData.kt + FontCatalog.kt + engine/Fonts.kt | b0b0c78 | 1:1 data (74 families, legacy names, named cuts), files from Bombocut/Fonts at build time; imported fonts: FontLibrary row |
| Model/ProjectFile.swift | model/ProjectFile.kt | | - |
| Model/Storage.swift | model/Storage.kt + engine/ClipImport.kt | ad3827a | rework: same folders and JSON; photos as clips through StillVideo (home and the timeline's +) |
| Engine/SpeechCleanup.swift (SpeechFX) | model/Speech.kt | ad3827a | stored settings 1:1; engine: rework |
| Engine/Beats.swift (BeatDetector) | engine/Beats.kt | | - |
| Engine/Silence.swift | engine/Silence.kt | | - |
| Editor/EditEffort.swift | editor/EditEffort.kt | | - |
| Editor/EditorModel.swift | editor/EditorModel.kt | ad3827a | part 1: undo / redo, split, delete, duplicate, move, ripple trim, speed, volume, adjust |
| Engine/CompositionBuilder.swift | engine/CompositionBuilder.kt | ad3827a | rework on Media3: clips, speed curves, pitch, volume / fades, fit / fill, sound items (audio sequences), transitions as A / B rolls through the compositor (every iOS shape, handles, sound crossfade; Pop on top via roll choice), video layers as their own compositor inputs (placement, keyframes, in / out animations, speed / curve, volume); video inputs never use Media3 gaps (black filler clip); not yet: video layers' look / crop / mask / blend mode / z-order among picture and text layers, motion blur in transitions |
| Engine/EffectsRenderer.swift (color) | engine/LookMath.kt + LookLut.kt | ad3827a | 1:1 math as a 33-point LUT: exposure, contrast, saturation, temperature, tint, shadows, highlights match colors.json within 3 levels (4 for white balance) |
| Engine/CaptionRenderer.swift + OverlayRenderer text | engine/TextRenderer.kt + TextLayer.kt | ad3827a | rework on Canvas: size, wrap, box, outline, shadow, keyframes, in / out animations, caption fade / pop / slide, app fonts with weights, 1.4 word colors, word box, glow, box corners, Bounce and Pop words; not yet: preset cards as pictures, pinned texts |
| Model/Captions.swift CaptionCutter, absorbEdits, restyle | model/CaptionCutter.kt | ad3827a | 1:1, captions.json parity (130 cuts, wraps, edit-then-recut) |
| Model/CaptionImport.swift (SRT import) | model/CaptionImport.kt | 25e51bd | 1:1, shared/srt test files (CaptionImportTest); not ported: guessLanguage (Android keeps the track's or last caption language) |
| Editor/CaptionImportActions.swift | editor/CaptionImportActions.kt | 25e51bd | rework: system file picker, Toast; Captions panel (new track, or replace / add / new track) and a caption line's panel (replace / add) |
| Engine/Silence.swift | engine/Silence.kt | ad3827a | 1:1 math + MediaCodec loudness, silence.json parity |
| Engine/Beats.swift BeatDetector, BeatCache | engine/BeatDetector.kt | ad3827a | 1:1 (plain FFT), beats.json parity |
| Model/ProjectFile.swift (.bbc) | model/ProjectFile.kt | ad3827a | open + share (format 1, everything inside); fonts / LUTs / light files not yet |
| Editor/FontPicker.swift | editor/LayerSheets.kt FontPicker | b0b0c78 | rework, compact: tabs by look, families in their own font, weights, italic; not yet: liked, imported, full grid |
| Model/Gain.swift + Engine/GainTap.swift | model/Gain.kt + engine/BoostProcessor.kt | 1bc4c77 | 1:1 math (GainDbTest), boost past 0 dB clips at full scale before Media3's GainProcessor |
| EditorModel.fitClip / resetTransform + the clip's layer transform | editor/SpeedSheet.kt fitClip, engine/ClipPlacement.kt | b0b0c78 | Fill / Reset 1:1; the clip's move / zoom / turn drawn (static look; keyframed moves not yet); Transform panel: position, scale, rotation (stretch drawn; iOS stretch / anchor / 3D values are kept in the project; their sliders, anchor, crop, 3D, mirror not yet) |
| EditorModel transitions (openTransitionForSelection, setCutTransition, maxCutDuration) + MotionBlurSheet cut page | editor/SpeedSheet.kt TransitionSheet | b0b0c78 | 1:1 pick (None, Fade, Smooth cut, Zoom, Slide, Pop) and length; 1.4 looks Flash, Shake, Light Leak, Glitch (model, curves, random numbers 1:1; drawn as one GL pass over the crossfade, under the texts: engine/CutStyles.kt, CutStyleTest), their settings (color, intensity, glow, speed, palette, blocks, RGB split, shuffle); not yet: snappiness / blur sliders, apply to all, the cut marker on the timeline |
| EditorView tool bar (by selection) + pinnedDelete | editor/EditorView.kt ToolRow | b0b0c78 | contexts 1:1 (clip, text / picture, sound, caption line, nothing), iOS order, pinned red Delete; Mask, Translate and Track on a clip added 2026-12-02 (Android 05) |
| EditorModel addClips / nearestCut, splitAll, splitCaption, mergeCaption | EditorModel.kt, LayerSheets.kt, CaptionCutter.kt | b0b0c78 | 1:1 (AddClipsTest, SplitAllTest); Merge joins the next line in one tap (iOS: pick the neighbour) |
| TimelineView HoldToDrag on the main strip (reorder) | editor/TimelineView.kt ClipBlock | b0b0c78 | hold and drag a clip: it follows the finger, lands half its width past a neighbour (iOS shrinks clips into tiles while reordering: not yet) |
| Engine/StillVideo.swift + EditorModel.freezeFrame | engine/StillVideo.kt + EditorModel.insertFreeze | b0b0c78 | rework: Media3 Transformer makes a 30 s, 30 fps H.264 file with a silent sound track from the frame (Media3 composes at the inputs' rate, and a picture without sound between clips with sound stopped transition exports) (MediaMetadataRetriever); freeze 1:1 (FreezeTest); Stack keyframe shift not yet; pictures as clips can use it next |
| Engine/Reverser.swift + EditorModel.reverseSelected | engine/Reverser.kt + EditorModel.setReversed / unreverse | b0b0c78 | rework: MediaMetadataRetriever frames (a few at a time, from the end) into a MediaCodec H.264 encoder, silent like iOS; Reverse / Forward with progress on the button (ReverseTest); cancel not yet |
| EditorModel.extractClipAudio (Sound from video) | LayerSheets.kt soundFromVideo | b0b0c78 | rework: the sound item reads the clip's own file (Media3 drops the picture), no copy; clip muted; speed curves and speech settings not yet (SoundFromVideoTest) |
| Editor/VoiceoverEdits.swift (AUD-02) | editor/Voiceover.kt + EditorView | b0b0c78 | rework on MediaRecorder (AAC .m4a): mode bar with ✕, hint, record button, 3-2-1, Mute project sound, Countdown; the take becomes "Voice N" where the picture started (VoiceTakeTest); not yet: the growing red block on the timeline, mic choice, lining the take up to the player's clock, own row over existing sounds |
| OverlaySheet Transition tab (AnimEditor) | editor/SpeedSheet.kt AnimEditor + LayerAnimSheet | b0b0c78 | 1:1 in / out picks and lengths for texts and pictures; not yet: the preview run after a pick, icons on the choices, clips' own in / out (ClipAnimSheet) |
| FrameCompositor.cropped + CropShapeMask + CropSheet Crop tab | engine/CropMask.kt (GL) + SpeedSheet.kt CropControls | b0b0c78 | rectangle with rounded corners and inward soft edge, ellipse with feather and Invert, mirror; sliders instead of dragging edges on the preview (CropTest); not yet: drawn curves, crop keyframes (iOS 79ab384), crop on layers / Stacks |
| Keyframes for a clip's placement (the diamond, editing at the playhead, marks on the clip) | SpeedSheet.kt toggleKeyframe / setTransform, ClipPlacement.effect(clip, start), TimelineView | b0b0c78 | the move / zoom / turn follows keyframes in preview and export (Media3 gives effects timeline time); Transform moves the playhead into the clip (KeyframeTest); the diamond and Easing next to Play like iOS; Easing panel (Linear / Ease / Quad / Bezier, In / Out / Both, Use for all, previous / next keyframe; EasingTest); not yet: keyframed colors (one LUT per clip), dragging keyframes, easing for Stacks and layers |
| Model/ClipFX.swift + FXRenderer (EFF) + FXSheet | model/ClipFX.kt, engine/ClipPlacement.kt (shake), engine/MosaicEffect.kt, SpeedSheet.kt FXSheet | b0b0c78 | model 1:1 (ShakeMotion same numbers, ClipFXTest); Camera Shake (styles, intensity, speed, rotation, shuffle, hide edges) and Mosaic Blur drawn; VHS Overlay as one GL pass (soft, bleed, wobble, tears, tracking band, static, scanlines; same per-frame hash as iOS) plus PLAY / REC and the date; not yet: the shake's motion blur, remembered settings |
| EditorModel slip (startSlip / slipDrag) | SpeedSheet.kt canSlip / slipTo / SlipSheet | b0b0c78 | clips and sounds, keyframes stay on their footage (SlipTest); Android-obdoba: a slider panel instead of dragging on the timeline; not yet: video layers, the slip preview strip |
| Model/AutoMix.swift + Engine/AutoMixAnalyzer + AutoMixSheet (AUD-05) | model/AutoMix.kt, engine/AutoMixAnalyzer.kt, engine/MasterStage.kt, editor/AutoMixEdits.kt | b5c2bfc | plan, ducks, envelope, BS.1770 meter (any sample rate) and limiter 1:1 (AutoMixTest); one tap per platform, categories you can change, Remove; ducking in preview and export; master stage at export. Rework: no Apple speech / music classifier, so clips and voiceovers count as dialogue, sound items as music (short ones effects) and speech comes from loudness; the master gain is worked out from the sources instead of measuring the rendered mix |
| Model/CaptionExport.swift + CaptionExportActions (1.4) | model/CaptionExport.kt + LayerSheets.kt CaptionExportSheet | b0b0c78 | 1:1 SRT / plain text / file name (CaptionExportTest); Export on the caption tools: share the .srt, copy as text |
| Editor/Sheets.swift CanvasSheet (Aspect) | editor/SpeedSheet.kt CanvasSheet | b0b0c78 | 1:1 (six shapes, one undo step); Background: sheet (swatches) and the color drawn around clips in preview and export (engine/BackgroundFill.kt, a GL effect under the transparent space Presentation leaves); any-color picker not yet |
| Model/Tempo.swift (1.4 project BPM) | model/Tempo.kt + Project.tempo | b5c2bfc | 1:1 data, grid marks, nearest, tidy offset, tap tempo (TempoTest); BPM tool: tempo -/+, tap, first beat here, 2/4 to 6/4, on / off; the grid on the timeline (zoom density 1:1); snapping to the grid (it wins over the beats of the music, TempoSnapTest); not yet: typing a BPM, note values |
| Engine/SpeechCleanup.swift (SpeechCleanup, DeepFilter) + SpeechSheet | engine/SpeechCleanup.kt + editor/SpeechEdits.kt | v1.4 3b1f434 | rework: GTCRN (sherpa-onnx OfflineSpeechDenoiser, assets/speech, fetched at build time) instead of DeepFilterNet3, 30 s pieces with a 1 s run-in, 16-bit stereo WAV at the source rate in cache/speech, same mixIn by strength; composition: the clip's own sound silent, the WAV in a parallel sound row (speechSequence); sound items play the WAV as their file. Enhance voice (Sidon) and Audio Mix not on Android (kept in the project) |
| Engine/SpeechCleanup.swift AudioReverser + EditorModel.reverseAudio / setAudioSpeed | engine/AudioReverser.kt + editor/SoundEdits.kt | v1.4 3b1f434 | 1:1 model (SoundEditsTest); the reversed copy goes through a temporary raw file read from its end (no whole song in memory) |
| Editor/StackEdits.swift splitStack / duplicateStack / fitStack, resetStackTransform, the Stack volume | editor/StackEdits.kt | v1.4 3b1f434 | 1:1 (StackToolsTest); Stack layers not copied (Android has no Stack layers yet) |
| OverlaySheet blend + speed tabs, editOverlayOpacity, setSpeed(overlay) | editor/LayerTools.kt + engine/BlendLayer.kt | v1.4 3b1f434 | 1:1 model (LayerToolsTest); blend modes as one GL pass per text / picture layer with W3C formulas (Core Image's), those layers sit under the plain texts and captions; video layers stay Normal |
| EditorModel selectionOff / toggleDisabled + isOff in the renderers | editor/DisableEdits.kt, CompositionBuilder, TextLayer, BackgroundFill(whole) | v1.4 3b1f434 | 1:1 (DisableTest), `disabled` in Clip, Overlay, AudioItem, CaptionCue, Captions |
| Editor/MotionBlurSheet.swift + setMotionBlur / setMotionBlurOn / setBlurDirection | editor/MotionBlurEdits.kt + engine/MotionBlur.kt | v1.4 3b1f434 | model 1:1 (MotionBlurTest); render rework: a fading trail of the frames before (GL, history texture), not Apple's frame engine; direction stored, Forward / Both ways smear like Backward |
| Engine/Analyzer.swift cameraPath + CameraMotion, GrayImage, LucasKanade | engine/Analyzer.kt, engine/FrameReader.kt, model/CameraMotion.kt | v1.4 c9a3009 | 1:1 math (StabilizeTest: shift, turn, robust fit, path); frames rework: the decoder's luma plane, area-averaged to 480 px, turned upright; Stack sources (stackProject) not yet |
| Editor/Sheets.swift StabilizeSheet + analyzeStabilization / removeStabilization | editor/StabilizeEdits.kt + ClipPlacement.stabEffect | v1.4 c9a3009 | 1:1 panel (Smooth / Locked, strength, max zoom, zoom note, old-path warning, Analyze again, Remove); the pose drawn as a MatrixTransformation on the upright footage before it is fitted; progress bar with Cancel (AnalysisBar); not yet: Stacks, subject stabilization |
| Analyzer PatchFollower + pin, Model/Pin.swift PinPath, OverlayTrackSheet + startPinPick / runPinTracking | model/CameraMotion.kt PatchFollower, model/PinPath.kt (ClipMap), editor/TrackEdits.kt | v1.4 c9a3009 | 1:1 follower and PinPath (TrackTest); the spot is picked with a tap (a box 15 % of the canvas high; iOS: tap or rough box), texts, pictures and video layers follow it; clip placement mapped through fit / fill, stabilization, AutoZoom and the clip's transform (no anchor / 3D / subject follow); not yet: the missing-footage top-up (checkPinFootage) |
| Editor/EasingSheet.swift AutoZoomSheet + setAutoZoom / editAutoZoomFraming | editor/AutoZoomEdits.kt + ClipPlacement | v1.4 c9a3009 | model was 1:1; panel: on / off, reset, Zoom in / out (swap), Start / End (playhead on that frame), zoom 1..4, easing, Apply to all; Android obdoba: where the view is centered with two sliders instead of dragging the lime frame (AutoZoomTest); not yet: Stacks, the Play loop button |
| OverlayLook (Adjust / Filters on layers) + addAdjustment | editor/AdjustSheet.kt, SpeedSheet.kt setFilter, engine/AdjustmentLayer.kt, TextLayer (pictures), CompositionBuilder.layerItem (video layers) | v1.4 c9a3009 | layer Adjust + filter (LayerLookTest); pictures recolored once on the CPU through the same LUT, video layers by Media3's LUT, adjustment layers as one GL pass over the clips and video layers (under texts and pictures: Android obdoba), faded by opacity and in / out |
| EditorModel captionClips / startCaptionPick / openClipCaptions (picked clips only) | model/CaptionScope.kt, EditorModel.startCaptions, CaptionsSheet Listen to | v1.4 c9a3009 | 1:1 run (others silent, words kept on the picked clips, other clips' lines kept; CaptionScopeTest); pick mode like Stack picking; Captions on a clip = that clip only; not yet: the track pick (Edit existing / New track) before a clip's captions |
| Model/FontCatalog.swift FontLibrary + FontPicker liked / imported | model/FontLibrary.kt (FontFileInfo, FontLikes), FontCatalog, engine/Fonts, LayerSheets FontPicker | v1.4 c9a3009 | 1:1 storage (files/Fonts, "imported.<family>", likedFonts); names read from the font's own tables, same PostScript names as Core Text (FontLibraryTest checks every bundled font); Liked and Imported tabs, double tap likes, Add font, Remove; not yet: fonts inside .bbc, the full-screen grid |
| CropRect curve (CropCurve, FrameCompositor curve mask) | model/CropCurve.kt, engine/CropMask.kt, SpeedSheet.kt drawCropCurve, Preview onDraw | v1.4 c9a3009 | 1:1 shape and soft edge (CropCurveTest); drawn with a finger on the preview (thinned to at most 60 points), mask texture up to 1024 px; not yet: moving single points, curve keyframes |
| App/Purchases.swift + PaywallView | app/Purchases.kt + home/Paywall.kt | ad3827a | rework on Play Billing 8.3: trial kept on the phone (Play trials are subscription-only), one-time product cz.krechler.bombocut.full. What counts as bought (refund, pending, no answer) and the free week: app/PurchaseRules.kt, tested without Play |

## Notes for the JSON contract
- Swift's default JSONEncoder: dates are seconds since 2001-01-01 (Double), UUIDs upper case, CGPoint / CGSize as `[a, b]`, CGRect as `[[x, y], [w, h]]`.
- Decoding is tolerant on iOS (missing keys get defaults): Kotlin uses `ignoreUnknownKeys` and default values the same way.
- Swift `String(format:)` always writes a dot: Kotlin uses `fmt(...)` (Locale.ROOT), never plain `String.format`.

## Values Android doesn't know yet (KeepUnknown, 2026-12-23)
Same as the iPhone's `KeepUnknown.swift`: every saved type implements `Keeps` and carries `extra`, the keys and values
this version can't read. They are read by the type's `KeepingSerializer` (`model/KeepUnknown.kt`), survive every `copy`
(split, duplicate, undo) and are written back where they were. A known field with a value this version can't read is
kept the same way until something here changes it.
- A new saved type: last parameter `override val extra: Extra? = null`, `: Keeps`, `@KeepGeneratedSerializer
  @Serializable(with = XKeep::class)` and its `XKeep` object. `KeepUnknownTest` fails for a type that has none.
- A value built from two others (a `lerp`) passes `extra` on by hand.
- Whole project files go through `ProjectCoder` (`model/ProjectFormat.kt`): it writes `format` and `needs`, and seals a
  project this version can't edit (`isSealed`: shown by `home/NewerProject.kt`, saved back exactly as it was,
  `editableCopy` for a copy). Plain `BomboJson` leaves `format` and `needs` out, like the iPhone's plain coder.
- Lists (clips, layers, sounds, tracks, Stacks) are read item by item, presets by `model/PresetList.kt`.
- Tests: `shared/projects/unknown-fields.json` and `newer-app.json`, both written for the two apps.

## Decode tolerance
What the iPhone reads with `try?` is `soft` in the type's `XKeep` object: a broken value becomes the default and stays in
`extra`. Anything else that can't be read takes its clip, layer or sound out of the timeline and seals the project.

## The preview's clock (2026-12-23)
Media3's player (1.11.1) counts a row's items in whole milliseconds until their files are open, then in microseconds. A
start in between fell into the next item with the wrong offset. The preview's rows are cut on whole milliseconds
(`onWholeMs` in `androidx/media3/transformer/WholeRow.kt`), the player is sent to a moment through `PlayerClock`
(`editor/Preview.kt`) and the Stage counts a frame up to 1.5 ms early to the clip it starts (`CompositionBuilder.EARLY`).
Exports aren't touched.

## Android 1.5.2 / 01 (2026-12-22 and 23, iOS 1.5.2 at c31d2448)
The rows and what is different: the parity table in `docs/android.md`.
| iOS | Android | State |
|---|---|---|
| Engine/FrameCompositor.swift, OverlayRenderer, CutStyleRenderer, AdjustmentFX, FXRenderer (shadows, shake) | engine/Stage.kt (clips, Stacks), StageLayers.kt (layers, adjustment layers), StageCuts.kt (transitions), StageDraw.kt + StageShaders.kt (the steps), StageStore.kt (textures), StageInput.kt (TapEffect hands the footage over) | 1:1 steps in GL, compared frame by frame with the iOS render |
| Engine/EffectsRenderer.swift, FilterRenderer.swift | engine/LookMath.kt (matrix + tones), LookLut.kt (plan of a grade), CanvasFX.kt | 1:1, parity: colors.json |
| Import/SonyLog.swift, Model/SLog3.swift, Import/CameraVideo.swift | engine/SonyLog.kt, model/SLog3.kt, engine/CameraVideo.kt, home/LogAsk.kt | 1:1; the light copy for the preview is 8-bit |
| HDRFrameCompositor, DeepFrameCompositor | engine/Ink.kt (the HLG signal, drawn colors), Media3Hooks.kt + Media3Patch in app/build.gradle.kts (four spots of Media3 changed at build time) | HDR checked against the iOS render of the same projects |
| (AVFoundation mixes in stereo) | engine/Stereo.kt | every sound in two channels |
| Engine/WiggleRenderer, VHSRenderer, VHSFont, DadcamRenderer | engine/FrameLooks.kt, VhsEffect.kt, DadcamEffect.kt | 1:1 math in GLSL |
| Engine/LayerAlpha.swift | engine/LayerLooks.kt | 1:1 |
| Engine/BasicGifs.swift | engine/BasicGifs.kt | 1:1, fixture from the Swift code |
| Engine/GifMaker.swift, Model/MyGifs.swift, GifLibrary.swift | engine/GifMaker.kt, model/MyGifs.kt, GifLibrary.kt | rework (own APNG writer) |
| Editor/Preview.swift | editor/Preview.kt, PreviewTouch.kt, PreviewMove.kt, PreviewTools.kt, ViewZoom.kt, FullscreenPlayer.kt; engine/PreviewGraph.kt | rework: own video graph, a new player for every composition |
| Editor/TimelineView.swift | editor/TimelineView.kt, TimelineTouch.kt, TimelineBlocks.kt, TimelineMarks.kt, TimelineKeys.kt, TimelineMap.kt | rework for Compose, same rules |
| Editor/TransformSheet, ThreeDSheet, TransformEdits, CropSheet, SpeedSheet | editor/TransformPanel.kt, Trackball.kt, CropPanel.kt, SpeedPanel.kt | 1:1 |
| Helper/ | helper/ | 1:1 without free-form answers (HelperAsk) |
| Home/ (settings, onboarding, import, storage) | home/ | rework, no iCloud and no own gallery |

## Android 1.5 efekty (2026-12-15 noc, branch android-15-parita, merged into v1.5)
- model: `ClipFX.kt` (FXKind with censor = "mosaic", censorBar, contactShadow, lowQuality, lensBlur, helios; FXStack, FXMemory, MoreFXSerializer), `CensorFX.kt`, `BokehFX.kt`, `LowQualityFX.kt`, `ExportRange.kt`; Clip / Overlay / ClipStack `fx` + `moreFX`
- engine: `GlPasses.kt` (offscreen passes, shrink, blur, mask texture), `LowQualityEffect.kt`, `BokehEffect.kt` (iOS BokehRenderer kernel in GLSL), `CensorEffect.kt`, `ContactShadowEffect.kt`, `CensorAnalysis.kt` (Analyzer.pin; faces and eyes since 1.5.2 with `FaceFinder.kt`, BlazeFace through ONNX Runtime), `FXChain.kt` (order, masks, TimedFX, ShakeFrame, WholeFrame), `CpuFX.kt` (pictures and texts)
- editor: Effects panel stack + Order (`SpeedSheet.kt`), `CensorEdits.kt`, `ExportRangeEdits.kt`, Chroma Key tool (`EditorView.kt`), export part (`ExportSheet.kt`, `Exporter.kt` second pass)
- tests: `Ios15FXTest`, `ExportRangeTest`

## Android 1.4.1 / 01 (2026-12-12, branch claude/android-141-01-parita-af5add, from origin/v1.4 3e2b3f2c)
| iOS | Android | iOS commit | State |
|---|---|---|---|
| EditorModel runApply, ApplyOutcome, pickable, othersHaveFilter | editor/ApplyAll.kt runApply, ApplyOutcome, takes, everyone; EditorModel toast | 0ae37dff | 1:1 |
| TimelineView cutPickMarks, CutPickMark | editor/TimelineView.kt CutPickMark, ApplyPick.cuts | 59e8a9f7 | 1:1, no painting across cuts |
| CaptionTrackPicker, CaptionFit, Transcriber range + pad | editor/CaptionTrackPicker.kt TrackRow, model/CaptionScope.kt CaptionFit, CompositionBuilder.audioTrims, Transcriber | fb78bc04, a146f749, 9fb89e0a, 5539c461 | 1:1 |
| ProjectStore.duplicate | model/Storage.kt duplicate, HomeView | 437d6043 | 1:1 |
| Keyframe.crop, OverlayKey.crop, CropRect.lerp / edit, copyCrop | model/Look.kt, Models.kt, Stack.kt, Overlay.kt, ApplyAll.kt cropCopy, engine/CropMask.kt | a027dac8, de029a86 | 1:1 |
| Preview cropEditor, cropSnap; EditorView cropKeysRow, TimelineViewOnly | editor/CropTools.kt | 95b95591, d9dbdc16 | 1:1 snapping; a curve shows at most 12 of its points as handles |
| CutStyleKind subjectSlideUp / Down / Left / Right | model/CutStyle.kt CutStyleSerializer | 43319cd7 | 1:1 file format |
| Overlay.fx, FXKind.fits, OverlayRenderer.layer effects | model/Overlay.kt, ClipFX.kt, engine/LayerFX.kt, CompositionBuilder.layerItem | def2e28b | pictures and texts on the CPU, videos as GL passes; no shake motion blur |
| TimelineView slotXs, visibleRow; EditorModel resumeTime | TimelineView TimelinePlaces, EditorModel moves / followPlayer | 42af2d3c, 2ead3cc8 | reworked for Compose |
| WaveformCache backoff | engine/Thumbnails.kt misses | 1bc4eefc | no waveforms on Android |
| pixelAspect | Media3 stretches it itself; model/Storage.kt probe reads it | c3c98caf | preview = export |
| copyClipAsOverlay, ClipLift, liftBegin / liftMove / liftEnd, TimelineView swipeUp, placeNewOverlay | editor/CopyAsOverlay.kt, EditorModel clipLift, TimelineView ClipBlock, model/Project.kt withNewOverlay | cbbdfe15 | 1:1; no quick menu and no Basic / Pro on Android |
| OverlayRenderer.layer AutoZoom on layers | model/PinPath.kt shownPose | v1.4 | 1:1 |
| SpeechCleanup revive | engine/SpeechCleanup.kt process | b6e98d8b | reworked |

## Android 05 (2026-12-02, branch claude/android-05-parita)
| iOS | Android | iOS commit | State |
|---|---|---|---|
| Engine/SubjectMasker.swift (Vision person / foreground masks, refine, background) | engine/Matting.kt (RVM + U2-Net-p via ONNX Runtime), engine/SubjectMasks.kt (cache per file, 15 fps), engine/SubjectMaskEffect.kt (GL), model/MaskMath.kt | v1.4 | People / Main subject offline; refine 1:1 sizes (square max / min instead of round); background blur / darken / black & white as CIColorControls; found on the clip's own picture, not the canvas; Custom (painted picks) uses the main subject (SubjectMaskTest) |
| Editor/MaskSheet.swift (clip mask, overlay Cut-out) | editor/MaskEdits.kt | v1.4 | kind, edge, background, Apply to all, layer Cut-out for videos and pictures; not yet: Stack mask, Custom painting, transparent video / matte export, Chroma key section, the lime outline |
| FrameCompositor behind-subject overlays and captions | engine/TextLayer.kt (cut where the subject is, SubjectMasks.onCanvas) | v1.4 | texts, pictures and captions; same look while the text is opaque |
| Engine/Translator.swift (TranslationPacks, BergamotEngine, CaptionTranslate) + TranslateSheet.swift | engine/Translation.kt (WebView + bergamot WASM from Bombocut/Resources/Bergamot), model/CaptionTranslate.kt, editor/TranslateEdits.kt | v1.4 | 1:1 sentences, sharing over lines, hint words, catalog and downloads (CaptionTranslateTest); no Apple translator fallback; a list instead of the wheel |
| Sheets.swift TrackSheet + runTracking / setFollow / setNoBorders / setRetainSize, FrameCompositor.following | editor/ClipTrackEdits.kt, model/ClipFollow.kt, ClipPlacement, ClipMap | v1.4 | following math 1:1 (ClipFollowTest); the subject is followed by Analyzer.pin (points) instead of Vision; tap to pick (no box drag), no lost-subject fixing (trackFix) |
| addMediaOverlay(isVideo) | editor/LayerSheets.kt addVideoLayer, PictureImport | v1.4 | Overlay picks pictures and videos |
| ProjectFile contents fonts / LUTs | model/ProjectFile.kt extras, pack, unpack | v1.4 | both ways (ProjectFileTest) |

## Android 06 (2026-12-02 noc 3, branch claude/android-06-parita, from origin/v1.4 4710b62e)
| iOS | Android | iOS commit | State |
|---|---|---|---|
| Engine/KeyRenderer.swift, ChromaKeyEdits.swift, MaskSheet keySection | engine/ChromaKeyEffect.kt (GL keyer + matte cleanup passes, KeyView), model/ChromaKey.kt KeyMath (picture layers on the CPU), editor/ChromaKeyEdits.kt | v1.4 | 1:1 math (ChromaKeyTest checks the shader against ChromaKey.key); morphology is a square (iOS round); eyedropper reads the preview with PixelCopy (keys off while picking, tap or drag) |
| StackEdits.swift analyzeStackStabilization / runStackTracking, MaskSheet stackMask, AutoZoom on a Stack | editor/StackAnalysis.kt, ClipPlacement.stackOn, SubjectMaskEffect.stack | v1.4 | stored like iOS (Stack time, canvas fractions); measured shot by shot on the footage (iOS reads the composed Stack picture); Track picks the subject up again at each cut where it was last seen (no re-detection) |
| Stack.swift layerIDs, pruneStackLayers, followStacks, setStackLayers, toggleStackOpen | model/Stack.kt (layerFits, drawnPose, StackLayers.place), editor/StackEdits.kt | v1.4 | layers move / split / duplicate / delete with the Stack, drawn under its placement and opacity (its filter and effects not on them yet); pinStackLayers (trim keeps layers on their frames) not yet |
| Preview.swift zoomFrames / snapZoomMove, track box pick, mask outline | editor/PreviewTools.kt, Preview.kt overlay + onBox | v1.4 | AutoZoom frames drag / corner / snap / switch; Track: tap or box; outline from SubjectMasks.onCanvas |
| Engine/MaskExporter.swift + MaskSheet filesRow | engine/MaskExporter.kt, SubjectMaskEffect matte mode, MaskEdits MaskFiles | v1.4 | matte 1:1 (H.264); transparent video: no alpha encoder on Android, so a green screen MP4; Use as overlay keys it out |
| EffectsRenderer.canvas, FilterRenderer.effects / merged, FilterDef.fx | engine/CanvasFX.kt, model/Filter.kt FilterEffects, FilterLooks fx | v1.4 | one shader; Core Image filters matched by size and blend (vignette and bloom curves approximated); picture layers not yet |
| CropSheet on a layer, OverlayRenderer crop | SpeedSheet CropControls (cropLayer), CompositionBuilder layerItem CropMask, model/Look.kt CropMath | v1.4 | video layers on the GPU, picture layers on the CPU |
| AdjustSheet Effects tab, SaveFilterMenu, MyFilterStore, FilterRenderer own looks | editor/AdjustSheet.kt, model/Filter.kt MyFilterStore, LookLut own | v1.4 | no Advanced tab (curves, HSL) yet; own filter's tweak sliders not yet |
| keyframed look (lookAt effects) | engine/AnimatedLook.kt | v1.4 | 17-step LUT per moment |
| keyframe diamond / Easing for Stacks and layers | editor/Easing.kt KeySet, SpeedSheet toggleKeyframe | v1.4 | |
| FontMenu + FontBrowser | editor/LayerSheets.kt FontPicker / FontBrowser | v1.4 | full-screen dialog, 3 columns |
| fix | CompositionBuilder.item | | the clip's footage start hid its timeline start: effects of every clip not at 0 read the wrong moment |


## Android 07 (2026-12-03, branch claude/android-07-parita, from origin/v1.4 3b139edd)
| iOS | Android | iOS commit | State |
|---|---|---|---|
| AdjustSheet tabs, AdvancedAdjust, CurveGraph, resetLookTabs, hint, ApplyRow .adjust / .overlayAdjust | editor/AdjustSheet.kt, editor/AdjustEdits.kt (AdjustMath) | v1.4 | 1:1; a long list of sliders instead of iOS chips; Reset all on a long press |
| EditorModel editLook / lookEditBegan / lookEditEnded (live, one undo step) | EditorModel.draft / editLive / liveEnded, PreviewView live | v1.4 | the preview rebuilds after 60 ms of quiet |
| applyLook with keyframes (clip, Stack, layer opacity) | AdjustMath.applyLook / applyOverlay, ClipStack.applyLook | v1.4 | keyframes have no crop on Android |
| FilterAdjustMenu, editFilterStrength / FX / Tweak, resetFilterSettings | editor/FilterEdits.kt | v1.4 | the Stack uses the same Filters panel now |
| Stack.pinStackLayers, Overlay.trimmed | model/Stack.kt, model/Overlay.kt, EditorModel.trimEnded | v1.4 | applied when the trim ends (iOS also while dragging) |
| FrameCompositor.stackLayer crop | CompositionBuilder: clip placement, CropMask(stack.crop), ClipPlacement.stackEffect | v1.4 | the Stack's layers are not cropped |
| stackLayer look on its layers | TextLayer Piece.outer, LookLut.picture outer, layerItem stack | v1.4 | per layer; video layers take the Stack's colors at its start |
| EffectsRenderer.canvas on picture layers | engine/PictureFX.kt | v1.4 | CPU, grain moves (6 patterns) since Android 14 |
| clip / Stack opacity and anim (FrameCompositor) | engine/ClipAlpha.kt, ClipPlacement.animValues | v1.4 | was not drawn at all before |
| ClipAnimSheet edges, stackEdges, setClipAnim | SpeedSheet TransitionSheet, transitionAtStart, openTransitionForSelection | v1.4 | |
| StackSpeedView / setStackSpeed, extractStackAudio, openClipCaptions on a Stack, freezeFrame in a Stack | editor/StackEdits.kt, EditorModel.insertFreeze | v1.4 | Sound from video uses the clips' files (no extraction) |
| Slip on a video overlay | SpeedSheet slipRoom / slipTo | v1.4 | slider |
| ApplyRow / PickSession, copy, copyOverlay .textStyle, .soundFade | editor/ApplyAll.kt | v1.4 | Pick clips in 6 panels |
| fitAll (Fill context menu), resetCaptionPlacement | SpeedSheet fitAll / captionsMoved | v1.4 | hold Fill |
| TextPresets.swift | model/TextPresets.kt, LayerSheets TextPresetsRow | v1.4 | same text-presets.json |
| SpeedSheet askLength / setLength | SpeedSheet SpeedLength | v1.4 | |

## Android 08 (2026-12-03, branch claude/android-08-parita, from origin/v1.4 e0ffffa5)
| iOS | Android | iOS commit | State |
|---|---|---|---|
| Transcriber.heard, empty-mix message | engine/Transcriber.kt heard / audible, EditorModel.startCaptions | 34dc097c | 1:1; no robo songs on Android yet |
| ApplyRow .mask / .motionBlur / .autoZoom / .speech (Pick clips) | editor/ApplyAll.kt ApplyKind, MaskEdits / MotionBlurEdits / AutoZoomEdits / SpeechEdits | v1.4 | All + Pick clips |
| ApplyRow .overlayMask / .overlaySpeed / .overlayTransform / .textFont, copyOverlay | ApplyAll.kt LayerApply, ApplyCopy.overlay, LayerApplyRow | v1.4 | All only (iOS can pick layers) |
| ApplyRow .soundSpeech | ApplyAll.kt applySoundSpeechAll | v1.4 | All only |
| FrameCompositor.stackLayer crop on its layers | model/Stack.kt stackPlacement / stackCut, StackLayers.cutMask, TextLayer drawCut | v1.4 | texts and pictures; video layers cut since Android 09; mirroring since Android 14 |
| Stack keyframed look on its video layers | AnimatedLook.layer, CompositionBuilder layerItem stackStart | v1.4 | |

## Android 18 (2026-12-06, branch android-18-autotune, from origin/v1.4 13485004)
| iOS | Android | iOS commit | State |
|---|---|---|---|
| Autotune (pitch YIN, clean, downsample, snap, corrections, synthesisPlan, render, process), KeyDetect, AutotuneLayers Vocoder / Robo | engine/Autotune.kt (Autotune, Vocoder, Robo, KeyDetect, Fft) | 85bdad12, 6ae4c255, 7bc224b0, d96a8b4e | 1:1 math; vDSP as plain loops and a radix-2 FFT; AutotuneTest = the cases of Tests/AutotuneTests.swift (real speech file and the whole WAV not in JVM tests) |
| AutotuneFX vocoder / robo / used, MusicKey notes / title / all, SpeechFX.isActive with autotune, voiceCopy | model/Speech.kt, ApplyAll (clip and sound speech keep each one's Autotune) | 7bc224b0 | 1:1 |
| SpeechCleanup key (at, voc, robo, version 3), process with Autotune last | engine/SpeechCleanup.kt (rendersOnAndroid, key, render(autotune)) | 7bc224b0 | the whole sound kept in memory when Autotune is on, tuned at the end; without Remove noise the denoiser model is not loaded |
| AutotuneSheet, EditorSheet.autotune, autotuneButton, autotuneKeySource | editor/AutotuneEdits.kt, EditorView "autotune" panel + Autotune button after Speech (clip, Stack, sound) | 85bdad12, 7bc224b0 | 1:1; key menu is a DropdownMenu; the footer says phone |
| DadcamFX defaults, DadcamLook.clip, DadcamRenderer grade / glow / stars / dirt / noise | model/ClipFX.kt, engine/ClipFXEffects.kt DadcamEffect | 4c208898 | Android-obdoba in one shader: blur and sharpening before glow and stars |

## Android 17 (2026-12-05, branch android-17-parita, from origin/v1.4 370f7bf7)
| iOS | Android | iOS commit | State |
|---|---|---|---|
| CropRect.choppy (decoder: missing = points.count < 3), CropCurve.path(choppy:), CropSheet lineTab | model/Look.kt CropRectSerializer, CropCurve.outline / mask(choppy), SpeedSheet CropSheet pills | iOS 26 | 1:1 |
| FXKind dropShadow / stopMotion / slowShutter / dadcam, DropShadowFX, StopMotionFX, SlowShutterFX, FrameSteps, DadcamFX (resolution as Int), DadcamLook | model/ClipFX.kt (DadcamResolutionSerializer) | iOS 22, 24 | 1:1 model; unknown kind = no effect (ClipSerializer + SafeKinds) |
| CompositionBuilder.place holds frames, Prepared.heldT | engine/ClipFXEffects.kt FrameHold (+ HoldMath), ClipPlacement local = steps.held | iOS 24 | Android-obdoba: a GL pass keeps each step's first frame; Slow Shutter averages the frames while the shutter is open (iOS: Apple motion blur + 8 / 32 samples) |
| FrameCompositor drop shadow from placed alpha | ClipFXEffects DropShadowEffect before ClipAlpha | iOS 24 | 25-tap blur of the alpha |
| DadcamRenderer (Core Image chain at camcorder resolution) | ClipFXEffects DadcamEffect, one pass, on the clip's own picture after the look | iOS 22 | Android-obdoba; after the placement it went black under a caption layer on the emulator |
| CutStyleKind invertFrame / subjectSlide, InvertCut (window, phase), SlideInCut (pose), SlideEdge | model/CutStyle.kt, CutTransition.poses, CutStyles mode 6 (negative + tint) | iOS 25 | timing checked against shared/parity/transitions.json; Subject Slide In slides the whole clip in (iOS without a person) |
| CutTransition snap / shutter, snappy(), moves, cutEditor motion sliders, applyCutToAll | model/Anim.kt, SpeedSheet CutEditor / CutMotionSlider / setCutMotion / applyCutToAll, CutStyles moves + blurOf, mode 7 | TRANS-00 | poses 1:1; motion blur = one pass along the move for one frame's exposure |
| FlashMaskCut.fadeIn | model + slider "Mask fade in" | iOS 18 | kept and settable (Android's silhouette frame does not use it yet) |
| ToolGroup.sorted, ToolRow grouped, SoundLibraryFeature.on | editor/ToolGroups.kt GroupedToolRow (layoutId per ToolButton), SoundLibraryFeature | iOS 28 | 1:1 order; no lines between groups (iPhone has none) |
| EdgeButton, edgeOwner, edgeAnim, edgeButtons, addDefaultEdgeTransition, quickEdgeTransition, edgeEditor, CutBallFace, CutTransitionButton(half:) | model/CutButtons.kt, SpeedSheet quickEdgeTransition / TransitionSheet edge part, TimelineView CutTransitionButton(half) | iOS 19 | 1:1 |
| OverlayStore.reframe / Reframe (stab + subject tracking in the layer's own frame) | engine/ClipPlacement layerReframe / layerReframeValues, CompositionBuilder.layerItem before the crop | iOS 19, 21 | before this Android ignored a layer's stabilization and tracking |
| CaptionStyle boxPadX / boxPadY / stacked / wordBoxSlide / vhs / rules, CaptionWord.big, CaptionAnim.popRows, bigWords, stackRows, toggleBig, presets 0x21 / 0x10..0x12, TemplateStore laterPresets / addMissing | model/Captions.kt, CaptionTemplates.kt, CaptionEditor chips, LayerSheets style switches | iOS 23, 27 | 1:1 model |
| CaptionRenderer stackedImage, rowStarts, slide, rules, vhsLook, vhsJitter, boxPad, mixAt fixed | engine/TextRenderer.kt stacked / vhsLook / lines, TextLayer state (marks, slide, vhsFrame, jitter) | iOS 23, 27 | VHS look without the soft blur |
| FlashMaskCut / SlideInCut subject default .subject (missing key = .person), CutStyleRenderer.dimmed (flashMaskDim 0.65), Transition panel Apply to All cuts / Pick cuts (PickKind.cut) | CutStyle.kt FlashMaskCutSerializer / SlideInCutSerializer, FlashMask.dim + CutStyles uFm.z multiply, SpeedSheet startCutPick (ApplyPick.hintText) | iOS 25b | 1:1 |
| SpeechFX.autotune, AutotuneFX (retuneMs, 29b), MusicKey | model/Speech.kt (kept only) | iOS 29, 29b | tuning ported in Android 18 |

## Android 16 (2026-12-04, branch android-16-parita, from origin/v1.4 3bbc3be8)
| iOS | Android | iOS commit | State |
|---|---|---|---|
| CutStyleKind.flashMask, FlashMaskCut, CutStyleRenderer.flashMask / flashMaskShape, CutStyleControls.flashMask | model/CutStyle.kt FlashMaskCut, engine/FlashMask.kt (source, shape, oval, blur, frame), CutStyles mode 5, CutTransition.poses hard cut, SpeedSheet CutStyleControls | a5f08b91 | same settings and timing; the rolls cut hard at the hold point so the frame is the clip going out before it and the one coming in after it; the frozen silhouette comes from the stored subject masks (a short span at the incoming clip's first frame), nobody found or not ready: the oval |
| MotionPreview TransitionPreview | editor/TransitionPreview.kt (LoopPicture in FXPreview.kt) | 1.5.2 | 1:1 drawings; the Flash Mask glow is strokes, not a blur |
| ClipAnimSheet library (Length on top, LibraryTile with Fine-tune, AdjustHeader, no Start / End, no footer text), FXSheet library | editor/SpeedSheet.kt TransitionSheet, CutEditor, LibraryTile, LibraryGrid, AdjustHeader, transitionTiles, transitionTileOn, FXSheet | f80f1f9c | Fine-tune only on the looks and effects (Android has no snappiness / motion blur for moving transitions yet); no "Same on every cut" (not on Android before either) |
| EditorView openTransform(crop:), Crop toolbar buttons, CropSheet crop-only, ToolGroups "Crop" | EditorView "crop" panel, SpeedSheet CropSheet, ToolGroups | 3d01d79b | Crop before Transform on clip, Stack and media layer; Transform panels hold only the placement (Android has no 3D tab) |
| (Android only) | model/PickMath PickPace | | following a custom mask skips every other frame on a still shot (mask overlap 98 %) |

## Android 15 (2026-12-04, branch claude/android-15-parita, from origin/v1.4 c3f1381c)
| iOS | Android | iOS commit | State |
|---|---|---|---|
| SubjectMasker mask(for:frame:subject:at:), InstanceMap.pick (VNGenerateForegroundInstanceMask) | engine/PickMatter (EfficientSAM-Ti encoder + point decoder, ONNX), model/PickMath objects / choose / dropped | v1.4 | each keep point not inside a found object asks for one (remove points as "not this"); the model's whole-object guess is taken (Vision's objects are whole); masks worked out once per clip at 10 fps into the cache (SubjectMasks, key per painting) |
| Analyzer.followPicks + PickFollower (points of each object, middle and quarters, on a 64 grid) | PickMatter.follow + model/PickTrail, PickMath.points | v1.4 | same: forward from the painted frame, backward a second at a time, last places kept when lost; samples stored in MaskPicks like iOS, the masks of that run go straight into the cache. Picks followed on the iPhone are read (no new following) |
| EditorModel maskPaint / paintAdds / startPaint / addStroke / clearStrokes / finishPaint / followPicks / maskMoves, MaskSheet customRow, Preview paintOverlay | editor/MaskPaint.kt (+ Preview brush drawing, EditorView), MaskEdits CustomRow | v1.4 | 1:1; Custom offered only for a mask that is Custom already (SubjectMask.Kind.offered); brush and Done under the hint at the top (the open panel covers the bottom of the picture); following shows its progress in the panel; a Stack has no custom mask (iOS skips it) |
| (unfollowed custom on moving footage: Vision finds the strokes' objects every frame) | the painted frame's mask stands for the clip | | finishPaint follows right away, so only after Cancel |
| FrameCompositor stackLayer: a layer's anim drawn on the Stack's picture, then mirrored | model/Stack.kt Project.layerAnim (TextLayer, CompositionBuilder.layerPose) | v1.4 | the slide in / out mirrored with the Stack |

## Android 14 (2026-12-04, branch claude/android-14-parita, from origin/v1.4 07ecb49d)
| iOS | Android | iOS commit | State |
|---|---|---|---|
| EditorView addIsland (captionTile, islandTile, addMenuItems, addSoundItems), LaneLayout.layers / showOverlay, EditorModel openCaptionTrack / newCaptionTrack | TimelineView AddIsland / IslandColumn / CaptionMark / IslandMenuTile, LaneLayout.layersLane, CaptionTrackPicker openCaptionTrackFromLane / newCaptionTrackFromLane, EditorView clipFilesPicker | b33f26f7, v1.4 | 1:1 (always Pro: + Overlay always there); the + after the last clip removed; hold on a captions mark shows the menu (iOS Menu primaryAction) |
| FrameCompositor.stackLayer place(flip: crop.flipScale) on the Stack's picture with its layers | model/Stack.kt stackFlip, StackLayers.mirror, cutMask mirrored; TextLayer Piece flipX / flipY; CompositionBuilder RollPose flip (negative Media3 scale); StackCutEffect uFlip | v1.4 | each layer mirrored on its own; its in / out slide mirrored since Android 15 |
| EffectsRenderer.canvas grain (new every frame) on picture layers | engine/PictureFX grainPattern / split, TextLayer grains cache | v1.4 | 6 patterns taking turns per frame, the rest of the look once |
| SmoothSlowMo reordering for B-frame decoders | (not done) | | only the emulator's goldfish decoder outputs in decode order; holding frames would show a stale frame after pause / seek |
| SubjectMasker custom (VNGenerateForegroundInstanceMask, MaskPicks) | done in Android 15 | | EfficientSAM-Ti |

## Android 13 (2026-12-04, branch claude/android-13-parita, from origin/v1.4 e519cb6c)
| iOS | Android | iOS commit | State |
|---|---|---|---|
| EditorView addIsland sound tile (addSoundItems + Sound library), TimelineView LaneLayout.music / empty | TimelineView SoundLaneTile, LaneLayout.empty / soundLane, SoundBar.laneItems | b33f26f7 | sound tile only; the whole column came in Android 14 (SoundLaneTile replaced by IslandColumn) |
| ExportSheet hdrGroup (export.hdr), Exporter hdr (HEVC Main 10 HLG), HDRFrameCompositor | ExportSheet HDR row (export.hdr), ExportSettings.hdr, HdrExport (Media3 HDR_MODE_KEEP_HDR / TONE_MAP_HDR_TO_SDR_USING_OPEN_GL), CompositionBuilder.build hdrMode | v1.4 | HDR footage stays HLG / HDR10 when the phone encodes HDR, else SDR with a note; SDR footage stays SDR (iOS wraps it in HLG); not testable in the emulator (no 10-bit HEVC) |
| SmoothSlowMo preview | engine/SmoothSlowMo.kt | v1.4 | preview checked: ~30 fps, pause and seek fine with 3 textures; the emulator's goldfish decoder outputs in decode order (B-frames), phones don't |

## Android 12 (2026-12-04, branch claude/android-12-parita, from origin/v1.4 a07fdf17)
| iOS | Android | iOS commit | State |
|---|---|---|---|
| SpeedSheet Smooth slow motion, EditorModel setSmoothSlowMo, FrameCompositor smoothSlowMo + SmoothFrames (frame engine; light: blend) | engine/SmoothSlowMo.kt (GlShaderProgram that emits mixed frames at 30 fps between neighbouring source frames), EditorModel setSmoothSlowMo, SpeedSheet row, ApplyKind.speed | v1.4 | Android always blends (iOS light preview); checked in the emulator 8.4 -> 31 fps |
| CaptionsSheet glowTranslate, EditorModel hintTranslate | CaptionEditor.kt CaptionTabs.TRANSLATE / GLOW_DELAY_MS, EditorModel.hintTranslate | v1.4 | 1:1 timing (350 ms, 250 ms in, 450 ms, 2.4 s out) |
| ExportSheet endCardGroup Buy for %@ to keep it off | editor/ExportSheet.kt EndCardBuy, Purchases.buy | v1.4 | 1:1; hidden while access is Checking |
| EditorView addSoundItems, ToolLabel.addSound / soundLibrary, ToolGroups | EditorView SoundBar, ToolRow Add sound menu + Sound library | b33f26f7 | 1:1; sound-row tile added in Android 13 |
| SoundLibrary.swift (LibraryItem, LibraryManifest.read, SoundLibrary), SoundLibrarySheet.swift (LibraryInfo), BomboLibrary/ starter set | engine/SoundLibrary.kt (LibraryItem, LibraryLists, SoundLibrary), editor/SoundLibrarySheet.kt, build.gradle copyLibrary | 3e9075e8, e8f79a09 | 1:1 |
| MusicFeature.robo off | (Android never had robo songs) | 1f2df654 | nothing to do |

## Android 11 (2026-12-03, branch claude/android-11-parita, from origin/v1.4 113fcc20)
| iOS | Android | iOS commit | State |
|---|---|---|---|
| CaptionsSheet editor (tabs Text / Style / Translate / Presets, textList, cueRow, regenButton, regenerateButton, showCaptionForStyling, templateCard, saveTemplate, updateTemplate), EditorModel captionsGenerator / captionTab / captionFocus | editor/CaptionEditor.kt (CaptionsSheet, CaptionEditor, CaptionStyling, CueRow, CaptionPresets, PresetSample, setCaptionTrack), CaptionsSheet.kt CaptionGenerator, CaptionTrackPicker openCaptionTrack | v1.4 | 1:1; Import SRT at the bottom of Text, no Translate tab glow |
| TemplateStore (seed, refreshLooks, presetsLooks14b / 14c) | model/CaptionTemplates.kt (TemplateStore, Captions.withTemplate) | v1.4 | JSON in settings, looks version 2 |
| CaptionTemplate.builtIns, CaptionStyle mixFontName / mixFontWeight / boxTight / activeColors, activePick, activeInk, wordInk, mixWord | model/Captions.kt, model/Color.kt | 6d21e1b0, 1a06f2f7 | 1:1, activePick checked against iOS output |
| CaptionRenderer (spoken ink, second font with fixed width, tightBox, word box shadow and pop, wordFx, fxSteps 12) | engine/TextRenderer.kt, engine/TextLayer.kt | 6d21e1b0, 1a06f2f7 | 1:1; boxes drawn apart from the letters' shadow |
| CaptionsSheet fontSection (Font 1, Two fonts, Font 2), colorSection (Spoken word in color) | editor/LayerSheets.kt CaptionStyleControls, CaptionEditor.kt CaptionMix | 1a06f2f7 | 1:1 |
| CaptionAnimTile, previewCaption | editor/CaptionAnimTile.kt (CaptionAnimPose), EditorView captionPreviewAsk | v1.4 | 1:1 |
| CutButtons.swift, TimelineView cutButtons, CutTransitionButton, quickTransition | model/CutButtons.kt, TimelineView CutTransitionButton, SpeedSheet quickTransition / showCutButtons | b661718d | 1:1, always (no Basic mode) |
| Clip and Stack tools: Captions after Split | EditorView | v1.4 (11) | 1:1, no quick menu on Android |
| EndCard (Resources/EndCard.mp4), ExportSheet endCardGroup | engine/EndCard.kt, Exporter, ExportSheet | v1.4 | 1:1, no Buy button on the export page |
| (fix) audio read for captions with a clip without a sound track | CompositionBuilder.buildAudio gap, Transcriber.audible | - | Android only |

## Android 10 (2026-12-03, branch claude/android-10-parita, from origin/v1.4 b3b0433a)
| iOS | Android | iOS commit | State |
|---|---|---|---|
| EditorModel captionScope, CaptionTrackPick, openClipCaptions, confirmCaptionTrackPick, captionsGenerateReplaces; CaptionTrackPicker.swift, CaptionPickMark | editor/CaptionTrackPicker.kt (CaptionTrackPick, openClipCaptions, confirmCaptionTrackPick, CaptionTrackPicker, CaptionPickMark), EditorModel captionScope / captionsNewTrack / captionTrackPick / setActiveCaption, CaptionsSheet scope texts | v1.4 | 1:1, "open track" = the track's line panel (no tabbed captions panel on Android) |
| CaptionsSheet styleSections (Layout, Font, Color, Outline, Shadow, Box, Animation) | editor/LayerSheets.kt CaptionStyleSection, CaptionStyleControls | v1.4 | 1:1 sliders and ranges; animation as chips, not tiles |
| EffectsRenderer.color curves / hsl (CIColorCurves, makeCube in sRGB) | engine/LookMath.kt color (curves, hsl) | v1.4 | fix: they were not drawn |
| FrameCompositor.stackLayer (layers drawn on the Stack picture, then stab) | model/Stack.kt stackPlacement + StackLayers.stab | v1.4 | layers and crop follow Stack stabilization |
| ExportSheet matchFirstClip, "Same as your first clip" | engine/Exporter.kt ExportMath.match / firstClip / detail, ExportSheet tile | v1.4 | 1:1 |

## Android 09 (2026-12-03, branch claude/android-09-parita, from origin/v1.4 c6f00c5e)
| iOS | Android | iOS commit | State |
|---|---|---|---|
| PickSession picksLayers / forSounds, ApplyRow Pick overlays / texts / sounds | editor/ApplyAll.kt ApplyPick (PickTarget, tapped), startLayerPick, startSoundPick, LayerApplyRow, SoundApplyRow | v1.4 | 1:1; only layers that take the setting can be picked |
| ApplyKind .overlayStyle / .overlayAdjust / .overlayFilter / .textStyle, copyOverlay | ApplyAll.kt LayerApply style / adjust / filter / textStyle, ApplyCopy.overlay | v1.4 | 1:1 |
| FrameCompositor.stackLayer crop on video layers | engine/StackCutEffect.kt, CompositionBuilder.layerCut | v1.4 | video layers cut; Stack stabilization not in the cut |
| ExportSheet (presets, Resolution, Frame rate, Bitrate, Codec), Exporter.autoBitrate | editor/ExportSheet.kt ExportSetup, engine/Exporter.kt ExportSettings / ExportMath | v1.4 | no HDR, end card, robo song, first-clip match |
| OverlaySheet tabs text / font / style / presets, textLook | editor/LayerSheets.kt TextTab, TextSheet | v1.4 | 1:1 |
| Speech.swift words (spaced, number rule, 5f83783d), FluidAudio TokenLanguageFilter, CaptionPrefs, CaptionAnim.wordRise (2610fff2), BSlider | engine/Transcriber.kt, model/Captions.kt, engine/TextRenderer.kt + TextLayer.kt, editor/CaptionAnimTile.kt, editor/RoundSlider.kt | v1.5 (Android 1.5 02, 2026-12-16) | 1:1; language filter drops wrong-alphabet pieces after decoding (iOS swaps them while decoding); Android only: beam search 4 paths, speech without words listened to again (`missed`) |
