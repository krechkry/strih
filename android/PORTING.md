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
| Home/HomeView.swift | home/HomeView.kt | ad3827a | partly: list, sort, new project, rename, delete (not yet: share / .bbc, iCloud rows, trial pill, import game) |
| Home/StorageView.swift | home/StorageView.kt | a28b16c | rework: temporary files, Automatic Captions model, kept media and projects (no iCloud, voice model, translation packs yet) |
| Model/Models.swift | model/Models.kt + model/Project.kt | ad3827a | 1:1 (parity: timing.json, projects.json); ClipTransform with every 1.3.1 value (stretch, anchor, 3D, written only when set) and Clip.desqueeze at 20653a3 |
| Model/Models.swift ClipTransform geometry + TransformEdits.swift anchor math + FrameCompositor.placement | model/Placement.kt | 20653a3 | 1:1 (PlacementTest): Affine (CGAffineTransform), anchorPoint / picture / onCanvas / anchorOnCanvas / moved(by:) / withAnchor / anchored, ClipPlacement.sourceToCanvas, applyLook, toggleKeyframe, fitClip's fill fold |
| Engine/FrameCompositor.swift (clipImage, place, cropped, CropShapeMask ellipse) | engine/ClipPicture.kt | 20653a3 | rework as one GL shader per clip: crop (rectangle with softness and corners, ellipse with feather / invert), fit / fill, de-squeeze, mirror, stretch, scale and turn around the anchor, keyframes at the frame's source time, in / out animation, opacity, over the project background; both the single roll and the A / B rolls. Not yet: drawn curve crop, 3D turn, stabilization, tracking, AutoZoom, Spin, subject mask, the faint picture around the crop while editing |
| Editor/CropSheet.swift + TransformSheet.swift (Transform, Crop tabs) | editor/TransformSheet.kt + editor/TransformEdits.kt | 20653a3 | main-track clips: mirror, position, scale, stretch (linked), rotation, anchor, de-squeeze, keyframe add / remove / previous / next in the panel, reset per tab; crop Rectangle (sliders for the sides, softness, corners) and Ellipse (position, size, feather, invert). Values commit when the finger lifts. Not yet: 3D tab, Spin, Curve crop, typing a value, Apply to, the preview handles (crop edges, crosshair), Stacks and layers |
| Editor/Sheets.swift (CanvasSheet, BackgroundSheet) | editor/TransformSheet.kt | 20653a3 | 1:1 shapes row; background: swatches plus hue / saturation / brightness (iOS: the full color menu) |
| Model/Look.swift | model/Look.kt | ad3827a | 1:1 data + math (LookState for the compositor comes with the look engine) |
| Model/Motion.swift | model/Motion.kt | ad3827a | 1:1 |
| Model/Overlay.swift | model/Overlay.kt + Project.kt (rows) | ad3827a | 1:1 except placeNewOverlay / moveOverlay, remapOverlays (with Captions remap) |
| Model/Anim.swift | model/Anim.kt | ad3827a | 1:1 |
| Model/Audio.swift | model/Audio.kt | ad3827a | Fade, AudioItem 1:1; extractRetimed / sound engine: rework |
| Model/Captions.swift | model/Captions.kt + Color.kt + CaptionCutter.kt + CaptionEdits.kt + Remap.kt | 71fe979 | 1:1: data (disabled lines and tracks), cutter, recut (off lines stay off), splitCue, mergeCue, previous / next, restyle, replaceWords, CaptionPrefs, TemplateStore (caption-templates.json, seeded once), remap (CaptionEditsTest) |
| Model/Stack.swift | model/Stack.kt + Project.kt | ad3827a | 1:1 |
| Model/Filter.swift | model/Filter.kt | ad3827a | stored types 1:1; FilterLibrary / LUT formulas with the look engine |
| Model/ChromaKey.swift | model/ChromaKey.kt | ad3827a | 1:1 |
| Model/Pin.swift | model/Pin.kt | ad3827a | stored types; PinPath math with tracking |
| Model/SafeZone.swift | model/SafeZone.kt | | - |
| Model/FrameGuides.swift | model/FrameGuides.kt | | - |
| Model/Defaults.swift | model/Defaults.kt + app/PrefsSettings.kt | ad3827a | 1:1 (QuickAction with the editor) |
| Model/FontCatalogData.swift | model/FontCatalogData.kt | | - |
| Model/ProjectFile.swift | model/ProjectFile.kt | | - |
| Model/Storage.swift | model/Storage.kt | ad3827a | rework: same folders and JSON; photos as clips (StillVideo) not yet |
| Engine/SpeechCleanup.swift (SpeechFX) | model/Speech.kt | ad3827a | stored settings 1:1; engine: rework |
| Engine/Beats.swift (BeatDetector) | engine/Beats.kt | | - |
| Engine/Silence.swift | engine/Silence.kt | | - |
| Editor/EditEffort.swift | editor/EditEffort.kt | | - |
| Editor/EditorModel.swift | editor/EditorModel.kt | ad3827a | part 1: undo / redo, split, delete, duplicate, move, ripple trim, speed, volume, adjust; fitClip / fitAll / resetTransform / keyframes / crop / canvas / background in editor/TransformEdits.kt (20653a3) |
| Editor/EditorModel.swift (captions) | editor/CaptionEditing.kt + EditorModel.kt (startCaptions scope, pickCaptionTrack) | fa5f1a1 | splitCaption, mergeCaption by the playhead or a tap on a neighbour, toggle one line off, resetCaptionPlacement, delete one line / the whole track, tapCaption (picks the track, playhead to the line), cueTiming (move / trim a line in its lane), snapping to caption edges (snapped), openClipCaptions, the scoped run (other clips silent, lines outside kept); not yet: whole-track Disable (Android picks lines, not the track), cueToText, moveClipCaptions, merge ignores the playhead while playing |
| Engine/CompositionBuilder.swift | engine/CompositionBuilder.kt | ad3827a | rework on Media3: clips, speed curves, pitch, volume / fades, fit / fill, sound items (audio sequences), transitions as A / B rolls through the compositor (every iOS shape, handles, sound crossfade; Pop on top via roll choice), video layers as their own compositor inputs (placement, keyframes, in / out animations, speed / curve, volume); video inputs never use Media3 gaps (black filler clip); not yet: video layers' look / crop / mask / blend mode / z-order among picture and text layers, motion blur in transitions |
| Engine/EffectsRenderer.swift (color) | engine/LookMath.kt + LookLut.kt | ad3827a | 1:1 math as a 33-point LUT: exposure, contrast, saturation, temperature, tint, shadows, highlights match colors.json within 3 levels (4 for white balance) |
| Engine/CaptionRenderer.swift + OverlayRenderer text | engine/TextRenderer.kt + TextLayer.kt | 71fe979 | rework on Canvas: size, wrap, box, outline, shadow, keyframes, in / out animations, caption fade / pop / slide, highlight / word by word / typewriter, off tracks and lines not drawn; not yet: app fonts (fontName, fontWeight), pinned texts, behind subject |
| Model/Captions.swift CaptionCutter, absorbEdits, restyle | model/CaptionCutter.kt | ad3827a | 1:1, captions.json parity (130 cuts, wraps, edit-then-recut); split / merge / cueTiming have no iPhone fixture yet (hand-checked tests in CaptionEditsTest) |
| Engine/Silence.swift | engine/Silence.kt | ad3827a | 1:1 math + MediaCodec loudness, silence.json parity |
| Engine/Beats.swift BeatDetector, BeatCache | engine/BeatDetector.kt | ad3827a | 1:1 (plain FFT), beats.json parity |
| Model/ProjectFile.swift (.bbc) | model/ProjectFile.kt | ad3827a | open + share (format 1, everything inside); fonts / LUTs / light files not yet |
| App/Purchases.swift + PaywallView | app/Purchases.kt + home/Paywall.kt | ad3827a | rework on Play Billing 8.3: trial kept on the phone (Play trials are subscription-only), one-time product cz.krechler.bombocut.full |

## Notes for the JSON contract
- Swift's default JSONEncoder: dates are seconds since 2001-01-01 (Double), UUIDs upper case, CGPoint / CGSize as `[a, b]`, CGRect as `[[x, y], [w, h]]`.
- Decoding is tolerant on iOS (missing keys get defaults): Kotlin uses `ignoreUnknownKeys` and default values the same way.
- Swift `String(format:)` always writes a dot: Kotlin uses `fmt(...)` (Locale.ROOT), never plain `String.format`.

## Decode tolerance (known difference)
iOS reads many nested values with `try?` (a broken value becomes nil, the project still opens). kotlinx.serialization
fails the whole project on a broken nested value. Fine for files iOS wrote; revisit if a real project fails to open.
