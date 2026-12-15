# Fig.: one butterfly lane of the poly unit (mlkem_cop_poly.sv), stage by stage.
from figlib import FILL, GREY, CTL


def fig_lane(f, n):
    # ---------------------------------------------------------------- (a) lane datapath
    Y0, Y1 = 28, 101                       # extent of the pipeline registers
    # eight lanes: stacked copies behind the lane box
    for k in (2, 1):
        f.rect(72 + 1.6 * k, 25 - 1.6 * k, 154, 79, '#f7f9fc', GREY, 0.4, None, 1.2)
    f.rect(72, 25, 154, 79, '#fbfcfe', GREY, 0.6, (2.5, 1.5), 1.2)
    f.text(170, 21.0, "lane i of 8  (identical lanes, one butterfly per cycle each)", 6.8, 'SansB', 'c', '#333333')

    # inputs from the two memory banks and the zeta index
    f.text(14, 37.6, "row X", 6.6, 'Sans', 'l', GREY)
    f.text(14, 53.6, "row Y", 6.6, 'Sans', 'l', GREY)
    f.wire([(14, 40), (48, 40)], bits=96, at=(0, 0.45))
    f.wire([(14, 56), (48, 56)], bits=96, at=(0, 0.45))
    f.text(14, 98.6, "from bank ports a", 5.8, 'SansI', 'l', GREY)
    f.text(14, 83.4, "index k", 6, 'SerifI', 'l', GREY)
    f.wire([(14, 86), (22, 86)], bits=7, at=(0, 0.5))
    f.rom(22, 81, 14, 11, "ζ ROM", "128 × 12")
    f.wire([(36, 86.5), (40, 86.5)], bits=None)
    f.mux(40, 82, 4.5, 13, inputs=(1, 2), sel='b')
    f.text(41, 100.5, "ζ·3303", 5.6, 'SerifI', 'c', GREY)
    f.wire([(42.2, 99), (42.2, 95.5)], arrow=False)
    f.wire([(39.5, 91.7), (40, 91.7)], arrow=False)
    f.seg(42.2, 99, 39.5, 99, 0.55, CTL); f.seg(39.5, 99, 39.5, 91.7, 0.55, CTL)
    f.wire([(44.5, 88.5), (48, 88.5)], bits=None)
    f.stage_bar(48, Y0, Y1, "S2")

    # gather network: row X, row Y -> (a, b) of this lane
    f.wire([(49.6, 40), (56, 40)], bits=None)
    f.wire([(49.6, 56), (56, 56)], bits=None)
    f.xbar(56, 32, 14, 32, "gather", "8 × (a, b)", n=6)
    # a and b of lane i
    f.wire([(70, 38), (100, 38)], bits=12, at=(0, 0.12))
    f.text(71.5, 36.2, "a", 7, 'SerifI', 'l')
    f.wire([(70, 58), (77, 58), (77, 62), (100, 62)], bits=12, at=(0, 0.45), arrow=True)
    f.text(71.5, 56.2, "b", 7, 'SerifI', 'l')
    # adder and subtractor (mod q)
    f.op(86, 45, '+', sub='mod q')
    f.op(86, 53.5, '-', sub='mod q')
    f.dot(74, 38); f.wire([(74, 38), (74, 44.2), (83.4, 44.2)])
    f.dot(74, 44.2); f.wire([(74, 44.2), (74, 52.7), (83.4, 52.7)])
    f.dot(77, 60); f.wire([(77, 60), (78.6, 60), (78.6, 45.8), (83.4, 45.8)])
    f.dot(78.6, 54.3); f.wire([(78.6, 54.3), (83.4, 54.3)])
    f.text(86, 41.2, "s", 6.6, 'SerifI', 'c')
    f.text(86, 59.4, "d", 6.6, 'SerifI', 'c')
    # operand multiplexers
    ysV, oV = f.mux(100, 32, 5.5, 24, inputs=(1, 2, 3), in_labels=None)          # V: a, s, d
    f.wire([(88.6, 45), (94, 45), (94, 44), (100, 44)])
    f.dot(95.6, 53.5); f.wire([(88.6, 53.5), (97, 53.5), (97, 50), (100, 50)])
    ysB, oB = f.mux(100, 60, 5.5, 24, inputs=(1, 2, 3))                       # MB: b, d, s
    f.wire([(97, 53.5), (97, 72), (100, 72)])
    f.dot(94, 45); f.wire([(94, 45), (94, 78), (100, 78)])
    f.mux(100, 84, 5.5, 13, inputs=(1, 2))                                     # MA: zeta, 3303
    f.wire([(49.6, 88.5), (100, 88.5)], bits=12, at=(0, 0.5))
    f.text(60, 86.8, "ζ", 7.5, 'SerifI', 'c')
    f.text(96.5, 93.3, "3303", 5.6, 'Serif', 'r', GREY)
    f.wire([(97, 92.8), (100, 92.8)], arrow=False)
    for x, yb, lab in [(102.7, 56, "V"), (102.7, 84, "MB"), (102.7, 97, "MA")]:
        f.text(x, yb - 1.0 if lab != "V" else yb - 1.0, "", 5)
    f.text(102.7, 30.6, "V", 6.2, 'SansB', 'c')
    f.text(107.5, 62.0, "MB", 6.2, 'SansB', 'l')
    f.text(107.5, 86.0, "MA", 6.2, 'SansB', 'l')
    f.wire([(105.5, 44), (112, 44)], bits=12, at=(0, 0.5))
    f.wire([(105.5, 72), (112, 72)], bits=12, at=(0, 0.5))
    f.wire([(105.5, 90.5), (112, 90.5)], bits=12, at=(0, 0.5))
    f.stage_bar(112, Y0, Y1, "S3")

    # Barrett multiplier (5 stages) and the matching delay line for v
    f.wire([(113.6, 44), (120, 44)])
    f.delay(120, 40, 44, 8, 5, "v₃ … v₈  (delay line, 5 registers)")
    f.wire([(164, 44), (172, 44)], bits=12, at=(0, 0.5))
    f.rect(120, 62, 44, 34, '#ffffff', '#000000', 0.8, None, 0.8)
    f.text(142, 67, "modular multiplier", 7.2, 'SansB')
    f.text(142, 70.4, "Barrett, 5 stages (Fig. 3a)", 6, 'Sans', 'c', GREY)
    for i in range(1, 5):
        f.seg(120 + 44 * i / 5, 73, 120 + 44 * i / 5, 96, 0.4, GREY, (1, 1))
    f.op(132, 84, 'x')
    f.rect(140, 79, 20, 10, '#ffffff', '#000000', 0.6)
    f.text(150, 83.2, "mod q", 6.6, 'SerifI', 'c')
    f.text(150, 86.6, "Barrett", 5.6, 'Sans', 'c', GREY)
    f.wire([(113.6, 72), (126, 72), (126, 82.5), (129.4, 82.5)])
    f.wire([(113.6, 90.5), (126, 90.5), (126, 85.5), (129.4, 85.5)])
    f.wire([(134.6, 84), (140, 84)], bits=24, at=(0, 0.5))
    f.wire([(160, 84), (172, 84)], bits=12, at=(0, 0.5))
    f.text(167, 82.0, "r", 7, 'SerifI', 'c')
    f.text(117, 70.6, "mb", 6, 'SerifI', 'c', GREY)
    f.text(117, 89.0, "ma", 6, 'SerifI', 'c', GREY)
    f.stage_bar(172, Y0, Y1, "S8")

    # end of the butterfly
    f.op(186, 52, '+', sub='mod q')
    f.op(186, 66, '-', sub='mod q')
    f.dot(177, 44); f.wire([(173.6, 44), (196, 44)])
    f.wire([(177, 44), (177, 51.2), (183.4, 51.2)])
    f.dot(177, 51.2); f.wire([(177, 51.2), (177, 65.2), (183.4, 65.2)])
    f.dot(179.5, 84); f.wire([(173.6, 84), (196, 84)])
    f.wire([(179.5, 84), (179.5, 66.8), (183.4, 66.8)])
    f.dot(179.5, 66.8); f.wire([(179.5, 66.8), (179.5, 52.8), (183.4, 52.8)])
    f.text(174.8, 42.4, "v", 7, 'SerifI', 'c')
    f.mux(196, 36, 5.5, 26, inputs=(1, 2, 3))                     # A': v, v+r, r
    f.wire([(188.6, 52), (192, 52), (192, 49), (196, 49)])
    f.wire([(196, 44), (196, 42.5)], arrow=False)
    f.seg(192.5, 44, 196, 44, 1.0); f.seg(196, 44, 196, 42.5, 0.01)
    f.dot(193.5, 84); f.wire([(193.5, 84), (193.5, 55.5), (196, 55.5)])
    f.mux(196, 62, 5.5, 26, inputs=(1, 2))                        # B': v-r, r
    f.wire([(188.6, 66), (192, 66), (192, 70.7), (196, 70.7)])
    f.wire([(193.5, 84), (193.5, 79.3), (196, 79.3)], arrow=True)
    f.text(198.3, 47.0, "A′", 6.0, 'SansB', 'c')
    f.text(198.3, 74.0, "B′", 6.0, 'SansB', 'c')
    f.wire([(201.5, 49), (208, 49)], bits=12, at=(0, 0.5))
    f.wire([(201.5, 75), (208, 75)], bits=12, at=(0, 0.5))
    f.stage_bar(208, Y0, Y1, "S9")
    f.text(213, 47.2, "a′", 7, 'SerifI', 'c')
    f.text(213, 73.2, "b′", 7, 'SerifI', 'c')
    # b' of the first cycle of a last-layer INTT step is held for one cycle
    f.dot(212, 75)
    f.wire([(209.6, 75), (222, 75)])
    f.wire([(212, 75), (212, 90), (214, 90)])
    f.reg(214, 86.5, 7, 2.4)
    f.text(215.2, 96.5, "hold", 5.6, 'Sans', 'c', GREY)
    f.wire([(216.4, 90), (219, 90), (219, 81), (222, 81)])
    f.mux(222, 70, 4.5, 14, inputs=(1, 2))

    # scatter network -> rows X', Y' to the write ports
    f.wire([(209.6, 49), (232, 49)])
    f.wire([(226.5, 77), (232, 77)])
    f.xbar(232, 36, 14, 48, "scatter", "8 × (a′, b′)", n=7)
    f.wire([(246, 46), (270, 46)], bits=96, at=(0, 0.5))
    f.wire([(246, 74), (270, 74)], bits=96, at=(0, 0.5))
    f.text(271, 46.9, "row X′", 6.6, 'Sans', 'l', GREY)
    f.text(271, 74.9, "row Y′", 6.6, 'Sans', 'l', GREY)
    f.text(271, 80, "to bank", 5.8, 'SansI', 'l', GREY)
    f.text(271, 83, "ports b", 5.8, 'SansI', 'l', GREY)

    # control: selects of the multiplexers come from the step tag
    f.rect(40, 106, 200, 6, '#f4f4f4', '#000000', 0.6)
    f.text(140, 110.2, "sequencer and step tag pipeline:  op,  layer m,  half-step h  →  multiplexer selects", 6.6,
           'Sans', 'c')
    for x, ytop in [(42.2, 97.6), (102.7, 54.0), (102.7, 81.0), (102.7, 94.4),
                    (198.7, 56.8), (198.7, 82.8), (224.2, 81.2)]:
        f.wire([(x, 106), (x, ytop)], dash=(1.2, 0.9), color=CTL)

    f.lines(40, 122, [
        "NTT (Cooley–Tukey):  a′ = a + ζ·b,   b′ = a − ζ·b          INTT (Gentleman–Sande):  a′ = a + b,   b′ = ζ·(b − a)",
        "INTT layer 0 folds in the scaling by 3303 (= 1/128 mod q):  a′ = 3303·(a + b),  b′ = (ζ·3303)·(b − a), two cycles per step",
        "PADD: a′ = a + b,   PSUB: a′ = a − b  (the subtractor then gives a − b);   d = b − a otherwise.   All arithmetic mod q = 3329, 12-bit.",
        "Read to write: 9 cycles; the step tag (valid, op, layer m, rows X/Y, half-step h) travels with the data and drives the selects (Fig. 3c)."],
        7, 4.2, 'Serif', 'l')
    f.caption(n, "One butterfly lane of the poly unit between the gather and scatter networks shared by the "
                 "eight lanes. S2–S9 are the pipeline registers. The lane computes one Cooley–Tukey (NTT) or "
                 "Gentleman–Sande (INTT) butterfly per cycle on 12-bit coefficients; the modular multiplier is "
                 "shown in Fig. 3a and the select settings in Fig. 3c. Bus widths in bits.", y=146)
