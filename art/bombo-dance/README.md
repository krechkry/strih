# Bombo tance

Tančící postavičky BOMBOCUTu na 132 BPM, jen limetka na průhledném pozadí. Samolepky v appce (nástroj Samolepky) a soubory na sítě.

- `dance.swift`: generátor. Vezme postavičky tak, jak jsou nakreslené: Deadpana ze schválené kresby `art/memes/svg/11_deadpan.svg` a týpka z poslední kresby `Bombocut/Resources/EndCard.mp4`. Obě jsou stejná postavička s jiným obličejem. Tělo s vyřezaným obličejem se vezme z obrázku, ruce a nohy se kreslí znovu stejnou čarou (podle Deadpana v `art/memes/gen.py`), aby se mohly hýbat.
- Časování: 6 kreseb na dobu (13,2 snímku za sekundu, stop motion), smyčka 4 doby = 20/11 s. Bez wobble (Krystof 2026-12-13).
- Tance:
  - `bombo-deadpan-wave`: Deadpan s rukama nahoře, 2 doby mává na jednu stranu, 2 na druhou, pomalé houpání v kolenou.
  - `bombo-endcard-squat`: týpek z EndCard, dolů-dolů-nahoru-nahoru: 2 doby v dřepu (lokty do boků, ruce ven), 2 doby stojí, na každou dobu malé pérování.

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
