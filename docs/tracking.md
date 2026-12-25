# Tracking (iOS 1.6 06)

Krystof 2026-12-25: tracking má ukazovat, co opravdu dělá, a sám si vybrat, jestli jede podle objektu, nebo podle bodů. Vzhled vybral ze tří návrhů: **A, body a stopy** (jako Planar Tracker v DaVinci).

## Jak si vybírá

Jeden tracker pro klip, Stack, vrstvu, vrstvu úprav, stabilizaci na objekt i oblast Cenzury: `SmartFollower` (`Engine/SmartFollower.swift`) a body v `PointFollower.swift`. Na prvním snímku se podívá, co je v rámečku:

| Co tam je | Jak to pozná | Čím to sleduje |
|---|---|---|
| Obličej | detektor obličejů | body, po zakrytí ho najde detektor obličejů |
| Postava, zvíře | maska popředí a detektor lidí a zvířat | rámeček z Vision jako dřív, body ne (ohýbá se a chodí, body by zůstaly na pozadí). Když rámeček odjede s něčím, co prošlo před postavou, vrátí se k ní |
| Věc, která vyčnívá | maska popředí, většina věci je v rámečku | body jen na ní, ne na pozadí v rozích |
| Hladká věc | totéž, ale míň než 14 pevných rohů | rámeček z Vision |
| Místo v obraze | nic z toho | body |

- **Body jsou trvalé.** Každý si pamatuje svoje místo na objektu a z nich se počítá posun, otočení a zvětšení. Proto má bod skutečnou dráhu a oblast neujíždí.
- **Hlídá vzhled.** Když se body neshodnou nebo místo přestane vypadat jako ten objekt, řekne "Nejisté". Při zakrytí body pustí, drží poslední místo a hledá. Snímky pod zakrytím se doplní rovně mezi posledním jistým místem a dalším.
- **Ztráta:** až po 45 snímcích hledání (rámeček z Vision jako dřív po 8).
- **Tmavý záběr** se pro tracker zesvětlí a odšumí. Dřívější zvýraznění kontrastu ho srazilo do černé.
- Ruční volba Auto / Objekt / Body není: měření neukázalo, že je potřeba.

## Čísla (Mac Studio, 2026-12-25)

Odchylka středu v procentech velikosti rámečku. "Mimo" = přes 30 %.

Skutečné obličeje, 6 záběrů, 4727 snímků. Pravda jsou oči a nos z Vision, takže u obličeje pomáhá stejný výrobce sobě:

| | medián | 90 % snímků do | mimo |
|---|---|---|---|
| dřív klip (Vision) | 6,0 | 21,1 | 7,1 % |
| dřív vrstva (body) | 2,2 | 35,1 | 10,2 % |
| teď | 1,4 | 5,8 | 0,1 % |

Složené scény se známým výsledkem, 150 snímků, medián (dřív klip / dřív vrstva / teď):

| | klid | rychle | tma | zákryt |
|---|---|---|---|---|
| auto | 7,0 / 0,8 / 0,2 | 5,9 / 0,6 / 0,4 | 14,6 / 4,7 / 0,2 | 85,6 / 13,4 / 0,8 |
| cedule | 5,3 / 0,4 / 0,3 | 60,0 / 0,4 / 0,3 | 9,9 / 25,3 / 0,4 | 50,2 / 74,6 / 0,2 |
| postava | 2,8 / 11,1 / 2,8 | 3,4 / 23,6 / 3,4 | 3,3 / 7,8 / 3,3 | 61,8 / 7,6 / 4,8 |
| hladká koule | 2,0 / 24,4 / 2,0 | 2,9 / 38,9 / 2,9 | 4,4 / 39,5 / 4,4 | 60,1 / 75,1 / 60,1 |
| hladké místo na kouli | 87,4 / 14,3 / 12,6 | 149,7 / 9,2 / 8,0 | 132,3 / 72,8 / 30,2 | 90,6 / 147,9 / 20,1 |

Skuteční lidé (střed proti detektoru lidí): zezadu u stroje 2,6 / 0,6 / 2,6, chůze 4,1 / 9,3 / 4,1, práce u regálu 3,0 / 61,0 / 3,0.

**Kde to není lepší než dřív:**
- Vrstva přilepená na celou postavu, která skoro stojí: 2,6 místo 0,6, a vrstva se s postavou netočí. Zato drží, když se postava hne. Kdo chce přesně, vybere místo na oblečení (to jede podle bodů).
- Hladká koule v zákrytu se neztratí méně než dřív.
- Rychlost, Mac Studio, celý klip i se čtením (4K z iPhonu, obličej, 49 s): na minutu videa 18 s, dřív 6 s klip a 10 s vrstva, tedy 3x a 1,8x pomaleji. Samotný výpočet je 9 až 15 ms na snímek, dřív 3 a 5. Na delších klipech (191 a 251 s) 14 a 15 s na minutu, tam ale tracker objekt většinu času hledal. **Na iPhonu neměřeno.**

Nezkoušeno: skutečné auto, skutečný zákryt mimo obličej, profil na iPhonu. Simulátor nemá detektor obličejů ani masku popředí, tam jde vždycky "Místo v obraze".

## Co je vidět

`Editor/TrackView.swift`. Kreslí se jen to, co tracker použil: použitý bod (limetkový), odkud přišel (čára, poslední necelá půlvteřina), puštěný bod (bílý křížek), slabý bod při výběru (kroužek), rohy oblasti s otočením. Střed oblasti značku nemá, jen dráhu v panelu Tracking. Kde jede rámeček, body nejsou. Na malé oblasti jsou body menší a kreslí se jen část, čísla ("43 z 47") počítají všechny.

Body a nejistá místa si appka pamatuje, dokud běží (`TrackTrace`). V projektu není nic nového: `TrackSample` a `PinSample` jsou stejné, staré projekty se nepřepočítávají. Po novém spuštění panel ukáže jen dráhu a rohy.

## Převzít jinde (zatím jen sepsáno, nestavět)

- **Mac 2.0** (`mac-native`, `Mac/App/Following.swift`): `PointFollower.swift`, `SmartFollower.swift` a změny v `Analyzer.swift` a `SubjectTracker.swift` jdou převzít, jak jsou (počítají bez UIKitu). `Following.swift` volá `Analyzer.trackRun` a `pin`, `live` teď dostává i `TrackLook`. Z `TrackView.swift` se hodí `TrackTrace`, `TrackScene` a `TrackMarks`, panely má Mac vlastní.
- **Android** (`PatchFollower` v `CameraMotion.kt`): `PointFollower` se dá přepsat celý (vlastní matematika), stejně tak hlídání vzhledu, zesvětlení tmy a doplnění zakrytých snímků. Obličej umí BlazeFace, který tam už je. Maska popředí, detektor lidí a sledování rámečkem tam nejsou: bez nich jet vždy podle bodů a u postavy to říct. Jiný model jen se souhlasem Krystofa.
