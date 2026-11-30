# Handoff: Android / 1.4 / 05 / Vrstvy

Větev `claude/layers-blend-fonts` (zakládá se na `claude/wizardly-rubin-e3tl0l`, sloučená 1.4 z rodiče, commit 0ef4ac0).
Pravidla: CLAUDE.md, docs/android.md, android/PORTING.md. Nikdy dlouhá pomlčka. Pushovat jen do své větve.

## Hotovo (CI zelené na db6493e, screenshoty prohlédnuté)
- Blend módy: engine/LayerCompositor.kt (poslední GL průchod) + engine/TextLayer.kt (LayerPainter: kroky, bitmapy).
  Compositor Media3 jen skládá dlaždice (Tiles: dlaždice 0 = klipy, každá video vrstva ve své). Pohyb přechodů rolí
  kreslí ClipPicture (Out.roll), video vrstvu ClipPicture.layer (ořez, zrcadlo, de-squeeze, umístění, průhledné okolí).
- Adjust / Filtry / Transformace (ořez, zrcadlo, keyframy) u obrázků a video vrstev, Adjust a Transformace u textů.
- Fonty: model/FontCatalog.kt, model/FontCatalogData.kt (generuje android/tools/fontcatalog.py), engine/Fonts.kt,
  editor/FontPicker.kt; fonty z Bombocut/Fonts do assets/fonts při buildu.
- Panel textu se záložkami Text / Font / Styl / Předvolby, předvolby textů (model + editor/TextPresets.kt).
- Testy: LayerBlendTest, FontCatalogTest. Emulátor: android/ci/steps/45-blend.sh, 46-text-fonts.sh, projekt A004 "Prolnutí".
- Shadery jde lokálně ověřit: glslangValidator (apt install glslang-tools), vytáhnout VERTEX / FRAGMENT z .kt.

## Další práce (nový vzor: iOS 1.4, docs/tracks.md)
Video v horní stopě = plnohodnotný klip. Na Androidu zůstává uložené jako Overlay kind video (jako iOS), dostane:
1. Lištu stejnou jako klip (pořadí podle Bombocut/Editor/EditorView.swift 1.4): AutoZoom, Fill / Fit / Reset,
   Effects, Reverse / Forward, Freeze, Stabilize, Speech, Volume s fades, Keep pitch, Remove silence,
   Sound from video, "Do hlavní stopy" (a u klipu "Do vrstvy").
2. Model: Bombocut/Model/Overlay.swift (+161 řádků v 1.4), EditorModel.swift (přesun mezi stopami, freeze, reverse
   vrstvy, keyframy Adjust u vrstev), TrackMoveTests na iOS jako vzor testu.
3. Engine: keyframy barev u vrstvy (ClipColor.layer zatím jen pevná LUT; u klipu je KeyframedLut), Reverse vrstvy
   (Reverser.kt), Speech na řádku vrstvy, fades zvuku vrstvy (gain v layerItem).
Začít tlačítky a přesunem mezi stopami, pak kreslení, pak zvuk (pořadí z docs/tracks.md).

## Odpovědi Krystofa (2026-11-30)
1. Avenir a Futura vynechané: OK.
2. Importované fonty a LUTy cestují v .bbc: hotovo (ProjectFile, Fonts/ a LUTs/ jako iOS).
3. Google Fonts v aplikaci nechat, budou se i rozšiřovat.

## Původní otázky
1. Avenir a Futura (iPhone fonty) Android nemá: vynechané, text s nimi kreslí systémovým fontem. OK?
2. Mají importované fonty a LUTy cestovat uvnitř .bbc?
3. APK +14 MB kvůli fontům: OK, nebo stahovat na požádání?
