# Fig.: (a) Barrett modular multiplier (mlkem_cop_mulmod.sv), (b) BASEMUL dataflow,
# (c) lane multiplexer settings per operation.
from figlib import GREY, CTL, INK, FILL, gblock


def table(f, x, y, cols, rows, head_fill='#e4e4e4', size=6.4, rh=4.6):
    """cols: list of (title, width); rows: list of lists of strings."""
    w = sum(c[1] for c in cols)
    f.rect(x, y, w, rh * (len(rows) + 1), '#ffffff', INK, 0.7)
    f.rect(x, y, w, rh, head_fill, INK, 0.7)
    cx = x
    for t, cw in cols:
        f.text(cx + cw / 2, y + rh - 1.4, t, size, 'SansB')
        cx += cw
        if cx < x + w: f.seg(cx, y, cx, y + rh * (len(rows) + 1), 0.4)
    for r, row in enumerate(rows):
        yy = y + rh * (r + 2) - 1.4
        if r: f.seg(x, y + rh * (r + 1), x + w, y + rh * (r + 1), 0.25, '#999999')
        cx = x
        for (t, cw), s in zip(cols, row):
            font = 'SansB' if cx == x else 'Serif'
            f.text(cx + cw / 2, yy, s, size, font)
            cx += cw


def fig_mul(f, n):
    # ---------------------------------------------------------------- (a) Barrett multiplier
    f.text(14, 20, "(a)", 9, 'SerifB', 'l')
    f.text(24, 20, "Modular multiplier: r = a·b mod q, five pipeline stages, one result per cycle", 7.2,
           'SansB', 'l', '#333333')
    Y0, Y1 = 26, 70
    f.text(14, 38.6, "a", 7.5, 'SerifI', 'l'); f.text(14, 50.6, "b", 7.5, 'SerifI', 'l')
    f.wire([(17, 38), (36, 38), (36, 42.6), (40.6, 42.6)], bits=12, at=(0, 0.5))
    f.wire([(17, 50), (36, 50), (36, 45.4), (40.6, 45.4)], bits=12, at=(0, 0.5))
    f.op(43.5, 44, 'x', r=2.9)
    f.wire([(46.4, 44), (54, 44)], bits=24, at=(0, 0.5))
    f.stage_bar(54, Y0, Y1, "1  m")
    f.wire([(55.6, 44), (70, 44)], bits=24, at=(0, 0.5))
    f.stage_bar(70, Y0, Y1, "2  p")
    f.text(62, 52.0, "(DSP output", 5.4, 'Sans', 'c', GREY)
    f.text(62, 55.0, "register)", 5.4, 'Sans', 'c', GREY)

    # quotient estimate qe = (p * M) >> 28
    f.dot(74, 44)
    f.wire([(71.6, 44), (74, 44), (74, 36), (84.4, 36)])
    f.op(87.5, 36, 'x', r=2.9)
    f.text(87.5, 29.4, "M = 2²⁸ div q = 80 635", 5.8, 'Serif', 'c')
    f.wire([(87.5, 30.6), (87.5, 33.1)], bits=None)
    f.wire([(90.4, 36), (99, 36)], bits=41, at=(0, 0.5))
    gblock(f, 99, 32, 15, 8, ">> 28", None, tsize=6.6)
    f.wire([(114, 36), (126, 36)], bits=13, at=(0, 0.5))
    f.text(120, 40.6, "qe ≤ 5039", 5.4, 'SerifI', 'c', GREY)
    # low bits of p
    f.wire([(74, 44), (74, 58), (126, 58)], bits=13, at=(1, 0.6))
    f.text(95, 62.4, "n = p mod 2¹³  (only the low 13 bits are needed)", 5.6, 'SerifI', 'c', GREY)
    f.stage_bar(126, Y0, Y1, "3  qe, n")

    # qe * q as a sum of shifts, n - qe*q
    gblock(f, 134, 29, 34, 14, "qe·q by shifts", ["qe + (qe<<8) + (qe<<10) + (qe<<11)"], tsize=6.6, ssize=5.4)
    f.wire([(127.6, 36), (134, 36)])
    f.wire([(168, 36), (176, 36), (176, 50.4), (180.4, 50.4)], bits=13, at=(0, 0.5))
    f.wire([(127.6, 58), (176, 58), (176, 53.6), (180.4, 53.6)])
    f.op(183.3, 52, '-', r=2.9)
    f.text(183.3, 47.0, "n − qe·q", 5.6, 'SerifI', 'c', GREY)
    f.wire([(186.2, 52), (196, 52)], bits=13, at=(0, 0.5))
    f.stage_bar(196, Y0, Y1, "4  r")
    f.text(155, 50.0, "q = 2048 + 1024 + 256 + 1", 5.8, 'Serif', 'c', GREY)
    f.text(155, 53.4, "no multiplier needed", 5.4, 'Sans', 'c', GREY)

    # conditional subtraction
    f.dot(201, 52)
    f.wire([(197.6, 52), (201, 52), (201, 40), (216, 40)])
    f.op(209, 40, '-', r=2.6)
    f.text(209, 34.6, "r − q", 5.6, 'SerifI', 'c', GREY)
    f.wire([(211.6, 40), (226, 40)])
    f.wire([(201, 52), (226, 52)])
    gblock(f, 205, 61, 14, 8, "r ≥ q ?", None, tsize=6.2)
    f.dot(203, 52); f.wire([(203, 52), (203, 65), (205, 65)])
    ys, out = f.mux(226, 28, 6, 36, inputs=(1, 2))
    f.wire([(219, 65), (229, 65), (229, 61.2)], dash=(1.2, 0.9), color=CTL)
    f.wire([(232, 46), (240, 46)], bits=12, at=(0, 0.5))
    f.stage_bar(240, Y0, Y1, "5  res")
    f.wire([(241.6, 46), (262, 46)], bits=12, at=(0, 0.5))
    f.text(263, 47, "r = a·b mod q", 7, 'SerifI', 'l')
    f.text(263, 51, "in [0, q)", 6, 'Serif', 'l', GREY)
    f.lines(134, 76.0, ["qe is the true quotient or one less for every n < 2²⁴ (checked for all inputs),",
                        "so a single conditional subtraction gives the exact result. No reset, so the",
                        "registers map into the DSP48 blocks: 1 DSP for a·b, 1 for p·M per lane."],
            5.8, 3.0, 'Sans', 'l', GREY)

    # ---------------------------------------------------------------- (b) BASEMUL
    f.text(14, 92, "(b)", 9, 'SerifB', 'l')
    f.text(24, 92, "BASEMUL: one row (4 pairs) per two cycles, Karatsuba, k = 0..3", 7.2, 'SansB', 'l',
           '#333333')
    X0 = 18
    for i, (s, y) in enumerate([("a₀", 104), ("a₁", 114), ("b₀", 124), ("b₁", 134)]):
        f.text(X0 + 1, y + 1, s, 7.4, 'SerifI', 'r')
    # rails
    A0, A1, B0, B1 = 104, 114, 124, 134
    for y in (A0, A1, B0, B1):
        f.seg(X0 + 3, y, X0 + 12, y, 0.8)
    # h = 0 products
    f.op(48, 108, 'x'); f.text(48, 103.5, "lanes 0–3", 5.2, 'Sans', 'c', GREY)
    f.wire([(X0 + 12, A0), (40, A0), (40, 107), (45.4, 107)]); f.wire([(X0 + 12, B0), (38, B0), (38, 109), (45.4, 109)])
    f.op(48, 130, 'x'); f.text(48, 136.8, "lanes 4–7", 5.2, 'Sans', 'c', GREY)
    f.wire([(X0 + 12, A1), (34, A1), (34, 129), (45.4, 129)]); f.wire([(X0 + 12, B1), (45.4, B1), (45.4, 131)], arrow=False)
    f.text(56, 106, "a₀b₀", 6.2, 'SerifI', 'l')
    f.text(56, 128, "a₁b₁", 6.2, 'SerifI', 'l')
    # h = 1 sums and product
    f.op(36, 148, '+', r=2.2); f.op(44, 148, '+', r=2.2)
    f.wire([(32, A0), (32, 146.4), (33.8, 146.4)], arrow=False); f.wire([(30, A1), (30, 149.6), (33.8, 149.6)], arrow=False)
    f.dot(32, A0); f.dot(30, A1)
    f.wire([(28, B0), (28, 141), (42.4, 141), (42.4, 146.4)], arrow=False); f.dot(28, B0)
    f.wire([(26, B1), (26, 152), (46, 152), (46, 150)], arrow=False); f.dot(26, B1)
    f.op(56, 148, 'x'); f.text(44, 158.2, "lanes 0–3, h = 1", 5.2, 'Sans', 'c', GREY)
    f.wire([(38.2, 148), (40, 148), (40, 144.5), (53.6, 144.5), (53.6, 146.8)])
    f.wire([(46.2, 148), (53.4, 148)])
    f.text(64, 153.4, "(a₀+a₁)(b₀+b₁)", 6.0, 'SerifI', 'l')
    # second pass: a1b1 * zeta2
    f.op(78, 130, 'x'); f.text(78, 136.8, "lanes 4–7, 2nd pass", 5.2, 'Sans', 'c', GREY)
    f.wire([(50.6, 130), (75.4, 130)])
    f.text(78, 121.6, "ζ₂ = ζ^(2·br(k)+1)", 5.6, 'SerifI', 'c', GREY)
    f.wire([(78, 123), (78, 127.4)])
    f.op(102, 118, '+'); f.text(102, 113.0, "s = a₀b₀ + a₁b₁", 5.4, 'SerifI', 'c', GREY)
    f.dot(66, 108); f.wire([(50.6, 108), (110, 108)], arrow=False)
    f.wire([(66, 108), (66, 117), (99.4, 117)])
    f.dot(68, 130); f.wire([(68, 130), (68, 119), (99.4, 119)])
    f.op(124, 108, '+'); f.wire([(110, 108), (121.4, 108)])
    f.wire([(80.6, 130), (124, 130), (124, 110.6)])
    f.op(124, 148, '-'); f.wire([(58.6, 148), (121.4, 148)])
    f.wire([(104.6, 118), (112, 118), (112, 144), (124, 144), (124, 145.4)])
    f.text(121, 103.0, "c₀ = a₀b₀ + a₁b₁·ζ₂", 6.2, 'SerifI', 'r')
    f.text(128, 154.6, "c₁ = (a₀+a₁)(b₀+b₁) − s", 6.2, 'SerifI', 'l')
    # accumulate
    f.op(150, 112, '+'); f.op(150, 144, '+')
    f.wire([(126.6, 108), (138, 108), (138, 112), (147.4, 112)], bits=12, at=(0, 0.6))
    f.wire([(126.6, 148), (138, 148), (138, 144), (147.4, 144)], bits=12, at=(0, 0.6))
    f.text(150, 128.6, "dst (acc = 1)", 5.6, 'Sans', 'c', GREY)
    f.wire([(150, 126.4), (150, 114.6)]); f.wire([(150, 131), (150, 141.4)])
    f.wire([(152.6, 112), (162, 112)], bits=12, at=(0, 0.5))
    f.wire([(152.6, 144), (162, 144)], bits=12, at=(0, 0.5))
    f.text(163, 113, "dst[2k]", 6.2, 'SerifI', 'l'); f.text(163, 145, "dst[2k+1]", 6.2, 'SerifI', 'l')
    f.lines(18, 162, ["4 multiplications per pair (3 Karatsuba + 1 for ζ₂) on 8 lanes: 2 cycles per row,",
                      "64 cycles per polynomial product; read to write 17 cycles (two passes)."],
            6.0, 3.1, 'Sans', 'l', GREY)

    # ---------------------------------------------------------------- (c) multiplexer settings
    f.text(186, 92, "(c)", 9, 'SerifB', 'l')
    f.text(196, 92, "Lane selects (Fig. 2) per operation", 7.2, 'SansB', 'l', '#333333')
    table(f, 186, 98, [("op", 22), ("MA", 15), ("MB", 13), ("V", 12), ("A′", 13), ("B′", 15)], [
        ["NTT", "ζ", "b", "a", "v + r", "v − r"],
        ["INTT", "ζ", "b − a", "a + b", "v", "r"],
        ["INTT m=0, h=0", "ζ·3303", "b − a", "–", "–", "r (hold)"],
        ["INTT m=0, h=1", "3303", "a + b", "–", "r", "held"],
        ["PADD", "–", "–", "a + b", "v", "–"],
        ["PSUB", "–", "–", "a − b", "v", "–"],
        ["BASEMUL", "operands of (b)", "", "", "", ""],
    ], size=6.0, rh=5.0)
    f.lines(186, 144, ["v: value in the delay line next to the multiplier;  r: multiplier result.",
                       "Layer m = 0 of INTT multiplies by 1/128 = 3303 (mod q) inside the",
                       "butterfly; the two products take two cycles (h = 0, 1) per step.",
                       "Selects come from the step tag that travels with the data."],
            5.9, 3.1, 'Sans', 'l', GREY)

    f.caption(n, "Arithmetic of a butterfly lane. (a) Pipelined Barrett modular multiplier; q = 3329 is "
                 "a sum of four powers of two, so qe·q needs only adders. (b) Polynomial base multiplication "
                 "in the NTT domain (FIPS 203 Algorithms 11–12) mapped onto the eight lanes in two cycles per "
                 "row of four coefficient pairs. (c) Settings of the lane multiplexers. Bus widths in bits.",
              y=180)
