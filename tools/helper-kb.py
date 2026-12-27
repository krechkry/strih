#!/usr/bin/env python3
"""Builds the Helper's knowledge base (Bombocut/Helper/Knowledge.json) from the app itself, so it can only say
what is really there:

- tools: every ToolButton / ToolLabel in the editor's bottom bar (Editor/EditorView.swift), with what has to be
  selected for it to show and whether it is Advanced (Pro) only
- tips: the tips shown while importing and exporting (Home/ImportWait.swift)
- switches: every OnOffRow with a description (settings and panels)
- effects: every tile of the Audio FX panel (Model/AudioFXLibrary.swift)

English comes from the code, Czech from Localizable.xcstrings. Written by hand: the few sentences that say where
a tool is (CONTEXTS) and what each tool and its panel does (TOOLS, English and Czech). --check fails when a tool
in the bar has no line in TOOLS, so a new tool never goes in without Bombo knowing what it does.

  python3 tools/helper-kb.py           writes Knowledge.json
  python3 tools/helper-kb.py --check   fails when Knowledge.json is out of date, a Czech text is missing,
                                       or a guide points at an anchor that isn't in the app (CI runs this)
"""
import json, re, sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
APP = ROOT / "Bombocut"
OUT = APP / "Helper" / "Knowledge.json"

# What has to be selected for each bottom bar, and how a guide gets there. `until` is a tool that only that
# bar has, so the Helper knows the user got there.
CONTEXTS = {
    "none": {"until": "Text",
             "en": "Tap an empty spot on the timeline so nothing is selected, then find it in the tools at the bottom.",
             "cs": "Ťukni do prázdného místa v timeline, ať není nic vybrané, a najdeš ho v nástrojích dole."},
    "clip": {"until": "Filters",
             "en": "Select a clip on the timeline, then find it in the tools at the bottom.",
             "cs": "Vyber klip v timeline a najdeš ho v nástrojích dole."},
    "layer": {"until": "Composite",
              "en": "Select a text, picture or video layer above your clips, then find it in the tools at the bottom.",
              "cs": "Vyber text, obrázek nebo video ve vrstvách nad klipy a najdeš ho v nástrojích dole."},
    "captions": {"until": "Style",
                 "en": "Select the captions on the timeline, then find it in the tools at the bottom.",
                 "cs": "Vyber titulky v timeline a najdeš ho v nástrojích dole."},
    "sound": {"until": "Fades",
              "en": "Select a sound or song on the timeline, then find it in the tools at the bottom.",
              "cs": "Vyber zvuk nebo písničku v timeline a najdeš ho v nástrojích dole."},
    "stack": {"until": "Open stack",
              "en": "Select a group on the timeline, then find it in the tools at the bottom.",
              "cs": "Vyber skupinu v timeline a najdeš ho v nástrojích dole."},
    "gap": {"until": "Close gap",
            "en": "Select an empty place on the timeline, then find it in the tools at the bottom.",
            "cs": "Vyber prázdné místo v timeline a najdeš ho v nástrojích dole."},
    "adjustment": {"until": "Opacity",
                   "en": "Select an adjustment layer on the timeline, then find it in the tools at the bottom.",
                   "cs": "Vyber vrstvu úprav v timeline a najdeš ho v nástrojích dole."},
}
# A Stack is called Group since 1.6. Ids and anchors keep the old names (HelperAnchor.tool does the same), and the
# search still knows them (`also`).
BEFORE = {"Group": "Stack", "Open group": "Open stack", "Close group": "Close stack", "Ungroup": "Unstack"}
ALSO = dict(BEFORE, **{"Merge into Group": "Merge into Stack",
                       "Adjust": "Color wheels, grading, primaries, lift, gamma, gain, barevná kolečka",
                       "Background": "Blurred background, black bars, glow, ambient, rozmazané pozadí, černé pruhy, záře"})


def tool_id(label):
    return "tool." + BEFORE.get(label, label)


# When a tool is in several bars, the guide goes to the first of these.
PRIORITY = ["clip", "none", "layer", "captions", "sound", "stack", "adjustment", "gap"]
# What each tool (and the panel it opens) does, in a sentence or two. Only what is really in the app (1.4.1):
# check against the panel when a tool changes. The Sound library line stays generic (its insides are reworked).
TOOLS = {
    "Split": ("Cuts what's selected in two at the white line. With nothing selected it cuts everything under the line.",
              "Rozdělí vybranou věc na dvě v místě bílé čáry. Když není nic vybrané, rozdělí všechno pod čárou."),
    "Edit": ("Opens the text: change the words, the font, the color, the shadow and how it moves. Style has the same sections as captions: Animation brings the words in one after another, Pace sets how fast, Words at once in Layout shows only a few of them. Presets are ready-made looks, hold one of your own to update, rename or delete it.",
             "Otevře text: změníš slova, písmo, barvu, stín i to, jak se hýbe. Styl má stejné sekce jako titulky: v Animaci slova nabíhají jedno za druhým, Tempo nastaví, jak rychle, a Slov najednou v Layoutu jich ukáže jen pár. Presety jsou hotové vzhledy, svůj vlastní podržením upravíš, přejmenuješ nebo smažeš."),
    "Transition": ("How things come in and go out. With nothing selected, a round button sits on every cut between two clips: tap it to pick a transition. The half buttons at the very start and end fade in from black and out to black. Favorites, categories, the length and Apply to are in the panel.",
                   "Jak věci přijdou a odejdou. Když není nic vybrané, na každém střihu mezi dvěma klipy je kulaté tlačítko: ťukni na něj a vyber přechod. Půlky tlačítka na úplném začátku a konci dělají nástup z černé a odchod do černé. V panelu jsou Oblíbené, kategorie, délka a Použít na."),
    "Composite": ("How the layer mixes with what's under it: blend mode and opacity.",
                  "Jak se vrstva míchá s tím, co je pod ní: režim prolnutí a průhlednost."),
    "Volume": ("Louder or quieter, or muted. Apply to gives the same volume to all clips or the ones you pick.",
               "Hlasitěji, potichu, nebo úplně ztlumit. Použít na dá stejnou hlasitost všem klipům nebo vybraným."),
    "Speed": ("Faster or slower, or your own ramp in Curve. Smooth slow motion makes slowed down clips fluid.",
              "Rychleji nebo pomaleji, nebo vlastní křivka v Křivce. Plynulé zpomalení udělá zpomalené klipy hladké."),
    "Slip": ("Keeps the clip where it is on the timeline and slides a different part of its video into it.",
             "Klip zůstane na stejném místě v timeline a posuneš v něm, která část videa se ukáže."),
    "Adjust": ("Light, color and sharpness by hand, with keyframes when you want them to change over time. Advanced has curves, HSL and color wheels: drag in a wheel to tint the shadows, midtones or highlights, the slider under it sets how bright they are. Double tap a wheel to reset it.",
               "Světlo, barvy a ostrost ručně, s keyframy, když se mají v čase měnit. V záložce Pokročilý jsou křivky, HSL a barevná kolečka: tažením v kolečku obarvíš stíny, střední tóny nebo světla, posuvník pod ním nastaví jejich jas. Dvojité ťuknutí kolečko vrátí."),
    "Filters": ("Ready-made looks, your favorites and your own .cube LUTs. Apply to puts the same look on other clips.",
                "Hotové looky, oblíbené a vlastní .cube LUTy. Použít na dá stejný look dalším klipům."),
    "Effects": ("The effects library: Favorites, All and categories on top, tap the heart to keep one. Adjust on a tile opens its settings, Tap an effect to put it on, tap it again to take it off. Effects stack: with two or more each tile shows its number and Order (top right) changes the order, the top one goes on last. A short orange note warns about effects that clash. Apply to puts the whole stack on other clips. Save to Favorites in Order keeps the whole stack with its settings: it shows first in Favorites as a little deck of effect cards, a tap puts it on instead of the effects there, hold it to rename or delete it. Censor Blur hides a face or a person: draw the area, let it follow (pick what to follow, it keeps its size), censor every face, or blur only the eyes. Censor Bar puts a bar over the eyes of every person, cat and dog. Wiggle moves the picture a little, like a hand drawn animation (Amount, Size from a fine shimmer to big waves, Hold frames for how long one drawing stays before it jumps to the next, all the way left it flows smoothly at its own Speed); on a GIF, a cut-out or a text the edge wobbles too. Paper Texture lays the flaws of real paper over the picture: Clean (grain and fibers), Mid (folds and wear) or Dirty (stains), Amount, Random rotation for how far each new sheet may turn, Hold frames for how long one sheet stays (all the way left always the same one); the flaws only darken, so they don't show on black. Fisheye is the round lens of skate videos: Distortion for how much it bulges, Circle size from a whole circle to a full frame, Soft edge, Dark edges and Color fringe; around a clip's circle it is black, around a layer's you see what is under it. Lens distortion bends the picture both ways, bulging to the right and drawn in to the left, Hide edges zooms in so no empty corner shows. Both work before the other effects, whatever the order. On an adjustment layer the effects go on everything under it (or its Area): Censor finds faces and eyes in the picture under it as it plays, Stop Motion and Slow Shutter hold the whole picture under it. On a group they go on its whole picture (Censor, Stop Motion and Slow Shutter go on the clips inside).",
                "Knihovna efektů: nahoře Oblíbené, Vše a kategorie, srdíčkem si efekt uložíš. Úpravy na dlaždici otevřou jeho nastavení, Ťukni na efekt a je zapnutý, další ťuknutí ho vypne. Efekty jdou na sebe: když jich je víc, každý má na dlaždici číslo a Pořadí (vpravo nahoře) mění pořadí, horní jde navrch. Krátká oranžová poznámka upozorní na efekty, co spolu moc nejdou. Použít na dá celý stack dalším klipům. Uložit do oblíbených v Pořadí si uloží celý stack i s nastavením: v Oblíbených je první jako balíček karet efektů, ťuknutí ho dá místo efektů, které tam jsou, podržením ho přejmenuješ nebo smažeš. Cenzura 1 zakryje obličej nebo člověka: nakresli oblast, nech ji sledovat (vyber, co sledovat, drží velikost), zakryj všechny obličeje, nebo rozmaž jen oči. Cenzura 2 dá pruh přes oči všem lidem, kočkám a psům. Wiggle obraz lehce rozvlní jako ručně kreslenou animaci (Síla, Velikost od jemného chvění po velké vlny, Držet snímky je, jak dlouho jedna kresba stojí, než skočí na další, úplně vlevo se vlní plynule vlastní Rychlostí); na GIFu, vyříznuté postavě nebo textu se vlní i okraj. Textura papíru položí přes obraz nedokonalosti skutečného papíru: Čistý (zrno a vlákna), Použitý (záhyby a ošoupání) nebo Špinavý (skvrny), Síla, Náhodné otočení je, jak moc se každý nový papír smí otočit, Držet snímky je, jak dlouho jeden papír zůstane (úplně vlevo pořád stejný); nedokonalosti jen ztmavují, takže na černé vidět nejsou. Rybí oko je kulatý objektiv ze skate videí: Zkreslení je, jak moc se obraz vyboulí, Velikost kruhu jde od celého kruhu po plný obraz, k tomu Měkký okraj, Tmavé okraje a Barevný lem; kolem kruhu je u klipu černo, u vrstvy je vidět, co je pod ní. Zkreslení objektivu ohne obraz na obě strany, doprava ven a doleva dovnitř, Schovat okraje ho přiblíží, aby nebyly vidět prázdné rohy. Obojí se počítá před ostatními efekty, ať je pořadí jakékoli. Na vrstvě úprav jdou efekty na všechno pod ní (nebo na její Oblast): Cenzura hledá obličeje a oči v obraze pod ní za přehrávání, Stop motion a Dlouhá závěrka drží celý obraz pod ní. Na skupině jdou na celý její obraz (Cenzura, Stop motion a Dlouhá závěrka jdou na klipy uvnitř)."),
    "Crop": ("Cuts away the edges: a rectangle, an ellipse or your own shape. It snaps to the center and the edges, keyframes make it move, and Mirror flips the picture. In Curve > Draw every shape you draw joins the mask, and shapes that cross become one. In Points tap a point to pick it, tap it again to delete it, tap the line to add one, or drag a point or a whole shape. Shrink / grow under Feather moves the edge of a curve or an ellipse out or in, so the soft edge can start past the line.",
             "Ořízne okraje: obdélník, elipsa nebo vlastní tvar. Přichytí se ke středu a okrajům, s keyframy se hýbe a Zrcadlit obraz otočí. V Křivka > Kreslit se každý další tvar přidá do masky a tvary, které se protnou, se spojí v jeden. V Bodech ťuknutím bod vybereš, dalším ťuknutím ho smažeš, ťuknutím na čáru přidáš nový a tažením posuneš bod nebo celý tvar. Zúžit / rozšířit pod Měkkým okrajem posune hranu křivky nebo elipsy ven nebo dovnitř, takže přechod může začít až za čárou."),
    "Transform": ("Move, scale and turn the picture, in 2D or 3D, with keyframes.",
                  "Posun, velikost a otočení obrazu, ve 2D i 3D, s keyframy."),
    "Mask": ("Cuts out a person or the main subject: blur or darken the rest, put text behind them, or save the cut-out.",
             "Vyřízne člověka nebo hlavní objekt: zbytek rozmaže nebo ztmaví, dá text za něj, nebo uloží výřez."),
    "Chroma Key": ("Takes out a green or blue screen, or any color you pick with the eyedropper, so what's under it shows.",
                   "Odstraní zelené nebo modré pozadí, nebo jakoukoli barvu vybranou kapátkem, a ukáže se, co je pod ním."),
    "Track": ("Follows something in the video so a text, a picture, a zoom or an adjustment layer's area moves with it.",
              "Sleduje něco ve videu, aby se s tím hýbal text, obrázek, zoom nebo oblast vrstvy úprav."),
    "Area": ("An adjustment layer only on a part of the picture: a rectangle or an ellipse with a soft edge (drag it on the picture, a corner sizes it), or the people or the main subject found in it. Invert area changes everything else. The diamond keyframes the area's place and size, Track makes it follow something in the video.",
             "Vrstva úprav jen na části obrazu: obdélník nebo elipsa s měkkým okrajem (posuneš je tažením v obraze, roh mění velikost), nebo lidé či hlavní objekt, které v obraze najde. Obrátit oblast mění všechno ostatní. Kosočtverec dá oblasti keyframy polohy a velikosti, Track ji nechá sledovat něco ve videu."),
    "Duplicate": ("Makes a copy right after the original.",
                  "Udělá kopii hned za originálem."),
    "Merge": ("Joins a caption line with the one before or after it.",
              "Spojí řádek titulků s předchozím nebo následujícím."),
    "Add": ("Puts an empty caption line at the white line and opens the keyboard. Next to another line it takes the free place, the other lines don't move.",
            "Vloží na bílou čáru prázdný titulek a otevře klávesnici. Vedle jiného titulku vyplní volné místo, ostatní se neposunou."),
    "Edit text": ("Fix the words of your captions.", "Oprav slova v titulcích."),
    "Style": ("Font, colors, size and animation of the captions. Words at once in Layout sets how many words show at a time: 1 goes word by word.",
              "Písmo, barvy, velikost a animace titulků. Slov najednou v Layoutu nastaví, kolik slov je vidět naráz: 1 jde slovo po slovu."),
    "Translate": ("Translates the captions into another language, offline.", "Přeloží titulky do jiného jazyka, offline."),
    "Presets": ("Ready-made caption styles, and your own saved ones.", "Hotové styly titulků a tvoje uložené."),
    "Regenerate": ("Makes the captions again from the sound.", "Vytvoří titulky znovu ze zvuku."),
    "Reset": ("Puts what you moved back where it was.", "Vrátí, co jsi posunul, zpátky na místo."),
    "Close group": ("Closes the group this clip is in.", "Zavře skupinu, ve které tenhle klip je."),
    "Captions": ("BOMBOCUT listens to the video and writes captions, right on your phone. With a clip selected: captions for just that clip.",
                 "BOMBOCUT poslouchá video a napíše titulky, přímo v telefonu. S vybraným klipem: titulky jen pro ten klip."),
    "Ungroup": ("Takes the clips out of the group again.", "Vyndá klipy ze skupiny zpátky."),
    "AutoZoom": ("A slow move from one framing on the first frame to another on the last. On clips, groups and layers (not adjustment layers).",
                 "Pomalý pohyb z jednoho výřezu na prvním snímku do jiného na posledním. U klipů, skupin i vrstev (ne u vrstvy úprav)."),
    "Stabilize": ("Makes shaky footage smooth.", "Uklidní roztřesený záběr."),
    "Motion blur": ("Blurs fast moves like a real camera would.", "Rozmaže rychlé pohyby jako opravdová kamera."),
    "Freeze": ("Holds the frame under the white line as a still picture.", "Zastaví snímek pod bílou čárou jako fotku."),
    "Reverse": ("Plays it backwards.", "Přehraje to pozpátku."),
    "Forward": ("Plays it forwards again.", "Přehraje to zase dopředu."),
    "Fill": ("Fills the frame with the clip. Hold it to fill or fit all clips at once. On a picture, video or GIF layer it fills the frame with that layer.",
             "Klip vyplní celý obraz. Podrž ho a vyplníš nebo vložíš všechny klipy naráz. U vrstvy s obrázkem, videem nebo GIFem vyplní obraz tou vrstvou."),
    "Copy as overlay": ("A muted copy of the clip on a layer above, the clip stays where it is. Dragging a selected clip up does it too.",
                        "Ztlumená kopie klipu ve vrstvě nad ním, klip zůstane na místě. Totéž udělá tah vybraného klipu nahoru."),
    "Sound from video": ("Takes the clip's sound out as its own sound on the timeline.",
                         "Vyndá zvuk klipu jako samostatný zvuk do timeline."),
    "Speech": ("Cleans up talking: Enhance voice and Remove noise.", "Vyčistí mluvené slovo: Vylepšit hlas a Odstranit šum."),
    "Audio FX": ("Effects on a sound: Autotune, echo, reverb, a phone line, a robot, 8D and more. Tap one and it plays right away, tap it again to take it off. More at once work too, Order says which goes first. The sliders are on top. The tool is lit while one is on.",
                 "Efekty na zvuk: Autotune, echo, reverb, telefon, robot, 8D a další. Ťukni na efekt a hned se přehraje, dalším ťuknutím ho vypneš. Můžeš jich dát víc naráz, Pořadí řekne, který jde první. Posuvníky jsou nahoře. Když je nějaký zapnutý, nástroj svítí."),
    "Remove silence": ("Cuts the quiet parts out of talking clips. Auto needs no settings, Manual shows the settings to fine-tune it. With Merge into Group on, the pieces of each clip stay together as one group.",
                       "Vystřihne tichá místa z mluvených klipů. Auto nic nenastavuješ, Ručně ukáže nastavení na doladění. Se zapnutým Sloučit do skupiny zůstanou kousky každého klipu pohromadě jako jedna skupina."),
    "Adjustment": ("A layer that changes the look of everything under it on the timeline.",
                   "Vrstva, která změní vzhled všeho pod ní v timeline."),
    "GIFs": ("Puts a moving GIF on the video. The categories on top: Mine (your own GIFs: import one, or make one "
             "from a video with its subject cut out), Favorites (tap the heart on a GIF), Bombo (the green "
             "guy, the meme cast or Bombo himself in any color, and the green guy dancing on the beat, 132 BPM or "
             "your project's BPM) and Basic (circles, a frame, sun rays, arrows, underlines, a strike, a highlighter swipe, "
             "marks like a check, a cross, ! and ?, a heart, a speech bubble and speed lines: they draw "
             "themselves on, then wiggle, in any color). The first tap on a drawn GIF asks for its color and it comes in that one "
             "from then on, hold it to pick another.",
             "Dá na video pohyblivý GIF. Nahoře jsou kategorie: Moje (tvoje vlastní GIFy: naimportuj ho, nebo si ho "
             "vytvoř z videa s vyříznutou postavou), Oblíbené (ťukni na srdíčko u GIFu), Bombo "
             "(zelenej týpek, memy nebo samotnej Bombo v jakékoli barvě a tančící zelenej týpek do rytmu, 132 BPM "
             "nebo BPM projektu) a Základní (kruhy, rámeček, paprsky, šipky, podtržení, přeškrtnutí, zvýrazňovač, "
             "značky jako fajfka, křížek, vykřičník a otazník, srdíčko, bublina a pohybové čárky: samy se "
             "nakreslí a pak se jemně vlní, v jakékoli barvě). První ťuknutí na kreslený GIF se zeptá na barvu a od té "
             "chvíle se v ní vždycky přidá, podržením vybereš jinou."),
    "Replace": ("Swaps the GIF for another one. Its place, length, keyframes, effects, color and everything else you set stay, so you can try one GIF after another.",
                "Vymění GIF za jiný. Místo, délka, keyframy, efekty, barva i všechno ostatní, co jsi nastavil, zůstane, takže můžeš zkoušet jeden GIF po druhém."),
    "Color": ("The color of the GIF or the color layer. A GIF offers muted colors, white and black, and any other one with the eyedropper or the color menu. It changes only this one, the GIF's default color stays.",
              "Barva GIFu nebo barevné vrstvy. U GIFu jsou na výběr tlumené barvy, bílá a černá, jakoukoli jinou vybereš kapátkem nebo v nabídce barev. Změní se jen tenhle, výchozí barva GIFu zůstane."),
    "Text": ("Adds a text of your own over the video. Dragged in front of the first clip or past the last one, the video starts or ends with it.",
             "Přidá vlastní text přes video. Když ho přetáhneš před první klip nebo za poslední, video jím začne nebo skončí."),
    "Group": ("Pick two or more things, clips, photos, videos, GIFs or texts, and group them, so Speed, Mask, Track and keyframes work on all of them at once. Picking many small clips is quicker by holding a finger on one until it buzzes and sliding over the others (the same works whenever you pick clips, like Apply to). It used to be called Stack.",
              "Vybereš dvě nebo víc věcí, klipy, fotky, videa, GIFy nebo texty, a seskupíš je, Rychlost, Maska, Tracking a keyframy pak platí na všechny naráz. Hodně malých klipů vybereš rychleji, když na jednom podržíš prst, až zavibruje, a přejedeš přes další (jde to při každém výběru klipů, třeba u Použít na). Dřív se to jmenovalo Stack."),
    "Overlay": ("Puts a picture or video on a layer above your clips.", "Dá obrázek nebo video do vrstvy nad klipy."),
    "Add sound": ("A song or sound from Files, or the sound of a video from Photos.",
                  "Písnička nebo zvuk ze Souborů, nebo zvuk videa z Fotek."),
    "Sound library": ("Music and sounds that come with BOMBOCUT, ready for your videos.",
                      "Hudba a zvuky, které jsou v BOMBOCUTu, hned do tvých videí."),
    "Voiceover": ("Records your voice while the video plays.", "Nahraje tvůj hlas, zatímco hraje video."),
    "Auto Mix": ("Sets the volumes for you, the music goes down while someone speaks.",
                 "Nastaví hlasitosti za tebe, hudba se ztiší, když někdo mluví."),
    "BPM": ("The project's tempo: type it in and the beats show as a grid on the timeline.",
            "Tempo projektu: zadáš ho a doby se ukážou jako mřížka v timeline."),
    "Aspect": ("The shape of the video: tall for Stories and TikTok, wide, square and more.",
               "Tvar videa: na výšku pro Stories a TikTok, na šířku, čtverec a další."),
    "Background": ("What is behind and around your clips: a color, the video itself blurred with its own zoom, or Ambient, a glow of the video's own colors like on YouTube. Good for a wide video in a tall one. Add color layer puts one color over the video instead, as a layer you can fade, blend, crop and animate.",
                   "Co je za klipy a kolem nich: barva, samotné video rozmazané a přiblížené, nebo Záře, barvy z okrajů videa jako na YouTube. Hodí se, když dáváš video na šířku do videa na výšku. Přidat barevnou vrstvu dá barvu naopak přes video, jako vrstvu, která jde prolnout, oříznout i animovat."),
    "Fades": ("The sound comes in and goes out softly.", "Nástup a doznění: zvuk pomalu nastoupí a pomalu odejde."),
    "Beats": ("Finds the beats of the song so clip edges, texts and captions snap to them.",
              "Najde doby v písničce, aby se na ně přichytily okraje klipů, texty a titulky."),
    "Opacity": ("How strong the adjustment layer is.", "Jak silná je vrstva úprav."),
    "Close gap": ("Closes the empty place in front of the first clip or after the last one. What comes after it moves up, the text or GIF over it stays.",
                  "Zavře prázdné místo před prvním klipem nebo za posledním. Co je za ním, se posune, text nebo GIF nad ním zůstane."),
    "Open group": ("Opens the group to change the clips inside.", "Otevře skupinu, abys mohl upravit klipy uvnitř."),
    "Layers": ("What is in the group: tap a clip or a layer above it to add it or take it out, then Apply. A clip joins with the clips between, and only a clip at either end can leave. Hold a clip until it buzzes and slide to add many. This is the only way to add to a group or take something out.",
               "Co je ve skupině: ťukni na klip nebo vrstvu nad ním, přidáš ho nebo odebereš, pak Použít. Klip se přidá i s klipy mezi nimi a odebrat jde jen klip na začátku nebo konci. Když klip podržíš, až zavibruje, a přejedeš prstem, přidáš jich víc naráz. Jinak se do skupiny přidávat ani z ní ubírat nedá."),
    "Disable": ("Turns it off: it keeps its place on the timeline but shows and plays nothing.",
                "Vypne to: zůstane na místě v timeline, ale nic neukáže ani nepřehraje."),
    "Enable": ("Turns it back on.", "Zase to zapne."),
}
# What each tile in the Audio FX panel does (the names come from Model/AudioFXLibrary.swift).
EFFECTS = {
    "Autotune": ("Snaps a voice onto the notes of a key, the typical autotune sound. Vocoder and Robo add more. It finds the key by itself.",
                 "Srovná hlas na tóny stupnice, typický autotune zvuk. Vocoder a Robo přidají víc. Tóninu najde sám."),
    "Mosquito": ("Your voice as a mosquito at your ear: tiny, high and hard tuned.",
                 "Tvůj hlas jako komár u ucha: malý, vysoký a natvrdo naladěný."),
    "Buzzer": ("A synth buzzes instead of your voice and your words shape it.",
               "Místo hlasu bzučí syntezátor a tvoje slova ho tvarují."),
    "Fried": ("Blown out and distorted like a broken speaker, but not louder. Bass adds the boom.",
              "Přebuzený a zkreslený zvuk jako z rozbitého repráku, ale ne hlasitější. Basy přidají dunění."),
    "Echo": ("Repeats the sound from side to side. Time sets how far apart.",
             "Ozvěna: opakuje zvuk zleva doprava. Čas nastaví, jak daleko od sebe."),
    "Reverb": ("The sound of a place: a room, a hall or a church.", "Dozvuk místa: pokoj, hala nebo kostel."),
    "Voice pitch": ("A higher or deeper voice, up to an octave, at the same speed. Natural keeps it the same person. Voice changer.",
                    "Vyšší nebo hlubší hlas, až o oktávu, ve stejné rychlosti. Přirozeně: zůstane to stejný člověk. Změna hlasu."),
    "Phone": ("An old telephone line.", "Stará telefonní linka."),
    "Megaphone": ("A megaphone, Street adds the houses answering.", "Megafon, Ulice přidá ozvěnu od domů."),
    "Underwater": ("Muffled and wavy, like under the water.", "Tlumené a vlní se, jako pod vodou."),
    "Next door": ("The party next door: only the bass comes through the wall.", "Párty u sousedů: přes zeď projdou jen basy."),
    "Robot": ("A metallic robot voice. One note holds it on a single tone.", "Kovový hlas robota. Jeden tón ho drží na jedné výšce."),
    "Cassette": ("An old tape: it wobbles, hisses and drops out now and then.", "Stará kazeta: kolísá, šumí a občas vypadne."),
    "8D": ("The sound circles around your head. For headphones.", "Zvuk krouží kolem hlavy. Do sluchátek."),
    "Fan": ("Talking into a fan.", "Mluvení do větráku."),
    "Stutter": ("The starts of words get stuck and repeat, the sound stays in time.",
                "Začátky slov se zaseknou a opakují, zvuk zůstane v čase."),
    "Power cut": ("The power goes out: at the end the sound slows down to a stop. Or it comes back on: the sound starts from a stop and gets up to speed. Or both.",
                  "Výpadek proudu: na konci se zvuk zpomalí a zastaví. Nebo proud naskočí: zvuk se na začátku rozjede ze stání. Nebo obojí."),
    "Panning": ("Moves the sound to the left or right ear, for example the party behind the left wall. Pan, stereo, balance.",
                "Přesune zvuk do levého nebo pravého ucha, třeba párty za zdí vlevo. Panorama, stereo, balance, vlevo a vpravo."),
}
# Where a tool is found when the bar isn't the main way to it.
WHERE = {
    "Transition": {"en": "With nothing selected, tap the round button on a cut between two clips (or select a clip and tap Transition).",
                   "cs": "Když není nic vybrané, ťukni na kulaté tlačítko na střihu mezi dvěma klipy (nebo vyber klip a ťukni na Přechod)."},
}
PRO_NOTE = {"en": "Only in Advanced mode (Settings > Interface).", "cs": "Jen v režimu Pokročilý (Nastavení > Rozhraní)."}

# Panels that switches live in (file -> tool that opens it); settings files get "Settings > group".
PANELS = {
    "CaptionsSheet.swift": "Captions",
    "StyleSections.swift": "Captions",   # texts have the same controls
    "CropSheet.swift": "Crop",   # Invert lives in the crop (its own tool since 1.4 18)
    "FXSheet.swift": "Effects",
    "OverlaySheet.swift": "Edit",
}
# A few switches sit in a file with several panels.
PANEL_BY_TITLE = {"Remove noise": "Speech", "Enhance voice": "Speech"}
# Switches on the export page (opened by the Export button at the top right).
EXPORT_PAGE = {"HDR export", "BOMBOCUT end card"}
SETTINGS_FILES = {"UIMode.swift", "CloudSettings.swift", "DefaultsSettings.swift"}


def load_strings():
    d = json.loads((APP / "Localizable.xcstrings").read_text(encoding="utf-8"))
    cs = {}
    for k, v in d["strings"].items():
        u = v.get("localizations", {}).get("cs", {}).get("stringUnit", {})
        if u.get("value"):
            cs[k] = u["value"]
    return cs


CS = {}
MISSING = []
NO_TEXT = []


def both(en):
    if en not in CS:
        MISSING.append(en)
    return {"en": en, "cs": CS.get(en, en)}


LABEL = re.compile(r'label:\s*(?:[^"\n]*\?\s*)?"([^"]+)"(?:\s*:\s*"([^"]+)")?')


def tool_occurrences():
    """(label, context, pro) for every tool in the bottom bars."""
    raw = (APP / "Editor" / "EditorView.swift").read_text(encoding="utf-8").split("\n")
    # a ToolButton whose label is on the next line: read the two as one
    src = []
    for l in raw:
        if src and ("ToolButton(" in src[-1] or "ToolLabel(" in src[-1]) and "label:" not in src[-1]:
            src[-1] = src[-1] + " " + l.strip()
        else:
            src.append(l)
    # tools behind a small helper var (`audioFXButton`, `disableButton`): put their ToolButton lines in where
    # the bars use them
    helpers = {}
    for i, l in enumerate(src):
        m = re.match(r"\s*private var (\w+Button): some View \{", l)
        if m:
            body, depth = [], 0
            for x in src[i:]:
                depth += x.count("{") - x.count("}")
                if "ToolButton(" in x or "ToolLabel(" in x:
                    body.append(re.sub(r"\{[^{}]*\}\s*$", "", x).strip())
                if depth <= 0 and x is not src[i]:
                    break
            helpers[m.group(1)] = body
    if helpers:
        expanded = []
        for l in src:
            name = l.strip()
            expanded.extend(helpers[name] if name in helpers else [l])
        src = expanded
    sections = []  # (start line, end marker, fixed context or None)
    for i, l in enumerate(src):
        if "private var toolScroller" in l:
            sections.append((i, None))
        elif "private func soundTools" in l:
            sections.append((i, "sound"))
        elif "private var gapTools" in l:
            sections.append((i, "gap"))
        elif "private var adjustmentTools" in l:
            sections.append((i, "adjustment"))
        elif "private func stackTools" in l:
            sections.append((i, "stack"))
    out = []
    for start, fixed in sections:
        stack = []  # text of each open brace's line
        depth_started = False
        for l in src[start:]:
            ctx = fixed
            if ctx is None:
                # the row around all the bars (ToolRow(grouped: ... model.pick == nil) on the Mac) is not a branch
                joined = " ".join(x for x in stack if "ToolRow(" not in x)
                if "voiceover" in joined or "slip != nil" in joined or "model.pick" in joined:
                    ctx = "skip"
                elif "selectedAudioIndex" in joined:
                    ctx = "sound"
                elif "isAdjustment" in joined:
                    ctx = "adjustment"
                elif "selectedOverlayIndex" in joined:
                    ctx = "layer"
                elif "captionsSelected" in joined:
                    ctx = "captions"
                elif "selectedStackIndex" in joined:
                    ctx = "stack"
                elif "selectedIndex" in joined:
                    ctx = "clip"
                elif "} else {" in joined:
                    ctx = "none"
                else:
                    ctx = "skip"
            if ("ToolButton(" in l or "ToolLabel(" in l) and ctx != "skip":
                pro = any(re.search(r"\bif pro\b", s) for s in stack) or bool(re.search(r"\bif pro\b", l))
                for m in LABEL.finditer(l):
                    for lab in m.groups():
                        if lab:
                            out.append((lab, ctx, pro))
            for ch in l:
                if ch == "{":
                    stack.append(l)
                    depth_started = True
                elif ch == "}":
                    if stack:
                        stack.pop()
            if depth_started and not stack:
                break
    return out


def tips():
    src = (APP / "Home" / "ImportWait.swift").read_text(encoding="utf-8")
    return re.findall(r'ImportTip\(text: "([^"]+)"', src)


ROBO = "static let robo = true" in (APP / "Engine" / "MusicFeature.swift").read_text(encoding="utf-8")


def switches():
    """(title, subtitle, where, tool) for every OnOffRow with a description."""
    out = []
    for f in sorted(APP.rglob("*.swift")):
        text = f.read_text(encoding="utf-8")
        for m in re.finditer(r'OnOffRow\(title:\s*"([^"]+)",\s*subtitle:\s*"([^"]+)"', text):
            title, sub = m.group(1), m.group(2)
            # behind a feature that's off in this build (the robo song): the user never sees it
            if not ROBO and "if MusicFeature.robo" in text[max(0, m.start() - 400):m.start()]:
                continue
            where, tool = None, None
            if f.name in SETTINGS_FILES:
                groups = re.findall(r'group\("([^"]+)"\)', text[:m.start()])
                group = groups[-1] if groups else {"CloudSettings.swift": "iCloud", "DefaultsSettings.swift": "Defaults"}.get(f.name)
                where = {"en": "Settings", "cs": CS.get("Settings", "Nastavení")}
                if group:
                    g = both(group)
                    where = {"en": where["en"] + " > " + g["en"], "cs": where["cs"] + " > " + g["cs"]}
            elif title in EXPORT_PAGE:
                where = {"en": "On the export page: tap Export at the top right.",
                         "cs": "Na stránce exportu: ťukni na Export vpravo nahoře."}
                tool = "@export"
            else:
                tool = PANEL_BY_TITLE.get(title) or PANELS.get(f.name)
                if tool:
                    t = both(tool)
                    where = {"en": "In the %s panel" % t["en"], "cs": "V panelu %s" % t["cs"]}
            out.append((title, sub, where, tool))
    return out


def effects():
    """The names of the tiles in the Audio FX panel, in its order (English keys)."""
    src = (APP / "Model" / "AudioFXLibrary.swift").read_text(encoding="utf-8")
    body = src[src.index("extension AudioFXKind"):]
    body = body[body.index("var title: String"):]
    return ["Autotune"] + re.findall(r'case \.\w+: return "([^"]+)"', body[:body.index("    }\n\n")])


def strip_tip(s):
    s = re.sub(r"^Tip:\s*", "", s)
    return s[:1].upper() + s[1:]


def build():
    global CS
    CS = load_strings()
    entries = []

    tip_texts = tips()
    occ = tool_occurrences()
    labels = []
    for lab, _, _ in occ:
        if lab not in labels:
            labels.append(lab)
    for lab in labels:
        ctxs = [c for c in PRIORITY if any(o[0] == lab and o[1] == c for o in occ)]
        primary = ctxs[0]
        pro = all(o[2] for o in occ if o[0] == lab and o[1] == primary)
        related = [t for t in tip_texts if re.search(r"\b" + re.escape(lab) + r"\b", t)][:2]
        own = TOOLS.get(lab)
        if not own:
            NO_TEXT.append(lab)
        en_text = " ".join(([own[0]] if own else []) + [strip_tip(t) for t in related])
        cs_text = " ".join(([own[1]] if own else []) + [strip_tip(both(t)["cs"]) for t in related])
        where = dict(WHERE.get(lab) or CONTEXTS[primary])
        where = {"en": where["en"], "cs": where["cs"]}
        if pro:
            where = {k: where[k] + " " + PRO_NOTE[k] for k in where}
        entries.append({
            "id": tool_id(lab),
            "kind": "tool",
            "title": both(lab),
            "text": {"en": en_text, "cs": cs_text},
            "where": where,
            "anchor": tool_id(lab),
            "context": primary,
            "until": "tool." + CONTEXTS[primary]["until"],
            "contexts": ctxs,
            "pro": pro,
        })

    fx_contexts = [c for c in PRIORITY if any(o[0] == "Audio FX" and o[1] == c for o in occ)]
    for name in effects():
        own = EFFECTS.get(name)
        if not own:
            NO_TEXT.append(name)
        where = CONTEXTS[fx_contexts[0]]
        entries.append({
            "id": "effect." + re.sub(r"[^a-z0-9]+", "-", name.lower()).strip("-"),
            "kind": "effect",
            "title": both(name),
            "text": {"en": own[0], "cs": own[1]} if own else {"en": "", "cs": ""},
            "where": {"en": "In the Audio FX panel. " + where["en"], "cs": "V panelu Audio FX. " + where["cs"]},
            "anchor": "tool.Audio FX",
            "context": fx_contexts[0],
            "until": "tool." + where["until"],
            "contexts": fx_contexts,
            "pro": False,
        })

    for t in tip_texts:
        b = both(t)
        entries.append({
            "id": "tip." + re.sub(r"[^a-z0-9]+", "-", strip_tip(t).lower())[:48].strip("-"),
            "kind": "tip",
            "title": None,
            "text": {"en": strip_tip(b["en"]), "cs": strip_tip(b["cs"])},
            "where": None, "anchor": None, "context": None, "until": None, "contexts": [], "pro": False,
        })

    for title, sub, where, tool in switches():
        ctx = None
        if tool == "@export":
            entries.append({
                "id": "switch." + re.sub(r"[^a-z0-9]+", "-", title.lower()).strip("-"),
                "kind": "switch", "title": both(title), "text": both(sub), "where": where,
                "anchor": "editor.export", "context": "editor", "until": None, "contexts": [], "pro": False,
            })
            continue
        if tool:
            ctx = next((c for c in PRIORITY if any(o[0] == tool and o[1] == c for o in occ)), None)
        entries.append({
            "id": "switch." + re.sub(r"[^a-z0-9]+", "-", title.lower()).strip("-"),
            "kind": "switch",
            "title": both(title),
            "text": both(sub),
            "where": where,
            "anchor": ("tool." + tool) if tool and ctx else None,
            "context": ctx,
            "until": ("tool." + CONTEXTS[ctx]["until"]) if ctx else None,
            "contexts": [ctx] if ctx else [],
            "pro": False,
        })

    # the same switch in two panels (Shadow in texts and captions...) only once
    seen, unique = set(), []
    for e in entries:
        if e["id"] in seen:
            continue
        seen.add(e["id"])
        en = (e["title"] or {}).get("en")
        if en in ALSO:
            e["also"] = ALSO[en]
        unique.append(e)
    return {"version": 1, "source": "tools/helper-kb.py", "entries": unique}


def anchors_in_app():
    ids = set()
    consts = {}
    guides_src = (APP / "Helper" / "HelperGuides.swift").read_text(encoding="utf-8")
    for m in re.finditer(r'static let (\w+) = "([^"]+)"', guides_src):
        consts[m.group(1)] = m.group(2)
    for f in APP.rglob("*.swift"):
        for m in re.finditer(r"(?:\.helperAnchor\(|\banchor: )HelperAnchor\.(\w+)(?:\)|, (?:if|action):)", f.read_text(encoding="utf-8")):
            if m.group(1) in consts:
                ids.add(consts[m.group(1)])
    # anchor: parameter of HelperButton
    for f in APP.rglob("*.swift"):
        for m in re.finditer(r"HelperButton\(anchor: HelperAnchor\.(\w+)", f.read_text(encoding="utf-8")):
            ids.add(consts[m.group(1)])
    for lab, _, _ in tool_occurrences():
        ids.add(tool_id(lab))
    return ids, consts, guides_src


def check_guides():
    """Every anchor a guide or step points at has to be marked somewhere in the app."""
    ids, consts, src = anchors_in_app()
    problems = []
    for m in re.finditer(r"HelperAnchor\.(\w+)(?!\()", src):
        name = m.group(1)
        if name in consts and consts[name] not in ids:
            problems.append("anchor %s (%s) is used by a guide but no view is marked with it" % (name, consts[name]))
    for m in re.finditer(r'HelperAnchor\.tool\("([^"]+)"\)', src):
        if tool_id(m.group(1)) not in ids:
            problems.append('tool "%s" is used by a guide but there is no such tool in the editor' % m.group(1))
    for c in CONTEXTS.values():
        if "tool." + c["until"] not in ids:
            problems.append('context tool "%s" is not in the editor' % c["until"])
    return sorted(set(problems))


def main():
    kb = build()
    text = json.dumps(kb, ensure_ascii=False, indent=1) + "\n"
    problems = check_guides()
    missing = sorted(set(MISSING))
    if "--check" in sys.argv:
        ok = True
        if not OUT.exists() or OUT.read_text(encoding="utf-8") != text:
            print("Knowledge.json is out of date: run python3 tools/helper-kb.py and commit it")
            ok = False
        for p in problems:
            print(p)
            ok = False
        for m in missing:
            print("no Czech text for: " + m)
            ok = False
        for t in sorted(set(NO_TEXT)):
            print('tool "%s" has no line in TOOLS or EFFECTS (what it does, English and Czech)' % t)
            ok = False
        print("Helper knowledge: %d entries, %s" % (len(kb["entries"]), "OK" if ok else "PROBLEMS"))
        sys.exit(0 if ok else 1)
    OUT.write_text(text, encoding="utf-8")
    kinds = {}
    for e in kb["entries"]:
        kinds[e["kind"]] = kinds.get(e["kind"], 0) + 1
    print("wrote %s: %s" % (OUT.relative_to(ROOT), kinds))
    for p in problems:
        print("PROBLEM: " + p)
    for m in missing:
        print("no Czech text for: " + m)
    for t in sorted(set(NO_TEXT)):
        print('PROBLEM: tool "%s" has no line in TOOLS or EFFECTS' % t)


if __name__ == "__main__":
    main()
