# Changelog (update logy)

Pravidla: bez emoji, odrážky "-", Deadpan postava = "the green guy". Ke každé verzi EN + CS a krátký blok "NEW IN 1.x" pro App Store.

Starší verze (1.0 až 1.3.1) jsou v claude.ai Projektu. Až budou v `project-docs/`, doplnit sem.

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
