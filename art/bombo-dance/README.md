# Bombo tance

Tančící postavičky BOMBOCUTu na 132 BPM, jen limetka na průhledném pozadí. Samolepky v appce (nástroj Samolepky) a soubory na sítě.

- `dance.swift`: generátor. Všechno tančí Deadpan (the green guy) s kamenným výrazem (Krystof: "pokaždé ten deadpan týpek"). Jeho tělo s vyřezaným obličejem se bere ze schválené kresby `art/memes/svg/11_deadpan.svg`, jen uvnitř obrysu z `art/memes/gen.py` (žádné zbytky rukou na okraji). Ruce a nohy se kreslí znovu stejnou čarou, aby se mohly hýbat. Kamera a stativ jsou z kresby týpka s kamerou (`gen.py`, 02).
- Časování: 6 kreseb na dobu (13,2 snímku za sekundu, stop motion), smyčka 4 doby = 20/11 s (mexická vlna 8 dob). Bez wobble.
- Tance:
  - `bombo-deadpan-wave`: ruce nahoře, 2 doby mává na jednu stranu, 2 na druhou, pomalé houpání v kolenou.
  - `bombo-deadpan-squat`: dolů-dolů-nahoru-nahoru: 2 doby v dřepu (lokty do boků, ruce ven), 2 doby stojí, nahoru rychle s bouncebackem, na ostatní doby malé pérování.
  - `bombo-deadpan-camera`: stojí u kamery na stativu, kývá se ze strany na stranu, ruce malinko vrtí, kontrolka bliká na dobu.
  - `bombo-deadpan-armwave`: mexická vlna rukama do stran, vlna za 2 doby, 2 doby pauza, tam a zpátky, tělo jede s vlnou.

## Jak to pustit

Na Macu z kořene repa (stačí Xcode, nic dalšího):

```
swift art/bombo-dance/dance.swift ../assets/bombo-dance/out
```

Za názvem složky jde vyjmenovat jen některé tance (`bombo-deadpan-wave`). Vznikne pro každý tanec:

- `NAZEV.gif`: 512 px, průhledné (GIF má jen tvrdé okraje a čas po setinách, smyčka 1,82 s).
- `NAZEV.png`: animované PNG 1080 px s jemnými okraji.
- `mov/NAZEV.mov`: 15 s, 1080 px, HEVC s průhledností, přesně na 132 BPM. Pro sítě a střih.
- `sheets/NAZEV.png`: všechny kresby, řádek = jedna doba.
- `app/NAZEV.apng`: 720 px kopie pro appku. Schválený tanec se zkopíruje do `Bombocut/Resources/BomboDance/` a přidá do `BomboDance.swift`.

Velké soubory patří do `BOMBOCUT/assets/bombo-dance/`, ne do gitu.
