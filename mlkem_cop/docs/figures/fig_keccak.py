# Fig.: Keccak unit (mlkem_cop_keccak.sv, mlkem_cop_keccak_core.sv) and the two samplers.
from figlib import GREY, CTL, INK, FILL, gblock, stack, legend


def round_chain(f, x, y, h, label):
    """theta rho pi chi iota chain, VPQC Fig. 3 style; returns the x after the chain."""
    w, g = 7, 2.4
    for k, s in enumerate(["θ", "ρ", "π", "χ", "ι"]):
        bx = x + k * (w + g)
        f.rect(bx, y, w, h, '#e4e4e4', INK, 0.7, None, 0.8)
        f.text(bx + w / 2, y + h / 2 + 1.8, s, 10, 'SerifI')
        if k < 4:
            f.wire([(bx + w, y + h / 2), (bx + w + g, y + h / 2)], bits=None)
    f.text(x + (5 * w + 4 * g) / 2, y - 1.6, label, 5.8, 'Sans', 'c', GREY)
    return x + 5 * w + 4 * g


def fig_keccak(f, n):
    # ---------------------------------------------------------------- (a) Keccak unit
    f.text(14, 20, "(a)", 9, 'SerifB', 'l')
    f.text(24, 20, "Keccak unit: sponge core with two rounds per cycle", 7.2, 'SansB', 'l', '#333333')
    # read stream
    f.text(14, 44.6, "AXI R", 6.4, 'Sans', 'l', GREY)
    f.wire([(14, 39), (26, 39)], bits=64, at=(0, 0.5))
    gblock(f, 26, 31, 20, 16, "rd stream", ["byte aligner", "any alignment"], tsize=6.6, ssize=5.2)
    f.wire([(46, 39), (58, 39)], bits=64, at=(0, 0.5))
    f.text(52, 43.8, "≤ 8 B", 5.4, 'Sans', 'c', GREY)
    # absorb XOR into the state at byte position pos
    f.op(61, 39, 'xor', r=2.6)
    f.text(61, 33.6, "absorb at pos", 5.4, 'Sans', 'c', GREY)
    # state register
    f.wire([(63.6, 39), (70, 39)], bits=None)
    f.rect(70, 28, 8, 58, '#d9d9d9', INK, 0.7)
    for k in range(1, 25):
        f.seg(70, 28 + 58 * k / 25, 78, 28 + 58 * k / 25, 0.2, '#888888')
    f.text(74, 26.4, "state", 5.8, 'SansB', 'c')
    f.text(74, 90, "25 × 64", 5.4, 'Sans', 'c', GREY)
    f.text(74, 93, "1600 b", 5.4, 'Sans', 'c', GREY)
    # two rounds
    f.wire([(78, 52), (84, 52)], bits=1600, at=(0, 0.5))
    x1 = round_chain(f, 86, 46, 12, "round 2i")
    f.wire([(x1, 52), (x1 + 6, 52)], bits=None)
    x2 = round_chain(f, x1 + 6, 46, 12, "round 2i + 1")
    gblock(f, 116, 66, 22, 10, "RC ROM", ["24 × 64"], tsize=6.4, ssize=5.0, fill=FILL['rom'])
    f.wire([(127.1, 66), (127.1, 58)], bits=None, dash=(1.2, 0.9))
    f.wire([(138, 71), (x2 - 3.5, 71), (x2 - 3.5, 58)], bits=None, dash=(1.2, 0.9))
    f.text(127, 81, "rounds i = 0..11:  12 cycles per Keccak-f[1600]", 5.8, 'Sans', 'c', GREY)
    f.wire([(x2, 52), (x2 + 4, 52), (x2 + 4, 98), (66, 98), (66, 70), (70, 70)], bits=1600, at=(1, 0.5))
    # squeeze
    f.wire([(78, 36), (84, 36), (84, 33), (190, 33)], bits=64, at=(2, 0.85))
    f.text(132, 30.4, "squeeze: up to 8 bytes per cycle from pos (lazy permutation when pos = rate)", 5.6,
           'Sans', 'c', GREY)
    f.dot(190, 33)
    f.wire([(190, 33), (204, 33)], bits=None)
    gblock(f, 204, 27, 22, 12, "wr stream", ["AXI W, 64-bit"], tsize=6.6, ssize=5.2)
    f.wire([(226, 33), (240, 33)], bits=64, at=(0, 0.5))
    f.text(241, 34, "AXI W", 6.4, 'Sans', 'l', GREY)
    f.text(215, 44, "KSQUEEZE", 5.6, 'SansI', 'c', GREY)
    f.wire([(190, 33), (190, 56), (204, 56)], bits=64, at=(1, 0.6))
    gblock(f, 204, 50, 22, 12, "bit buffer", ["128 b"], tsize=6.6, ssize=5.2)
    f.text(215, 66, "GENA / NOISE", 5.6, 'SansI', 'c', GREY)
    f.wire([(226, 56), (240, 56)], bits=48, at=(0, 0.5))
    f.text(241, 57, "to samplers", 6.0, 'Sans', 'l', GREY)
    f.lines(190, 86, ["Modes (KINIT): SHA3-256, SHA3-512, SHAKE128, SHAKE256.",
                      "Padding (domain byte, 0x80 at rate − 1) on the first squeeze.",
                      "GENA / NOISE start their own sponge: ρ‖j‖i or σ‖N."],
            5.8, 3.0, 'Sans', 'l', GREY)

    # ---------------------------------------------------------------- (b) rejection sampler
    f.text(14, 110, "(b)", 9, 'SerifB', 'l')
    f.text(24, 110, "Rejection sampler (GENA, SampleNTT)", 7.2, 'SansB', 'l', '#333333')
    f.text(14, 122.6, "6 B", 6, 'Sans', 'l', GREY)
    f.wire([(14, 127), (24, 127)], bits=48, at=(0, 0.6))
    f.rect(24, 119, 6, 64, '#d9d9d9', INK, 0.6)
    f.text(27, 117.4, "b0..b5", 5.4, 'Serif', 'c', GREY)
    labs = ["d₁ = b₀ + 256·(b₁ mod 16)", "d₂ = ⌊b₁/16⌋ + 16·b₂", "d₁′ (b₃, b₄)", "d₂′ (b₄, b₅)"]
    labs[1] = "d₂ = b₁/16 + 16·b₂"
    for k in range(4):
        y = 122 + k * 15
        f.wire([(30, y + 4), (36, y + 4)], bits=None)
        f.text(37, y - 0.8, labs[k], 5.4, 'SerifI', 'l', GREY)
        f.wire([(36, y + 4), (56, y + 4)], bits=12, at=(0, 0.5))
        gblock(f, 56, y, 14, 8, "< q ?", None, tsize=6.2)
        f.text(63, y + 11, "COMP", 5.0, 'SansB', 'c', GREY)
        f.dot(52, y + 4)
        f.wire([(52, y + 4), (52, y + 10.5), (80, y + 10.5)], bits=None)
        f.wire([(70, y + 4), (80, y + 4)], dash=(1.2, 0.9), color=CTL)
    gblock(f, 80, 120, 18, 64, "compact", ["keep the", "accepted", "values in", "order"], tsize=6.6, ssize=5.2)
    f.wire([(98, 152), (106, 152)], bits=None)
    f.text(102, 149.4, "0–4", 5.4, 'Sans', 'c', GREY)
    # coefficient buffer
    f.rect(106, 136, 10, 32, '#eef4e4', INK, 0.7)
    for k in range(1, 12):
        f.seg(106, 136 + 32 * k / 12, 116, 136 + 32 * k / 12, 0.3, GREY)
    f.text(111, 134.4, "cb", 5.8, 'SansB', 'c')
    f.text(111, 172, "12 × 12 b", 5.2, 'Sans', 'c', GREY)
    f.wire([(116, 152), (126, 152)], bits=96, at=(0, 0.5))
    f.text(121, 158, "≥ 8 ready", 5.2, 'SansI', 'c', CTL)
    f.text(127, 153, "row", 6.0, 'Sans', 'l', GREY)
    f.text(127, 156.2, "(side port)", 5.4, 'Sans', 'l', GREY)
    f.lines(14, 189, ["Two candidates per 3 bytes, four per cycle; stops after 256 accepted values (32 rows)."],
            5.8, 3.0, 'Sans', 'l', GREY)

    # ---------------------------------------------------------------- (c) CBD sampler
    f.text(150, 110, "(c)", 9, 'SerifB', 'l')
    f.text(160, 110, "CBD sampler (NOISE, η = 2 or 3)", 7.2, 'SansB', 'l', '#333333')
    f.text(150, 122.6, "16η b", 6, 'Sans', 'l', GREY)
    f.wire([(150, 127), (160, 127)], bits=48, at=(0, 0.6))
    f.rect(160, 119, 6, 54, '#d9d9d9', INK, 0.6)
    # one lane in front, stacked copies behind (8 lanes)
    LX, LY, LW, LH = 172, 126, 84, 40
    stack(f, LX, LY, LW, LH, k=4, d=2.0, fill='#f2f2f2')
    f.text(LX + LW - 1, LY - 7.8, "lane i, ×8", 6.4, 'SansB', 'r', '#333333')
    f.wire([(166, 136), (LX + 4, 136)], bits=None)
    f.wire([(166, 156), (LX + 4, 156)], bits=None)
    f.text(LX + 1.2, 133.0, "x bits", 5.2, 'Sans', 'l', GREY)
    f.text(LX + 1.2, 153.0, "y bits", 5.2, 'Sans', 'l', GREY)
    f.wire([(LX + 4, 136), (LX + 14, 136)], bits=3, at=(0, 0.5))
    f.wire([(LX + 4, 156), (LX + 14, 156)], bits=3, at=(0, 0.5))
    gblock(f, LX + 14, 131, 12, 10, "HW", None, tsize=6.8, fill='#d0d0d0')
    gblock(f, LX + 14, 151, 12, 10, "HW", None, tsize=6.8, fill='#d0d0d0')
    f.wire([(LX + 26, 136), (LX + 32, 136), (LX + 32, 144.4), (LX + 35.4, 144.4)], bits=2, at=(0, 0.5))
    f.wire([(LX + 26, 156), (LX + 32, 156), (LX + 32, 147.6), (LX + 35.4, 147.6)], bits=2, at=(0, 0.5))
    f.op(LX + 38, 146, '-')
    f.text(LX + 38, 141.0, "x − y", 5.4, 'SerifI', 'c', GREY)
    f.wire([(LX + 40.6, 146), (LX + 50, 146)], bits=None)
    gblock(f, LX + 50, 140, 16, 12, "mod q", ["+q if < 0"], tsize=6.4, ssize=5.0)
    f.wire([(LX + 66, 146), (LX + LW + 6, 146)], bits=12, at=(0, 0.45))
    f.text(LX + LW + 7, 147, "c[8r + i]", 6.0, 'SerifI', 'l')
    f.text(LX + LW + 7, 151, "8 × 12 = 96 b row", 5.4, 'Sans', 'l', GREY)
    f.lines(150, 180, ["HW: Hamming weight of η bits. Lane i takes bits 2ηi .. 2ηi + 2η − 1;",
                       "one row of eight coefficients per cycle, 32 cycles per polynomial."],
            5.8, 3.0, 'Sans', 'l', GREY)

    legend(f, 248, 20, [('bus', "bus, width in bits"), ('sig', "byte stream / signal"),
                        ('ctl', "control"), ('opxor', "XOR")], w=40)

    f.caption(n, "Keccak unit and samplers. (a) The sponge core keeps the 1600-bit state and computes two "
                 "Keccak-f rounds per cycle; bytes are absorbed from the AXI read stream and squeezed either to "
                 "memory or into a bit buffer that feeds the samplers. (b) Uniform rejection sampling of matrix "
                 "coefficients (FIPS 203 Algorithm 7). (c) Centred binomial sampling of noise (Algorithm 8); the "
                 "bit widths shown are for η = 3.", y=196.5)
