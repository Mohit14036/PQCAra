# Fig.: NTT dataflow of the poly unit: memory organisation, gather patterns, layer schedule.
from figlib import GREY, CTL, INK, FILL, gblock
from fig_mul import table

B0F, B1F = '#ffffff', '#dcdcdc'     # bank 0 / bank 1 fills


def parity(r):
    return bin(r).count('1') & 1


def lane_ab(m, i):
    """(row of a, pos of a, row of b, pos of b) for lane i in layer m, as in mlkem_cop_poly.sv."""
    if m <= 4:
        return ('X', i, 'Y', i)
    r = 'Y' if i >= 4 else 'X'
    q = i & 3
    if m == 5:
        return (r, q, r, q + 4)
    a = ((q >> 1) << 2) | (q & 1)
    return (r, a, r, a + 2)


def gather_panel(f, x, y, m, title):
    cw, ch = 3.0, 4.2
    f.text(x + 25, y - 6.0, title, 6.8, 'SansB')
    for k, rn in enumerate("XY"):
        x0 = x + k * 26
        for p in range(8):
            f.rect(x0 + p * cw, y, cw, ch, B1F if k else B0F, INK, 0.45)
            f.text(x0 + p * cw + cw / 2, y + 3.0, str(p), 4.8, 'Sans', 'c', GREY)
        f.text(x0 + 12, y - 1.2, "row " + rn, 5.4, 'Sans', 'c', GREY)
    ly = y + 26
    for i in range(8):
        lx = x + 2.5 + i * 6.4
        f.rect(lx - 2.3, ly, 4.6, 4.6, '#e4e4e4', INK, 0.5, None, 0.6)
        f.text(lx, ly + 3.2, str(i), 5.2, 'SansB')
        ra, pa, rb, pb = lane_ab(m, i)
        xa = x + (0 if ra == 'X' else 26) + pa * cw + cw / 2
        xb = x + (0 if rb == 'X' else 26) + pb * cw + cw / 2
        f.seg(xa, y + ch, lx - 1.2, ly, 0.45, INK)
        f.seg(xb, y + ch, lx + 1.2, ly, 0.45, GREY, (1.0, 0.7))
    f.text(x + 25, ly + 8.2, "lanes", 5.4, 'Sans', 'c', GREY)


def fig_ntt(f, n):
    # ---------------------------------------------------------------- (a) memory organisation
    f.text(14, 20, "(a)", 9, 'SerifB', 'l')
    f.text(24, 20, "Poly memory: slot s, 32 rows, row r in bank parity(r)", 7.2, 'SansB', 'l', '#333333')
    X0, Y0, rw, rh = 22, 30, 30, 3.5
    for col in range(2):
        for j in range(16):
            r = col * 16 + j
            x, y = X0 + col * 40, Y0 + j * rh
            f.rect(x, y, rw, rh, B1F if parity(r) else B0F, INK, 0.4)
            f.text(x - 1.2, y + 2.6, str(r), 4.8, 'Sans', 'r', GREY)
            f.text(x + rw / 2, y + 2.6, "c%d … c%d" % (8 * r, 8 * r + 7), 4.6, 'Serif', 'c')
    f.text(X0 + 15, Y0 - 1.6, "rows 0–15", 5.6, 'Sans', 'c', GREY)
    f.text(X0 + 55, Y0 - 1.6, "rows 16–31", 5.6, 'Sans', 'c', GREY)
    # example step, layer 0: rows s and s + 16
    ly = Y0 + 16 * rh + 5
    f.rect(X0, ly, 4, 3, B0F, INK, 0.4); f.text(X0 + 5.5, ly + 2.4, "bank 0  (even parity)", 5.6, 'Sans', 'l')
    f.rect(X0 + 38, ly, 4, 3, B1F, INK, 0.4); f.text(X0 + 43.5, ly + 2.4, "bank 1  (odd parity)", 5.6, 'Sans', 'l')
    f.lines(X0 - 4, ly + 9, [
        "Row = 8 coefficients × 12 b = 96 b (one memory word).",
        "Bank address = {slot, r[4:1]}: 2 banks × 512 words.",
        "The two rows of a butterfly step differ in one index",
        "bit, so they are always in different banks: a step",
        "reads port a of both banks and writes port b of both,",
        "one step per cycle without conflicts."], 6.0, 3.1, 'Sans', 'l', GREY)

    # ---------------------------------------------------------------- (b) gather patterns
    f.text(112, 20, "(b)", 9, 'SerifB', 'l')
    f.text(122, 20, "Gather network: coefficient positions of (a, b) per lane", 7.2, 'SansB', 'l', '#333333')
    gather_panel(f, 116, 32, 0, "m ≤ 4  (len ≥ 8)")
    gather_panel(f, 176, 32, 5, "m = 5  (len = 4)")
    gather_panel(f, 236, 32, 6, "m = 6  (len = 2)")
    f.seg(118, 76, 126, 76, 0.45); f.text(127.5, 77, "a input", 5.6, 'Sans', 'l')
    f.seg(146, 76, 154, 76, 0.45, GREY, (1.0, 0.7)); f.text(155.5, 77, "b input", 5.6, 'Sans', 'l')
    f.lines(176, 75.4, ["m ≤ 4: rows X and Y = X + len/8; lane i pairs X[i] with Y[i]; one ζ for all lanes.",
                        "m = 5, 6: X = 2s, Y = 2s + 1; each row holds whole butterfly blocks, lanes 0–3",
                        "work on row X and lanes 4–7 on row Y (2 and 4 distinct ζ per step). The scatter",
                        "network is the inverse mapping."], 5.8, 3.0, 'Sans', 'l', GREY)

    # ---------------------------------------------------------------- (c) layer schedule
    f.text(112, 96, "(c)", 9, 'SerifB', 'l')
    f.text(122, 96, "Layer schedule of NTT (m = 0 → 6) and INTT (m = 6 → 0), step s = 0..15", 7.2, 'SansB',
           'l', '#333333')
    table(f, 116, 101, [("layer m", 18), ("len", 12), ("row X", 30), ("row Y", 20), ("ζ per step", 20),
                        ("ζ index (NTT)", 34), ("cycles", 16)], [
        ["0", "128", "s", "X + 16", "1", "1", "16"],
        ["1", "64", "{s₃, 0, s₂..₀}", "X + 8", "1", "2 + s₃", "16"],
        ["2", "32", "{s₃..₂, 0, s₁..₀}", "X + 4", "1", "4 + s₃..₂", "16"],
        ["3", "16", "{s₃..₁, 0, s₀}", "X + 2", "1", "8 + s₃..₁", "16"],
        ["4", "8", "2s", "X + 1", "1", "16 + s", "16"],
        ["5", "4", "2s", "2s + 1", "2", "32 + 2s + {0, 1}", "16"],
        ["6", "2", "2s", "2s + 1", "4", "64 + 4s + {0..3}", "16"],
    ], size=6.0, rh=4.8)
    f.lines(116, 144, [
        "7 layers × 16 steps = 112 issue cycles per NTT (8 butterflies per cycle, 896 butterflies); read to write 9 cycles.",
        "A step whose rows still have a write pending waits (row scoreboard), which adds a few cycles between layers.",
        "INTT uses ζ index 2^(m+1) − 1 − blk; its layer 0 takes two cycles per step to fold in the factor 1/128 = 3303."],
        5.9, 3.1, 'Sans', 'l', GREY)

    # ---------------------------------------------------------------- (d) lane array
    f.text(14, 125, "(d)", 9, 'SerifB', 'l')
    f.text(24, 125, "Poly unit pipeline", 7.2, 'SansB', 'l', '#333333')
    y = 132
    gblock(f, 14, y, 16, 26, "bank", ["port a", "×2"], tsize=6.4, ssize=5.2)
    f.wire([(30, y + 13), (36, y + 13)], bits=192, at=(0, 0.5))
    f.xbar(36, y, 11, 26, None, None, n=5)
    f.text(41.5, y + 30, "gather", 5.6, 'Sans', 'c', GREY)
    f.wire([(47, y + 13), (52, y + 13)])
    for k in (3, 2, 1):
        f.rect(52 + 1.6 * k, y + 1 - 1.6 * k, 22, 24, '#e4e4e4', INK, 0.5, None, 1)
    f.rect(52, y + 1, 22, 24, '#e4e4e4', INK, 0.8, None, 1)
    f.text(63, y + 9, "lane ×8", 6.6, 'SansB')
    f.op(57.5, y + 15, '+', r=1.8); f.op(63, y + 15, '-', r=1.8); f.op(68.5, y + 15, 'x', r=1.8)
    f.text(63, y + 22, "Fig. 2, Fig. 3", 5.2, 'Sans', 'c', GREY)
    f.wire([(74, y + 13), (80, y + 13)])
    f.xbar(80, y, 11, 26, None, None, n=5)
    f.text(85.5, y + 30, "scatter", 5.6, 'Sans', 'c', GREY)
    f.wire([(91, y + 13), (96, y + 13)], bits=192, at=(0, 0.5))
    gblock(f, 96, y, 14, 26, "bank", ["port b", "×2"], tsize=6.4, ssize=5.2)
    f.lines(14, y + 36, ["192 b = two rows (X, Y) of 8 × 12 b each way.",
                         "ζ ROM (128 × 12) read one stage before the gather."],
            5.9, 3.1, 'Sans', 'l', GREY)

    f.caption(n, "NTT dataflow in the poly unit. (a) A polynomial slot is 32 rows of eight coefficients; rows "
                 "are interleaved over two dual-port banks by the parity of the row index. (b) The gather "
                 "network forms the eight (a, b) pairs of a step from rows X and Y for the three kinds of "
                 "layers. (c) Rows and twiddle factors of each layer. (d) The resulting pipeline.", y=184)
