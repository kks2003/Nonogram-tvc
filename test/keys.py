"""Billentyű-forgatókönyv a test/run.py --press paraméteréhez."""
K = {'d': 0x0B, 'a': 0x0E, 's': 0x0D, 'w': 0x16, ' ': 0x46, 'x': 0x05, 'c': 0x03, 'u': 0x10,
     'h': 0x08, 'j': 0x30, '\n': 0x3E, 'ESC': 0x38,
     '0': 0x4B, 'ő': 0x4D, '1': 0x19, '2': 0x1E, '3': 0x1D, '4': 0x1B, '5': 0x1C, '6': 0x1A}


def script(t0, seq, step=0.3):
    out = []
    t = t0
    for k in seq:
        out.append("%.2f:%x" % (t, K[k]))
        t += step
    return ",".join(out), t


def solve_seq(rows):
    """rows: '01010' stílusú sorok -> kígyózó bejárás, szóköz a kitöltendő cellákon."""
    seq = []
    for y, r in enumerate(rows):
        xs = range(len(r)) if y % 2 == 0 else range(len(r) - 1, -1, -1)
        first = True
        for x in xs:
            if not first:
                seq.append('d' if y % 2 == 0 else 'a')
            first = False
            if r[x] == '1':
                seq.append(' ')
        seq.append('s')
    return seq
