# Nonogram – TVC (gépi kódú változat)

A KKS2003 által 2022-ben TVC BASIC-ben írt Nonogram játék átírása Z80 assemblyre.

- **Gyors**: a teljes játék gépi kódban fut, a 15×15-ös tábla kb. 1 mp alatt kirajzolódik.
- **Nincs ROM-hívás**: saját megszakításkezelő, billentyűzet-, hang- és grafikai rutinok.
- **Grafikus megjelenítés**: 4 színű, 256×240 pontos mód (G4), saját 6×10-es betűkészlet ékezetekkel.
- **Csak 64K-s gépen fut** (BASIC 1.2 és 2.2 alatt is kipróbálva).
- A BASIC-féle számított RESTORE (USR) helyett a rejtvények mutatótáblából töltődnek be.

![Menü](docs/menu.png) ![Játék](docs/jatek.png)

## Betöltés

`NONOGRAM2026.CAS` – `LOAD` után `RUN`, vagy autostarttal indul.

## Menü

1. Könnyű játék (5×5) · 2. Normál (10×10) · 3. Nehéz (15×15) – véletlen szint a csoportból
4. Szint kiválasztása (nehézség + szintszám, ESC: vissza)
5. Véletlengenerált játék (5–15 × 5–15)
6. Játékleírás

## Irányítás

| Művelet | Billentyű | Botkormány |
|---|---|---|
| Mozgás | W A S D | botkormány |
| Kitöltés / X / üres (körben) | SZÓKÖZ | tűz |
| X jelölés | X | ACC |
| Cella törlése | C | – |
| Visszavonás | U | – |
| Oszlop megmutatása | H | – |
| Sor megmutatása | J | – |
| Teljes megoldás a kis képen | Ő | – |
| Kurzor alakja | 0–5 | – |
| Kilépés a menübe | ESC | – |

A beépített és a hátsó botkormány is használható. A kész sorok/oszlopok számai kékre váltanak,
a kis kép mutatja az eddigi rajzot. Megoldás után nagyban látszik a kép, az idő, a lépésszám és a szint.

## Fordítás

Kell hozzá: Python 3 és [sjasmplus](https://github.com/z00m128/sjasmplus).

```
python3 tools/build.py      # -> build/NONOGRAM2026.CAS
```

A rejtvények (159 db), a zene és a logó adatait a build az eredeti BASIC programból
(`eredeti/NONOGRAM_BASIC.CAS`) olvassa ki. Az eredeti listája: `eredeti/NONOGRAM_BASIC.txt`.

Tesztelés ep128emu alapú emulátorral: `test/` mappa.
