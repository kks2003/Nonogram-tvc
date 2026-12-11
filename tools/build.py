#!/usr/bin/env python3
"""A Nonogram gépi kódú változatának fordítása:  python3 tools/build.py
Kimenet: build/NONOGRAM2026.CAS  (Kell: Python 3, sjasmplus.)

Az eredeti BASIC programból (eredeti/NONOGRAM_BASIC.CAS) veszi ki a
feladványokat, a zenét és a logó adatait, és a saját betűkészletet
(tools/font.py) is ide generálja."""
import os, re, subprocess, sys

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
SRC = os.path.join(ROOT, "src")
B = os.path.join(ROOT, "build")
sys.path.insert(0, HERE)
import font  # noqa: E402

ORIG = os.path.join(ROOT, "eredeti", "NONOGRAM_BASIC.CAS")

# a BASIC tárolt formájában az ékezetes betűk kódjai (0..8 = ÁÉÍÓÖŐÚÜŰ, 10h..18h = áéíóöőúüű)
BAS_HU = {i: c for i, c in enumerate("ÁÉÍÓÖŐÚÜŰ")}
BAS_HU.update({0x10 + i: c for i, c in enumerate("áéíóöőúüű")})


def basic_lines(path):
    """(sorszám, nyers bájtok) párok a .CAS fájlból."""
    d = open(path, "rb").read()
    p = 128 + 16
    while p < len(d) and d[p]:
        ln = d[p]
        yield d[p + 1] | d[p + 2] << 8, d[p + 3:p + ln]
        p += ln


def data_items(body):
    """Egy DATA sor elemei (szövegként); a DATA tokenje FBh."""
    i = body.index(0xFB) + 1
    raw = body[i:body.index(0xFF, i)] if 0xFF in body[i:] else body[i:]
    txt = "".join(BAS_HU.get(b, chr(b)) for b in raw)
    return [t.strip() for t in txt.split(",")]


def read_original():
    puzzles = {1: [], 2: [], 3: []}
    music, logo = [], []
    for num, body in basic_lines(ORIG):
        if 0xFB not in body:
            continue
        it = data_items(body)
        if 5001 <= num <= 5499:
            puzzles[1].append(it)
        elif 5501 <= num <= 5999:
            puzzles[2].append(it)
        elif 6001 <= num <= 6999:
            puzzles[3].append(it)
        elif 2500 <= num <= 2507:
            music += [int(v) for v in it]
        elif 7611 <= num <= 7618:
            logo += [int(v) for v in it]
    return puzzles, music, logo


def puzzle_asm(puzzles):
    out = []
    for lv in (1, 2, 3):
        out.append("PZ_COUNT_%d equ %d" % (lv, len(puzzles[lv])))
        out.append("PZ_TAB_%d:" % lv)
        for i in range(len(puzzles[lv])):
            out.append("        dw pz_%d_%d" % (lv, i))
    for lv in (1, 2, 3):
        for i, it in enumerate(puzzles[lv]):
            w, h = int(it[0]), int(it[1])
            vals = [int(v) for v in it[2:2 + 2 * h]]
            name = ",".join(it[2 + 2 * h:])
            rows = []
            for y in range(h):
                b1, b2 = vals[2 * y], vals[2 * y + 1]
                # oszlop 0..7 = b1 b7..b0, oszlop 8..14 = b2 b6..b0
                bits = [(b1 >> (7 - k)) & 1 for k in range(8)] + [(b2 >> (6 - k)) & 1 for k in range(7)]
                v = 0
                for x in range(w):
                    if bits[x]:
                        v |= 0x8000 >> x
                rows += [v >> 8, v & 255]
            nm = font.encode(name)
            out.append("pz_%d_%d: db %d,%d,%s" % (lv, i, w, h, ",".join(str(r) for r in rows)))
            out.append("        db %s,0" % ",".join(str(c) for c in nm))
    return "\n".join(out) + "\n"


def font_asm():
    tab = font.build_font()
    out = ["FONT:"]
    for code, rows in enumerate(tab):
        out.append("        db %s ; %02Xh" % (",".join("%d" % r for r in rows), code + 0x20))
    out.append("CLUEFONT:   ; szélesség, 7 sor")
    for n, (w, bits) in enumerate(font.clue_glyphs()):
        out.append("        db %d,%s ; %d" % (w, ",".join("%d" % b for b in bits), n))
    return "\n".join(out) + "\n"


def music_asm(music):
    notes = [v for v in music if v >= 0]
    out = ["MUSIC:"]
    for i in range(0, len(notes), 16):
        out.append("        dw %s" % ",".join(str(v) for v in notes[i:i + 16]))
    out.append("        dw 0FFFFh")
    return "\n".join(out) + "\n"


def logo_asm(logo):
    # X1,Y1,Y2 hármasok az 1024x960-as BASIC-koordinátákban; a képpont: x/4, sor: 239-y/4
    out = ["LOGO_N equ %d" % (len(logo) // 3), "LOGO:"]
    for i in range(0, len(logo), 3):
        x, y1, y2 = logo[i:i + 3]
        out.append("        db %d,%d,%d" % (x // 4, 239 - y1 // 4, 239 - y2 // 4))
    return "\n".join(out) + "\n"


def preprocess(path, out):
    """UTF-8 forrás -> a sjasmplus-nak: az ékezetes betűk a játék kódjaira."""
    data = open(path, encoding="utf-8").read()
    res = bytearray()
    for ch in data:
        if ch in font.HU_CHARS:
            res.append(font.HU_CHARS[ch])
        else:
            res += ch.encode("utf-8")
    open(out, "wb").write(res)


def main():
    os.makedirs(B, exist_ok=True)
    puzzles, music, logo = read_original()
    assert [len(puzzles[k]) for k in (1, 2, 3)] == [50, 55, 54], [len(puzzles[k]) for k in (1, 2, 3)]
    open(os.path.join(B, "puzzles.inc"), "w").write(puzzle_asm(puzzles))
    open(os.path.join(B, "font.inc"), "w").write(font_asm())
    open(os.path.join(B, "music.inc"), "w").write(music_asm(music))
    open(os.path.join(B, "logo.inc"), "w").write(logo_asm(logo))
    preprocess(os.path.join(SRC, "nonogram.asm"), os.path.join(B, "nonogram.pp.asm"))
    r = subprocess.run(["sjasmplus", "--nologo", "--msg=war", "-I" + B, "--sym=nonogram.sym",
                        "--lst=nonogram.lst", "nonogram.pp.asm"], cwd=B, capture_output=True, text=True,
                       errors="replace")
    sys.stdout.write(r.stdout + r.stderr)
    if r.returncode:
        sys.exit("hiba a fordításban")
    cas = os.path.join(B, "NONOGRAM2026.CAS")
    syms = open(os.path.join(B, "nonogram.sym")).read()
    end = int(re.search(r"^prog_end:\s+EQU\s+0x([0-9A-F]+)", syms, re.M | re.I).group(1), 16)
    print("NONOGRAM2026.CAS: %d bájt, a program vége: %04Xh" % (os.path.getsize(cas), end))


if __name__ == "__main__":
    main()
