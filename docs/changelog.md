# Changelog (update logy)

Pravidla: bez emoji, odrážky "-", Deadpan postava = "the green guy". Ke každé verzi EN + CS a krátký blok "NEW IN 1.x" pro App Store.

Starší verze (1.0 až 1.3.1) jsou v claude.ai Projektu. Až budou v `project-docs/`, doplnit sem.

## Mac (rozpracováno, větev `mac`, vyjde s 1.4)

- Sound library on the Mac: a Sounds tab next to Media, Effects and Assets. Music, Sound effects and Liked, categories, search (Cmd+F). Click a sound to hear it, click again or press Space to stop, double-click adds it at the playhead, or drag it onto the timeline. Heart the ones you like. Tiles, rows or a list, like Media. Sounds inside the app work offline, the rest download once.
- Add sound and Sound library in the Sound category of the tool bar, in the + of the sound track and in the Clip menu (Shift+Cmd+A from Files, Shift+Cmd+L the library)
- Music (robo songs) is off on the Mac too, like on the iPhone
- Music on the Mac: a Music tab next to Media, Effects and Assets. Search any song, click it to hear its robo version, add it to the sound track: its beats are marked and the project BPM grid lines up with it on the timeline
- Listen on the Mac: play the real song out loud near your Mac (about 10 seconds, it can recognize the song), or drag a song file or a screen recording in from the Finder. Works for a song you just picked and for the robo song selected on the timeline. Nothing is kept
- Everything new from the iPhone 1.4 is on the Mac too: caption presets with live previews, moving previews of transitions, effects and ways in / out, Captions right after Split
- Track and clip colors like in DaVinci Resolve: 16 colors. Right click a track's header > Track color and everything in it takes the color (a strip on the header, tinted clips, colored texts and sounds). Right click a clip, text, sound or caption line > Clip color, on one or on all selected clips at once. A clip's own color wins over its track's
- Tracks like DaVinci: double click a track's name to rename it, set the track volume in dB up to +32 dB (right click > Track volume), Option-click M or S to mute or solo only that track, Shift-click a lock to lock every track. Right click a header for all of it
- Volume in dB on the Mac, like the iPhone: from silence through 0 dB (the middle) up to +32 dB, louder than the original sound, distorted on purpose when pushed hard. Type a value like -3.5 into the field, drag it sideways, double click the slider for 0 dB. In Properties, the Volume panel and the Sound panel
- Project BPM on the Mac: type in the tempo, tap it, put the first beat at the playhead, pick the bar (2/4 to 6/8) and how dense the grid is. Beats and bars show as faint lines across the timeline with a lime notch on every bar, and clips, texts, sounds, captions and keyframes snap to them (N turns snapping off, hold Cmd to place freely). It lives in Properties when nothing is selected and in the Beats panel
- The timeline is a free canvas (branch `mac-tracks`): drag any clip up out of V1 into any video track, and a video down from a track into V1. No "To layer" button any more
- Every video shows its frames, in V1 and in every track above it
- Each video's sound sits on its own sound track right under the videos (A1 for V1, then one for each video track), linked to its video: it moves and trims with it. Right click: Detach sound or Mute
- Scrolling over the timeline: Shift + wheel changes the track height, Option + wheel zooms in time, Control + wheel or the side wheel and trackpad moves along the timeline, the plain wheel scrolls the tracks up and down
- Zooming and playing are smooth now, even in long projects
- View > Snapping (N): clips, layers, sounds, captions and keyframes snap to the playhead and to each other's edges. Hold Cmd while dragging to place freely
- Animation band: keyframes snap to the playhead and cuts, left and right arrows move picked keyframes one frame, double click a keyframe to type its exact value
- The Speed panel's curve shows its first and last points whole
- BOMBOCUT běží na Macu s čipem M (macOS 26 a novější), zatím jen testovací build
- Mouse and trackpad in the timeline: pinch zooms, Cmd + wheel zooms around the pointer. Resize arrows over trim handles, J / K / L to play backwards, stop and play faster, a File menu with New project, Import and Export, Cmd+, for Settings
- The window opens at a comfortable size, can't get too small for the editor, and shows the project's name. Texts say "on your Mac" (and "v Macu" in Czech)
- Drag videos, pictures and music from the Finder into the window: on the home screen they make a new project, in the editor they're added. Save an export to any folder
- The editor uses the wide window: tool panels open on the right next to the video, the timeline keeps the whole width
- Its own one-time purchase for the Mac, no subscription, nothing locked: 7 free days on the Mac (a trial used on iPhone doesn't count), then 24.99, or 14.99 if you already own BOMBOCUT on iPhone. Buying the Mac version unlocks iPhone and iPad too
- The tool bar (Split, Filters, Effects...) sits between the player and the timeline, the timeline reaches the bottom of the window. Tools are grouped: cutting, text and captions, frame, look (Adjust first, always there on the Mac), sound
- A workspace left of the video: your media with your own folders and colors (the color shows on the clips in the timeline), effects and transitions to click on, and a spot for your own library to come. Its buttons (Media, Effects, Transitions, Assets) sit in the top bar with their names
- Edit with Claude: switch on "Let Claude edit with you" in Settings and Claude Desktop or Claude Code on your Mac can read the open project and its captions, look at frames, cut, split, change speed and volume, fix captions and add texts. Every edit is one undo step. Off until you switch it on, only apps on your Mac can connect
- A quiet strip along the bottom of the editor (where a hidden Dock slides up): the project's name, how busy the Mac is, memory and free disk, with Storage and Settings in the corner
- Vertical videos can get a big player on the left as tall as the window, with the workspace, panels and timeline beside it (one click in the top bar)
- The tool bar sits in the middle, sorted into groups (cutting, look, frame, text, sound) with a faint line between them and a soft color for each group
- The timeline works like a desktop editor (branch `mac-tracks`): time 0 sits at the left edge right after the track headers and the playhead moves along it. Playing past the right edge turns a page. The wheel and trackpad move the view, click or drag anywhere to move the playhead
- Bigger rows you can read: clips, texts, sound and captions are taller and their labels bigger. Shift + wheel (was Option) or the slider above the track headers makes all rows taller or shorter
- Captions have their own band at the top of the timeline, with a line under it
- Drag the line above the tool bar to make the timeline taller or shorter (double click: back to the usual 38 % of the window). Rows that don't fit scroll up and down with the wheel
- Bigger track headers. The + for clips, texts and pictures, and sound sit in the track headers
- One set of text sizes on the Mac and the iPhone's font weight: no more random big and tiny texts, nothing looks like a placeholder
- The first time you open a project, pick how big the controls should be (three sizes with a small preview). Change it any time in View > Control size. Normal is the default now, also on a 4K monitor
- A new home screen for the Mac: your projects in a grid of big previews, a tile for a new project (Files, Photos or drop videos), Storage, Settings and About as buttons in the bar
- The welcome screens, the home screen and the size card share one style: the same buttons, edges and titles
- Caption presets (Clean, Punch, Box) are there on a new Mac too, so captions get their highlight, pop and slide like on the iPhone
- Search your projects on the home screen (Cmd+F)
- Tool panels line up: slider rows the same height and gap everywhere, bold section headings, numbers with units and a decimal comma in Czech, help written for the mouse
- Track headers left of the timeline (branch `mac-tracks`, comes with video in upper tracks): V1 for the clips, V2, V3... for the layers, A1, A2... for sound, C1... for captions. Hide a video row or captions with the eye, lock any row, Mute, Solo and a volume bar for each sound row. The preview and the export follow, and so does the iPhone
- Tool panels use the tall space on the right: Text shows its presets, font and style at once, Captions has Style and Presets on one page, Adjust shows every slider together, filters, transitions and animations sit in a grid across the panel
- Assets: a browser with categories down the side (text styles, caption styles, filters, effects, transitions, Stacks, sounds, pictures). Click a tile and it goes into your project
- Your own library: drop logos, pictures, music and sounds into Assets and they're there in every project
- Click and drag on the timeline to move the playhead, on the ruler, in an empty spot or over a clip, like in other editors. A short click on a clip still selects it
- An Inspector right of the video, like in DaVinci Resolve: click a clip, text, layer or sound and its position, scale, rotation, crop, blend mode, opacity, speed and volume are right there as sliders. Values keyframe the same way as in the panels. Tool panels open in the same spot, the Inspector button in the top bar hides it
- A Clip tab next to Media, Effects, Transitions and Assets: every tool for what you selected (effects, speed, mask, colors, sound...) with its name, not only in the bar at the bottom
- Socials overlay and guides moved under the player, next to play
- Right click everywhere: clips, transitions, texts and layers, sounds, caption lines, track headers, empty timeline, and the effects, transitions, styles and filters in the browser. Put an effect on every clip or a transition on every cut in one go
- Drag effects, filters and transitions from the browser straight onto a clip or a cut, and media, sounds and pictures onto the timeline
- Disable is its own button in the tool bar, the Other category is gone
- Find a feature: your recently used ones on top, and while searching also what doesn't fit the selection (grey, with what to do, e.g. "Select a clip"). Log filters only for Log footage, VHS says which is the effect and which the filter
- A text's tool for coming in and going out is called In / Out on the Mac, not Transition. Right click menus show the keyboard shortcuts
- Media tab: tiles, rows with details (length, size, frame rate, date, uses) or the plain list, sorted by timeline order, name, date, length, kind or uses
- Animation right in the timeline (branch `mac-tracks`): Ctrl+V, the curve button or the little button on a selected clip opens a band under the clips. Every keyframe is a diamond, the values that change (position, scale, opacity, Adjust...) are real curves of what plays, with what they are at the playhead next to them. Click, Shift-click or draw a box to pick keyframes, drag them to another time or value, right click for Linear, Ease, Quad or Bezier, Delete removes, double click adds. Works for clips, texts, pictures, videos and Stacks
- The speed curve in the same band: drag its points up for faster and down for slower, the clip's new length shows while you drag
- Return confirms: the main button of dialogs, Export, Settings and the first setup reacts to Return (deleting still needs a click)
- The first setup is a small window in the middle of the screen, like a setup window in a desktop app: the BOMBOCUT cast on top, everything close together, the buttons at the bottom right. Return goes on, Esc goes back or picks Later. Languages are a grid you see at once, Basic and Advanced two cards to click. When you are done, the window grows to the editor
- Bigger controls on big screens: View > Control size (Normal, Larger, Largest). On a monitor wider than 2000 points it starts at Larger. The top bar, the tool bar, the workspace buttons, the time under the video, the status strip and the panel titles grow with it
- Each control in one place: play, previous and next cut, the time and full screen sit under the video. Undo and redo are buttons on the left of the tool bar (Cmd+Z still works), the keyframe, the easing curve, delete and timeline zoom on its right. Panels have their name and a cross on top, no check and no floating buttons
- Drag the edge of the workspace or of a panel to make it wider or narrower, double-click the edge to put it back
- Panels like a Mac inspector: every slider is one low row with its name on the left and a number field on the right. Click the number to type a value (Return sets it, Esc leaves it), drag it sideways to change it, use the arrow keys while typing. Double-click a slider or its name to put it back
- Find a feature: press Shift+Space anywhere (or Edit > Find a feature) and type. Effects, transitions, filters, text and caption styles, animations, tools and your library in one list, only what works for what you selected. Return or a click puts it on, Esc closes. Accents and case don't matter
- Select more clips at once: Cmd-click adds a clip, Shift-click everything up to it. An effect, filter, animation or transition from Find a feature goes on all of them as one undo step
- Text inside the panels follows View > Control size too: at Larger and Largest everything in Adjust, Text, Captions, Filters, Speed, Volume and the other panels grows, not just the frame. Nothing in a panel is smaller than 10 points
- Section headings and "Reset" look the same in every panel, and help text no longer runs under the scroll bar
- The tool bar sorts its tools into categories: cutting (Split, Speed, Freeze, Reverse, Duplicate...) stays in the bar, Text & captions, Frame, Look and Sound are one colored button each. Point at one (or click it) and its tools pop up right above the bar, move away and they close. A category glows lime when one of its tools is on. Adding music or a sound with nothing selected is "Add sound" in the Sound category Everything fits on a 13" MacBook, nothing hides under a More button. Every tool of the bar is also in the Clip menu in the menu bar
- Slimmer bars: the top bar, the tool bar, the player row and the status strip take about 40 points less on a 13" screen (the video gets it for now), panels start a bit narrower (360)
- The workspace keeps one width for every tab, so the video no longer jumps when you open Assets. Media rows are bigger with a square picture, and under them a spot to drop files from the Finder (or click to import)
- One place for each thing: Assets no longer repeat effects, transitions and filters (they have their own tab or panel), the Speed panel has no own undo, redo and play (the tool bar and the space bar do it), and its delete button says "Delete point". With a point picked, the Delete key deletes the point, not the clip, and after Cmd+Z the panel shows the speed the clip has now

## Video v horních stopách (rozpracováno, větev `v1.4-tracks`, půjde do 1.4)

NEW (návrh, EN)
- Video is video wherever it sits: a video in an upper track gets the same tools as a clip, in the same order.
- AutoZoom, Fill / Fit, Effects (Camera Shake, Mosaic, VHS), Reverse, Freeze and Stabilize for videos and pictures in upper tracks.
- Keyframe Adjust on layers, like on clips: color and effects change over time.
- Speech cleanup, sound fades, Keep pitch, Remove silence and Sound from video for videos in upper tracks.
- Move a video down into the main track, or a clip up into a layer, with one tap.

NOVĚ (návrh, CS)
- Video je video, ať leží kdekoli: video v horní stopě má stejné nástroje jako klip, ve stejném pořadí.
- AutoZoom, Vyplnit / Přizpůsobit, Efekty (Camera Shake, Mosaic, VHS), Pozpátku, Freeze a Stabilizace pro videa a obrázky v horních stopách.
- Keyframy pro Adjust u vrstev jako u klipů: barvy a efekty se mění v čase.
- Úklid hlasu, náběh a doznění zvuku, Zachovat výšku tónu, Odstranit ticho a Zvuk z videa pro videa v horních stopách.
- Video jedním klepnutím dolů do hlavní stopy, klip nahoru do vrstvy.

## Sound library (Bombo Library) and the sound tools (větev `claude/ios-14-17-bombo-library`, půjde do 1.4)

EN
- Sound library: free music and sound effects right in the editor. Music, Sound effects and Liked, categories (Hits, Whoosh, UI, Cinematic, Funny, Classical, Ragtime, Lo-fi and more) and search. Tap a sound to hear it, + puts it at the playhead.
- Everything in the library is CC0 or public domain: it stays in your export, no credits needed. Each sound shows its license, author and source.
- A sound from the library is a normal sound: Volume, Fades, Split, Speed and Effects all work.
- Heart a sound to find it in Liked. Sounds you used once work offline, and a starter set is inside the app, so the library works with no internet too.
- Famous classical pieces are marked: platforms may flag them by mistake.
- The Audio button is now two: Add sound (from Files or the sound of a video) and Sound library. The + on the sound row has both.

CS
- Knihovna zvuků: hudba a zvukové efekty zdarma přímo v editoru. Hudba, Zvukové efekty a Oblíbené, kategorie (Údery, Švihy, Rozhraní, Filmový, Vtipné, Klasika, Ragtime, Lo-fi a další) a hledání. Ťukni na zvuk a uslyšíš ho, + ho dá na playhead.
- Všechno v knihovně je CC0 nebo volné dílo: zůstane v exportu, bez uvádění autora. U každého zvuku je licence, autor a zdroj.
- Zvuk z knihovny je obyčejný zvuk: Hlasitost, Fade, Rozdělit, Rychlost i Efekty fungují.
- Srdíčkem si zvuk uložíš do Oblíbených. Jednou použité zvuky jdou offline a startovní sada je přímo v appce, takže knihovna jde i bez internetu.
- Známá klasika má štítek: sítě ji můžou omylem nahlásit.
- Tlačítko Zvuk je teď dvě: Přidat zvuk (ze Souborů nebo zvuk z videa) a Knihovna zvuků. Plus u řádku zvuku má obojí.

Interní (ne do update logu): Hudba (robo písničky) je v 1.4 vypnutá, starý projekt s robo písničkou se otevře bez ní.
## Android 1.4 (větev `claude/android-13-parita`, interní, bez vydání)

- The sound row on the timeline is always there, with a + beside it: From Files, From a video in Photos, Sound library.
- Export: HDR export. 10-bit HEVC, HDR footage keeps its bright highlights on HDR screens. Remembered for the next export. If the phone can't record HDR, the video is saved in standard color and the export says so.
- Export without HDR turns HDR footage into standard color, like the iPhone.

## Android 1.4 (větev `claude/android-12-parita`, interní, bez vydání)

- Speed: Smooth slow motion. A slowed clip gets new frames between its own, so it doesn't stutter (on Android each new frame mixes the two frames around it).
- The Translate tab glows once right after captions are made.
- Export: while the end card can't stay off, a "Buy for 9.99 to keep it off" button sits right under it. Buy there and the card goes off and stays off.
- Add sound instead of Audio: from Files or the sound of a video.
- Sound library (Bombo Library): free music and sound effects, CC0 or public domain. Music, Sound effects and Liked, categories, search, tap to hear, heart, + at the playhead, license and source for each sound. A starter set is inside the app, the rest downloads once and then works offline.

## Android 1.4 (větev `claude/android-11-parita`, interní, bez vydání)

- The captions panel has tabs like on the iPhone: Text (every line of the track, Regenerate beside each line, delete), Style, Translate and Presets. Captions, a clip's Captions and the caption tools open it.
- Presets as cards that show the look, and your own presets: Save makes one from how your captions look now, hold a preset to update it or delete it.
- Caption presets the second time: Brainrot (Luckiest Guy, white words, the word being said jumps in yellow, green or purple), Box highlight (the box pops onto the spoken word with a soft shadow), Mixed font (words write on, the word being said in a second font), Cinematic 2 (Barlow on a black bar that hugs the letters), Popping (Nunito Black).
- Style > Color > Spoken word in color (one to six colors) and Style > Font > Two fonts (Font 1 and Font 2), for any captions.
- Caption animations as small live previews. Tap one to see it on your video.
- With nothing selected, every cut has a round button: grey adds a crossfade and opens Transition, white opens the transition that is there.
- Captions right after Split in the clip and Stack tools.
- The BOMBOCUT end card after your last clip when exporting (switch on the export page).
- Fix: captions no longer stop with "Could not read the audio" when a clip has no sound track; with no sound at all it says there is nothing to listen to.
- Fix: the app no longer closes when a transition is added while the preview is busy.

## Android 1.4 (větev `claude/android-10-parita`, interní, bez vydání)

- Captions for one clip: Captions on a clip listens to that clip only. With captions already in the project, you pick the track they go onto or a new one first; the timeline shows where they will land (a dashed lane for a new track).
- The Captions button with captions already made asks which track to edit, or makes a new track.
- Caption style in sections like on the iPhone: Layout, Font, Color, Outline, Shadow, Box, Animation. New: letter and line spacing, outline width, shadow opacity, blur, distance and angle, box opacity.
- Fix: curves and HSL in Adjust > Advanced now change the picture (before, only the panel changed).
- A stabilized Stack keeps its texts, pictures and videos with its picture, and its crop follows too.
- Export starts from your first clip (Same as your first clip: its size, frame rate and codec).

## Android 1.4 (větev `claude/android-09-parita`, interní, bez vydání)

- Apply to on layers and sounds: next to All overlays / All texts / All sounds there is Pick overlays / Pick texts / Pick sounds. Tap the ones that should take it, then the check mark.
- Apply to in Composite: the whole look of a layer (blend, opacity, behind subject, way in and out) goes to other layers.
- A Stack's crop cuts its video layers too.
- Export like on the iPhone: presets, or resolution (up to 4K or your own width and height), frame rate, bitrate (automatic or your own) and codec (H.264 or HEVC), with the size it will be.
- The text panel has tabs: Text, Font (with size, letter spacing and line spacing), Style and Presets.

## Caption presets: Brainrot and Mixed font (větev `claude/ios-14-14-brainrot-mixed`, půjde do 1.4)

EN
- Brainrot: the words are white, the word being said jumps in a color of its own: yellow, green or purple, mixed up but always the same for the same word in the preview and the export.
- Pick the colors yourself: Style > Color > Spoken word in color, one to six colors. Works with any preset.
- Mixed font: the words write on one by one as they are said, and the word being said is in the second font (no more guessing which word gets it).
- Pick both fonts: Style > Font shows Font 1 and Font 2. Two fonts can be turned on for any preset.

CS
- Brainrot: slova jsou bílá, právě vyslovené slovo poskočí ve své barvě: žlutá, zelená nebo fialová, namíchané, ale stejné slovo má vždy stejnou barvu v náhledu i v exportu.
- Barvy si vybereš sám: Styl > Barva > Mluvené slovo barevně, jedna až šest barev. Jde to u každého presetu.
- Mixed font: slova naskakují jedno po druhém, jak zazní, a právě vyslovené slovo je druhým písmem (žádné hádání, které slovo ho dostane).
- Obě písma jdou vybrat: Styl > Písmo ukazuje Písmo 1 a Písmo 2. Dvě písma jdou zapnout u každého presetu.

## Android 1.4 (větev `claude/android-08-parita`, interní, bez vydání)

- Fix: captions for one clip whose sound was taken out (Sound from video) heard nothing. The sound under the clip is heard now, and with nothing to hear the panel says the clips are muted.
- Pick clips in Mask, Motion blur, AutoZoom and Speech, like Speed.
- Apply to on layers: a picture's or video's mask, a video's speed, a layer's placement (with its keyframed moves) and a text's font go to the other layers. A sound's Remove noise goes to every sound.
- A Stack's crop cuts its texts and pictures too, and its keyframed colors move on its video layers.

## Android 1.4 (větev `claude/android-07-parita`, interní, bez vydání)

- Adjust like on the iPhone: Basic, Advanced (curves for all colors or red, green, blue, and HSL per color) and Effects, Reset for one tab or everything, Apply to all clips or the clips you pick. Stacks have Adjust too.
- The preview follows your finger while you drag an Adjust or filter slider.
- With keyframes, Adjust changes the keyframe under the playhead or adds one there.
- The filter's own sliders: strength, your saved filter's sliders, a filter's grain, vignette and halation, Delete filter.
- Clip and Stack opacity now shows, and a clip's way in from black at the start of the video and out to black at the end. Transition has Start and End.
- Stacks: crop, Speed, Captions, Sound from video, Transition (its own way in and out), Freeze. Its look, filter and film effects go on its texts, pictures and videos too. Trimming a Stack keeps its layers on their frames.
- Film effects on picture layers, Slip on video layers, text presets, type the clip's length in Speed, hold Fill for Fill all or Fit all clips, Reset for moved captions.
- Apply to in Speed, Volume, Transition, Crop, Filters, texts (the look) and sounds (fades).

## Android 1.4 (větev `claude/android-06-parita`, interní, bez vydání)

- Chroma key in the Mask panel: green or blue screen, or any color picked from the video with the eyedropper, with strength, softness, spill removal, shrink / grow, feather, fill holes and Show matte. Clips, Stacks and picture and video layers.
- Stacks: Mask, Stabilize, AutoZoom and Track on the whole Stack, Layers (texts, pictures and videos that belong to the Stack) and Open stack.
- Drag on the preview: AutoZoom's start and end frames, a box around the subject for Track, the lime outline of the subject while the mask is tuned.
- Mask > Files: the matte, or the cut-out on a green screen, saved to the gallery or added back as a layer.
- Vignette, grain, chroma, halation, bloom, clarity and texture now show on Android, the filters' grain and vignette too. Adjust has the Effects tab.
- Save as filter in Adjust: your own looks under Mine in Filters.
- Crop on picture and video layers, colors that change between keyframes, keyframes and easing for Stacks and layers, a full-screen font picker.
- Fix: the mask, keyframed moves, stabilization and Track on clips that don't start at 0 read the wrong moment.

## Music / Hudba (větev `claude/ios-robo-proxy`, půjde do 1.4)

NEW (EN, draft)
- Music: search any song like on Instagram, tap it to hear it and Add. BOMBOCUT plays the whole thing as its own silly 8-bit robo version, right on your iPhone. Same tempo, same bar lines, same verses, choruses and drops, in the song's key. Bleeps, bloops, laser zaps on every chorus and a robot shouting BOMBO before the drop.
- The robo song lands under your video with every beat marked, its parts named on the timeline (Verse 1, Chorus 2, Drop...) and the project BPM set, so cuts snap to the beat.
- Pick where the song starts (the chorus, the drop, any bar), nudge the beat or tap along with the real song to line it up.
- Export goes out without music by default, and BOMBOCUT tells you where to start the real song in Instagram or TikTok, so the cuts land on its beat. Or keep the robo song in, as a joke.
- Song search is online. Your videos never leave your phone. The privacy policy now says exactly what Music sends.
- Sharper beat finding: a new beat and bar model runs right on your iPhone and reads the beat, bars and key from the song you let it hear.
- The robo song starts from the song's details (title, length, tempo when known); let BOMBOCUT hear the real song for a few seconds, or pick a screen recording, and the beat, bars and key line up with it.
- Listen: play the real song out loud (on another phone, a speaker, or Spotify and Apple Music on the same iPhone) and about 10 seconds later the robo song's beats and bars line up with it, for the whole song. The sound stays in memory and is gone right after, nothing is saved or sent.
- Listen from a screen recording or a song file: pick it and the whole song is read in a few seconds, big moments included. The sound isn't kept.
- Until BOMBOCUT has heard the song, a small tip next to the robo song says it's a rough guess and points to Listen or a screen recording.
- With song recognition on (needs the internet), Listen works from anywhere in the song, and BOMBOCUT knows where in the song you are.
- Under the search results, a short line says where the song data comes from (Deezer, iTunes).

NOVÉ (CS, návrh)
- Hudba: vyhledej jakoukoli písničku jako na Instagramu, ťukni pro poslech a Přidat. BOMBOCUT ji přímo v iPhonu zahraje celou jako vlastní praštěnou 8-bit robo verzi. Stejné tempo, stejné takty, stejné sloky, refrény a dropy, v tónině písničky. Pípání, laserové zapy na každý refrén a robot, který před dropem zařve BOMBO.
- Robo písnička se vloží pod video s vyznačenými dobami, s pojmenovanými částmi na timeline (Sloka 1, Refrén 2, Drop...) a s nastaveným BPM projektu, takže se střihy přichytávají do rytmu.
- Vyber, odkud písnička hraje (refrén, drop, kterýkoli takt), posuň rytmus nebo ho srovnej ťukáním do pravé písničky.
- Export odejde bez hudby a BOMBOCUT ti řekne, od kolika pustit pravou písničku v Instagramu nebo TikToku, aby střihy padly do rytmu. Nebo si robo písničku nech ve videu, jako vtip.
- Hledání písniček jde přes internet. Tvoje videa nikdy neopustí telefon. Zásady ochrany soukromí teď přesně říkají, co Hudba posílá.
- Přesnější rytmus: nový model na doby a takty běží přímo v iPhonu a z písničky, kterou mu pustíš, pozná doby, takty i tóninu.
- Robo písnička vychází z údajů o písničce (název, délka, tempo, když je známé). Nech BOMBOCUT pár sekund poslouchat pravou písničku, nebo vyber záznam obrazovky, a doby, takty a tónina na ni sednou.
- Poslouchej: pusť pravou písničku nahlas (z jiného telefonu, reproduktoru, nebo ze Spotify či Apple Music v tomtéž iPhonu) a asi za 10 sekund sednou doby a takty robo písničky na celou písničku. Zvuk zůstává jen v paměti a hned zmizí, nic se neukládá ani neposílá.
- Poslouchej ze záznamu obrazovky nebo ze souboru: vyber ho a celá písnička se načte za pár sekund, i s velkými momenty. Zvuk se neuchovává.
- Dokud BOMBOCUT písničku neslyšel, u robo písničky je drobná poznámka, že jde o hrubý odhad, a odkaz na Poslouchej nebo záznam obrazovky.
- Se zapnutým rozpoznáním písničky (potřebuje internet) jde Poslouchej pustit od kteréhokoli místa písničky a BOMBOCUT ví, kde v ní zrovna jsi.
- Pod výsledky hledání je drobně napsané, odkud jsou data o písničkách (Deezer, iTunes).

## Tlačítko přechodu (větev `claude/ios-14-13-tlacitko-prechodu`, půjde do 1.4)

EN
- Quick transitions: with nothing selected, a round button sits on every cut between two clips. Tap a grey one to add a crossfade and fine-tune it, tap a white one to change the transition that's there.

CS
- Rychlé přechody: když není nic vybrané, je na každém střihu mezi dvěma klipy kulaté tlačítko. Ťukni na šedé a přidá se prolínačka, kterou hned doladíš, ťukni na bílé a upravíš přechod, který tam je.

## 1.4 (rozpracováno, větev `v1.4`)

Obsahuje i všechno z 1.3.2 (sloučeno 2026-11-29) a opravy 1.3.3 (sloučeno 2026-12-01).

NEW IN 1.4 (zatím, EN)
- Auto Mix: one tap balances your voice, music and sound effects, and makes the export just right for Instagram, TikTok, YouTube and more.
- Record a voiceover live while your video plays, with a 3-2-1 countdown.
- Export your captions: share them as an .srt file or copy the words as plain text.
- Stacks hold your texts, pictures and videos too: move, zoom and keyframe the whole thing in one piece.
- See the sound of every clip: a waveform along the bottom of the clips in the timeline.
- Stack a single clip with your texts and pictures, and a second tap on a Stack opens its quick menu.
- Trimming a Stack keeps its texts on the frames they belong to.
- Auto Mix in one tap: pick the platform and it's done. Effects sit under your voice, nothing jumps out, muted clips stay muted.
- Voiceover always records with the iPhone's own mic, headphones just play the video in full quality.
- Effects: Camera Shake (handheld, impact or earthquake, with real motion blur) and Mosaic Blur. One per clip, it remembers your last settings.
- Zoom, Slide and Pop transitions are rebuilt: a snappy move with real motion blur. Set how snappy and how much blur.
- New transitions: Flash, Shake (with real motion blur), Film Light Leak and Glitch. Each one remembers your last settings.
- VHS Overlay effect: scanlines, tape static, the rolling tracking band, a shaky picture, bleeding colors and PLAY / REC with a date stamp. Plus a new VHS filter for washed out tape colors.
- Shot in Apple Log (iPhone or Blackmagic Camera)? BOMBOCUT spots it on import and can turn it into normal colours right away. Or leave it flat and grade it yourself.
- Import subtitles: bring in an .srt file as a new captions track, or replace or add to a track. They get the same look as your generated captions and stay fully editable. On a Mac, just drop the .srt on the editor.
- The tool icons at the bottom get a soft color by what they do: cutting white, look lavender, frame sky blue, text pink, sound amber. Lime still means it's on. On Android too.
- Eight caption presets: Clean, Brainrot (big comic capitals, every word yellow, green or purple, the spoken word jumps), Box highlight (a purple box with a soft shadow pops onto the spoken word), Mixed font (a narrow sans with the longest word in a serif italic), Cinematic (classic yellow subtitles), Cinematic 2 (yellow on a black block that hugs the letters), Write on basic (the letters type on) and Popping (round, heavy words pop in one by one). Each card shows the real look. Projects with the old Punch or Box keep their look.
- Animations, transitions and effects show a tiny live preview of what they do instead of an icon.
- Project BPM, like in a music app: type in the tempo (decimals too), tap it, or take it from your music. Put the first beat on the playhead, pick 4/4, 3/4 and more. The timeline shows a grid of beats and bars, and cuts, texts and sounds snap to it. Off by default, one switch in the new BPM tool.
- Volume in dB: from silence to +32 dB, 0 dB in the middle. Turn it past 0 dB to make quiet sound louder, or all the way up for fried audio. A double tap puts it back to 0 dB. Your old projects sound the same.
- Captions sit right next to Split in the clip tools, and second in the quick menu list.
- Fixed: captions for one clip stopped with "Operation stopped" when the clip's sound had been taken out with Sound from video. Now that sound is heard; robo songs never are.

NOVINKY V 1.4 (zatím, CS)
- Auto mix: jedním klepnutím vyvážíš hlas, hudbu a zvukové efekty a export bude přesně akorát pro Instagram, TikTok, YouTube a další.
- Namluv komentář živě, zatímco se video přehrává, s odpočtem 3-2-1.
- Export titulků: sdílej je jako soubor .srt, nebo zkopíruj slova jako text.
- Skupiny teď drží i texty, obrázky a videa: posuň, přibliž a animuj celek najednou.
- Uvidíš zvuk každého klipu: křivka zvuku ve spodní části klipů v timeline.
- Skupinu uděláš i z jednoho klipu s texty a obrázky, druhé klepnutí na skupinu otevře její rychlé menu.
- Při zkracování skupiny zůstanou texty na snímcích, ke kterým patří.
- Auto mix na jedno klepnutí: vyber síť a je hotovo. Efekty sedí pod hlasem, nic nevyskočí, ztlumené klipy zůstanou ztlumené.
- Komentář se nahrává vždy mikrofonem iPhonu, sluchátka jen přehrávají video v plné kvalitě.
- Efekty: Třesení kamery (z ruky, náraz nebo zemětřesení, se skutečným rozmazáním pohybu) a Mozaika. Jeden na klip, pamatuje si tvoje poslední nastavení.
- Natáčíš v Apple Log (iPhone nebo Blackmagic Camera)? BOMBOCUT to při importu pozná a hned převede na normální barvy. Nebo to nech ploché a nabarvi si to sám.
- Efekt VHS: řádky, šum z kazety, ujíždějící pruh trackingu, třesoucí se obraz, rozpité barvy a PLAY / REC s datem. A nový filtr VHS pro vybledlé barvy z kazety.
- Nové přechody: Záblesk, Třes (se skutečným motion blurem), filmový Light leak a Glitch. Každý si pamatuje tvoje poslední nastavení.
- Přechody Zoom, Posun a Pop jsou předělané: ostrý pohyb se skutečným motion blurem. Nastavíš si ostrost pohybu i sílu bluru.
- Import titulků: přidej soubor .srt jako novou stopu titulků, nebo jím nahraď či doplň stopu. Dostanou stejný vzhled jako vygenerované titulky a dají se dál upravovat. Na Macu stačí .srt přetáhnout do střižny.
- Ikony nástrojů dole mají jemnou barvu podle toho, co dělají: střih bílý, vzhled levandulový, rámeček nebesky modrý, text růžový, zvuk jantarový. Limetková dál znamená, že je to zapnuté. I na Androidu.
- Osm presetů titulků: Clean, Brainrot (velké komiksové verzálky, každé slovo žluté, zelené nebo fialové, mluvené slovo poskočí), Box highlight (fialový box s jemným stínem naskočí na mluvené slovo), Mixed font (úzké bezpatkové písmo, nejdelší slovo patkovou kurzívou), Cinematic (klasické žluté titulky), Cinematic 2 (žlutá na černém pruhu, který těsně obepíná písmena), Write on basic (písmena se dopíšou) a Popping (kulatá tučná slova vyskakují jedno po druhém). Každá karta ukazuje skutečný vzhled. Projekty se starým Punch nebo Box si vzhled nechají.
- Animace, přechody a efekty místo ikonky ukazují malý pohyblivý náhled toho, co dělají.
- BPM projektu jako v hudebních aplikacích: napiš tempo (i s desetinami), vyťukej ho, nebo ho vezmi z hudby. První dobu dáš na playhead, takt 4/4, 3/4 a další. Timeline ukáže mřížku dob a taktů a střihy, texty a zvuky se k ní přichytí. Výchozí je vypnuto, jeden přepínač v novém nástroji BPM.
- Hlasitost v dB: od ticha po +32 dB, uprostřed 0 dB. Přes 0 dB zesílíš tichý zvuk, úplně nahoře uděláš přebuzený "fried" zvuk. Dvojklik vrátí 0 dB. Staré projekty zní stejně.
- Titulky jsou v nástrojích klipu hned vedle Rozdělit a v seznamu rychlého menu na druhém místě.
- Opraveno: titulky pro jeden klip skončily hláškou "Operace zastavena", když byl zvuk klipu vytažený přes Zvuk z videa. Teď se ten zvuk poslouchá; robo písničky nikdy.

Android (větev `claude/android-03-parita`, 2026-12-02, zatím ne v `v1.4`)
- Speech: Remove noise cleans wind, traffic and hum out of a clip or a sound, all on the phone.
- Stacks get Split, Fill, Reset, Duplicate, Speech, Motion blur and their own volume.
- Sounds play faster or slower (pitch kept) and backwards.
- Composite: blend modes (Screen, Multiply, Overlay and more) and opacity for texts and pictures. Video layers get volume and speed.
- Disable / Enable: take a clip, Stack, layer, sound or caption line out of the video without deleting it.
- Motion blur for clips and Stacks.

Android (větev `claude/android-04-parita`, 2026-12-02, zatím ne v `v1.4`)
- Stabilize: smooths out a shaky clip (Smooth or Locked like a tripod), straightens tilting and zoom wobble, zooms in just enough to hide the edges.
- Track: tap a spot in the video and your text, picture or video sticks to it, turning and growing with it.
- AutoZoom: a slow push in or pull out over the whole clip.
- Adjust and Filters for pictures and video layers, and adjustment layers that change everything under them.
- Captions for the clips you pick (or one clip from its own Captions button), the other clips keep their lines.
- Your own fonts (.ttf, .otf) in texts and captions, and liked fonts with a double tap.
- Draw a crop shape with your finger (Curve), with a soft edge or inverted.

Android (větev `claude/android-05-parita`, 2026-12-02, zatím ne v `v1.4`)
- Mask: finds the people or the main subject in every frame, right on the phone. Blur, darken or drain the color from everything else, soften or grow the edge, or invert it.
- Behind subject: texts, pictures and captions can go behind the person in the clip.
- Video layers: Overlay takes videos too. Cut-out keeps only the person or main subject of a video or picture layer, the rest is see-through.
- Translate captions offline into 30+ languages: download a language once (about 35 MB), then it translates right on the phone, as a second track above or in place of the original.
- Track on a clip: tap the subject and the picture follows it, keeping it centered or where it was, with no borders or keeping its size.
- Project files (.bbc) take your imported fonts and LUTs along.
- Fixed: a rectangle or ellipse crop stopped the preview; a video layer without sound stopped the export.

## 1.3.3 (rozpracováno, z commitů na `main`)

Drobné opravy po vydání 1.3.2. Novinky jdou do 1.4.

NEW IN 1.3.3 (návrh, EN)
- Masks (crop shapes) now change over time with keyframes: position, size, soft edge and corners move between keyframes, in the preview and the export
- A tap on an empty spot in the timeline deselects everything, a tap on the preview plays even over a text
- iPhone SE and mini: the editor fits the small screen even with a larger text size
- Fixes: captions and big projects on iPhones with 4 GB of memory end with a clear message instead of closing the app

NOVINKY V 1.3.3 (návrh, CS)
- Masky (tvary ořezu) se teď mění v čase s keyframy: poloha, velikost, měkký okraj a rohy se mezi keyframy plynule přelijí, v náhledu i v exportu
- Klepnutí do prázdné timeline zruší výběr, klepnutí do náhledu pustí video, i když je pod prstem text
- iPhone SE a mini: editor se vejde na malý displej i se zvětšeným písmem
- Opravy: titulky a velké projekty na iPhonech se 4 GB paměti skončí jasnou hláškou místo zavření appky

## 1.3.2 (vydaná v App Store 2026-11-30, build 2611290909)

NEW IN 1.3.2 (EN)
- Captions: snapping, turn off a single line, pick which captions track
- Disable any clip, layer, sound or captions track
- Battery saver setting
- Files import skips clips you already brought in
- Full screen turns sideways with your iPhone for horizontal videos
- Fixes: captions crash on longer videos on iPhones with 4 GB of memory, an export that could get stuck, sound of muted clips

NOVINKY V 1.3.2 (CS)
- Titulky: přichytávání, vypnutí jednoho řádku, výběr stopy titulků
- Vypnutí libovolného klipu, vrstvy, zvuku nebo stopy titulků
- Šetřič baterie
- Import ze Souborů přeskočí klipy, které už v projektu jsou
- Celá obrazovka se u vodorovných videí otočí s iPhonem
- Opravy: pád titulků u delších videí na iPhonech se 4 GB paměti, export, který se mohl zaseknout, zvuk ztlumených klipů

Podrobně, pády na starých iPhonech (2026-11-30, `main`, patří do 1.3.3, feedback z iPhonu XS):
- iOS dovolí appce víc paměti, než ji zavře.
- Na iPhonech se 4 až 6 GB paměti se model na titulky nenačítá hned po spuštění, jen když se dělají titulky, a pak z paměti zase odejde.
- Když na titulky nezbývá paměť, nebo dojde během nich, titulky se zastaví s hláškou (restartovat iPhone, nebo titulky po pár klipech).
- Když se appka přesto zavře, příště to panel Titulky řekne a poradí.
- Zavření projektu uvolní jeho náhledy klipů z paměti.
