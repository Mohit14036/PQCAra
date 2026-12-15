# Fig. 1: overall architecture (layout after VPQC Fig. 2): the SoC on the left,
# the co-processor opened up on the right.
from figlib import GREY, CTL, INK, FILL
from figlib import gblock, stack, zoom, container, GBLK, GDARK


def fig_system(f, n):
    # ================================================================ SoC (left)
    # CVA6 core
    f.rect(12, 22, 50, 76, '#ffffff', INK, 0.9, None, 2)
    f.text(37, 27, "CVA6 core", 8.5, 'SansB')
    f.text(37, 30.6, "RV64GC, 6 stages, Sv39", 6, 'Sans', 'c', GREY)
    gblock(f, 15, 34, 21, 10, "Frontend", "I$ 16 KiB", tsize=6.6, ssize=5.4)
    gblock(f, 38, 34, 21, 10, "Decode /", "Issue", tsize=6.6, ssize=6.6)
    gblock(f, 15, 48, 21, 12, "Execute", ["ALU, MUL,", "FPU, LSU"], tsize=6.6, ssize=5.4)
    gblock(f, 38, 48, 21, 12, "CV-X-IF", "unit", fill='#ffffff', tsize=6.6, ssize=6.6)
    gblock(f, 15, 64, 44, 8, "Commit", None, tsize=6.6)
    gblock(f, 15, 78, 44, 14, "D$ (HPDcache)", ["32 KiB, 8-way,", "write-through"], tsize=6.6, ssize=5.4)
    f.wire([(36, 39), (38, 39)], arrow=True)
    f.wire([(48.5, 44), (48.5, 48)], arrow=True)
    f.wire([(25.5, 60), (25.5, 64)], arrow=True)
    f.wire([(25.5, 72), (25.5, 78)], bits=64, at=(0, 0.5), start_arrow=True)
    f.wire([(48.5, 64), (48.5, 60)], dash=(1.2, 0.9))
    f.text(50, 63.3, "commit", 5.2, 'SansI', 'l', CTL)

    # CV-X-IF channels, CVA6 -> co-processor (handshakes as in VPQC Fig. 2)
    X0, X1 = 62, 86
    ch = [("issue", 99, 1, 41), ("issue resp", 4, -1, 47), ("register", 197, 1, 53),
          ("commit", 68, 1, 59), ("result", 137, -1, 65)]
    for name, b, d, y in ch:
        pts = [(X0, y), (X1, y)] if d > 0 else [(X1, y), (X0, y)]
        f.wire(pts, bits=b, at=(0, 0.72 if d > 0 else 0.28), color=INK, lw=0.8)
        f.text(X0 + 1.2, y - 1.3, name, 5.6, 'Sans', 'l')
    f.text(74, 38.0 - 2.2, "CV-X-IF", 6.8, 'SansB')
    # the co-processor as a block of the SoC
    CP = (86, 34, 16, 38)
    gblock(f, *CP, "", None, fill=GDARK)
    f.text(94, 50, "ML-KEM", 6.8, 'SansB'); f.text(94, 53.4, "co-", 6.8, 'SansB')
    f.text(94, 56.8, "processor", 6.8, 'SansB')

    # AXI crossbar, memory and UART
    f.wire([(37, 92), (37, 106)], bits=64, at=(0, 0.5), start_arrow=True)
    f.wire([(94, 72), (94, 106)], bits=64, at=(0, 0.5), start_arrow=True)
    f.text(38.6, 101, "AXI4", 5.4, 'Sans', 'l', GREY)
    f.text(95.6, 101, "AXI4", 5.4, 'Sans', 'l', GREY)
    gblock(f, 12, 106, 92, 10, "AXI4 crossbar  (2 masters × 2 slaves)", None, tsize=6.8)
    f.wire([(37, 116), (37, 124)], bits=64, at=(0, 0.5), start_arrow=True)
    f.wire([(86, 116), (86, 124)], bits=64, at=(0, 0.5), start_arrow=True)
    f.sram(12, 124, 50, 16, "On-chip memory", ["256 KiB BRAM, 0x8000_0000", "program, data, stack"])
    gblock(f, 70, 124, 34, 16, "UART", ["0x1000_0000", "115 200 baud"], tsize=7, ssize=5.6)
    f.text(58, 148, "SoC: CVA6 + co-processor + memory (soc/mlkem_soc_top.sv)", 6.2, 'SansI', 'c', GREY)

    # ================================================================ co-processor (right)
    B = (112, 14, 176, 168)
    container(f, *B)
    f.text(200, 19.5, "ML-KEM co-processor  (mlkem_cop)", 9, 'SansB')
    zoom(f, CP, (B[0], B[1] + 6, 0, B[3] - 12))

    # CV-X-IF ports at the left edge
    f.wire([(112, 31), (118, 31)], bits=None, color=INK)
    f.wire([(112, 36), (118, 36)], bits=None, color=INK)
    f.wire([(118, 41), (112, 41)], bits=None, color=INK)
    f.text(113, 29.6, "issue", 4.8, 'Sans', 'l', GREY)
    f.text(113, 34.6, "commit", 4.8, 'Sans', 'l', GREY)
    f.text(113, 44.4, "result", 4.8, 'Sans', 'l', GREY)
    # front end / decoder
    gblock(f, 118, 26, 26, 20, "Decoder", ["custom-0, 17 ops", "result / PSYNC"], tsize=7.2, ssize=5.4)
    # work queue
    f.wire([(131, 46), (131, 48)], arrow=False)
    f.wire([(141, 46), (141, 52)], bits=140, at=(0, 0.5))
    f.fifo(118, 52, 26, 8, 8, None)
    f.text(131, 63.6, "Work queue  8 × 140 b", 5.8, 'SansB')
    f.text(131, 66.6, "FIFO, committed entries only", 4.8, 'Sans', 'c', GREY)
    f.wire([(131, 60), (131, 70)], bits=None)
    # executor
    gblock(f, 118, 70, 26, 44, "Executor", None, tsize=7.4, title_pos='t')
    f.lines(131, 80, ["dual issue:", "memory slot", "+ poly slot", "", "slot hazard", "check"], 5.6, 3.0,
            'Sans', 'c', GREY)
    f.rect(124, 102, 14, 7, '#ffffff', INK, 0.6)
    f.text(131, 106.6, "slot ≠ ?", 6.2, 'SerifI', 'c')
    gblock(f, 118, 120, 26, 12, "Status", ["PSTAT counters"], tsize=6.6, ssize=5.4)
    f.wire([(131, 114), (131, 120)], dash=(1.2, 0.9))

    # LSU (sub-blocks)
    f.rect(152, 26, 40, 34, '#ffffff', INK, 0.8, None, 1.5)
    f.text(172, 30.4, "LSU  (PLOAD / PSTORE)", 6.8, 'SansB')
    gblock(f, 155, 33, 16, 8, "bit buffer", "192 b", tsize=5.8, ssize=5.0, fill='#ffffff')
    gblock(f, 174, 33, 15, 8, "Unpack", "Decomp_d", tsize=5.8, ssize=5.0)
    gblock(f, 174, 45, 15, 8, "Comp_d", "Pack", tsize=5.8, ssize=5.0)
    gblock(f, 155, 45, 16, 8, "AXI R/W", "64-bit beats", tsize=5.8, ssize=5.0, fill='#ffffff')
    f.wire([(171, 37), (174, 37)]); f.wire([(174, 49), (171, 49)])
    f.wire([(163, 45), (163, 41)]);
    f.text(172, 57.5, "8 lanes, 1 row / cycle", 5.2, 'Sans', 'c', GREY)
    # Keccak unit (sub-blocks)
    f.rect(152, 66, 40, 58, '#ffffff', INK, 0.8, None, 1.5)
    f.text(172, 70.4, "Keccak unit", 6.8, 'SansB')
    gblock(f, 155, 73, 34, 8, "rd stream", "AXI R → bytes", tsize=5.8, ssize=5.0, fill='#ffffff')
    gblock(f, 155, 85, 34, 12, "Keccak-f[1600]", "θ ρ π χ ι  × 2 / cycle", tsize=6.2, ssize=5.6, fill=GDARK)
    f.wire([(172, 81), (172, 85)], bits=64, at=(0, 0.5))
    gblock(f, 155, 101, 16, 9, "wr stream", "→ AXI W", tsize=5.6, ssize=5.0, fill='#ffffff')
    gblock(f, 173, 101, 16, 9, "Samplers", "GENA/NOISE", tsize=5.6, ssize=5.0)
    f.wire([(163, 97), (163, 101)], bits=64, at=(0, 0.5))
    f.wire([(181, 97), (181, 101)], bits=64, at=(0, 0.5))
    f.text(172, 118.6, "rejection (< q), CBD (η)", 5.2, 'Sans', 'c', GREY)

    # executor -> units
    f.wire([(144, 74), (147, 74), (147, 42), (152, 42)], bits=76, at=(1, 0.28), tag_side='b')
    f.wire([(144, 92), (152, 92)], bits=115, at=(0, 0.5))
    f.wire([(144, 110), (146, 110), (146, 168), (206, 168), (206, 160)], bits=20, at=(2, 0.25))
    f.text(176, 166.4, "start, op, slots", 5.2, 'SansI', 'c', GREY)

    # AXI mux of LSU and Keccak
    f.mux(160, 130, 22, 7, inputs=(), out_side='b')
    f.wire([(155, 53), (155, 62), (149.8, 62), (149.8, 127), (165, 127), (165, 130)])
    f.wire([(177, 124), (177, 130)])
    f.text(184, 135.0, "AXI mux", 6, 'SansB', 'l')
    f.wire([(171, 137), (171, 182)], bits=64, at=(0, 0.12))
    f.text(172.6, 154, "AXI4 master", 5.4, 'Sans', 'l', GREY)
    f.text(172.6, 157.2, "to crossbar", 5.4, 'Sans', 'l', GREY)

    # side-port multiplexer and poly memory
    f.mux(200, 34, 7, 40, inputs=(1, 2, 3), out_side='r')
    f.text(203.5, 31.4, "side port", 5.6, 'SansB')
    f.wire([(192, 41), (200, 41)], bits=108, at=(0, 0.5))
    f.wire([(189, 106), (194, 106), (194, 54), (200, 54)], bits=108, at=(1, 0.2), tag_side='b')
    f.wire([(193, 64), (200, 64)], bits=None)
    f.text(192, 63.0, "executor", 5.2, 'SansI', 'r', GREY)
    f.text(192, 66.0, "(PZERO/PWRC/PRDC)", 5.0, 'SansI', 'r', GREY)
    f.wire([(207, 54), (214, 54)], bits=108, at=(0, 0.5))
    # poly memory: two dual-port banks
    f.rect(214, 26, 70, 56, FILL['mem'], INK, 0.9, None, 1.5)
    f.text(249, 30.6, "Poly memory  (12 KiB, 32 slots × 256 coefficients)", 6.6, 'SansB')
    f.sram(218, 35, 30, 28, "Bank 0", ["512 × 96 b", "dual port", "rows r, parity 0"], fill='#ffffff')
    f.sram(251, 35, 30, 28, "Bank 1", ["512 × 96 b", "dual port", "rows r, parity 1"], fill='#ffffff')
    f.text(249, 69, "row = 8 coefficients × 12 b;  bank = parity(r),  addr = {slot, r[4:1]}", 5.6,
           'Sans', 'c', GREY)
    f.text(249, 73, "port arbiter: poly unit first, side port takes an idle port", 5.6, 'Sans', 'c', GREY)
    f.text(249, 77, "side rdata 96 b back to LSU / Keccak / executor", 5.6, 'Sans', 'c', GREY)

    # poly unit (NTT core) with sub-blocks
    P = (196, 92, 88, 68)
    f.rect(*P, '#ffffff', INK, 0.9, None, 1.5)
    f.text(240, 96.6, "Poly unit  (NTT core)", 7, 'SansB')
    f.xbar(200, 106, 14, 36, "gather", None, n=6)
    stack(f, 222, 110, 30, 30, k=4, d=1.6)
    f.text(237, 121, "Vectorized", 6.6, 'SansB'); f.text(237, 124.4, "butterfly", 6.6, 'SansB')
    f.text(237, 127.8, "lanes × 8", 6.6, 'SansB')
    f.op(231, 134, '+', r=1.6); f.op(235.5, 134, '-', r=1.6); f.op(240, 134, 'x', r=1.6)
    f.text(243, 134.9, "mod q", 5.6, 'SerifI', 'l', GREY)
    f.xbar(266, 106, 14, 36, "scatter", None, n=6)
    gblock(f, 222, 146, 17, 10, "ζ ROM", "8 × 128×12", tsize=6, ssize=5.0, fill=FILL['rom'])
    gblock(f, 242, 146, 22, 10, "Sequencer", "layer, step, tag", tsize=6, ssize=5.0)
    f.wire([(214, 124), (222, 124)], bits=192, at=(0, 0.5))
    f.wire([(252, 124), (266, 124)], bits=192, at=(0, 0.5))
    f.text(218, 121.0, "", 5)
    f.wire([(230, 146), (230, 141)], bits=96, at=(0, 0.5))
    # raw bank ports between poly memory and poly unit
    f.wire([(273, 106), (273, 82)], bits=428, at=(0, 0.5))
    f.wire([(207, 82), (207, 106)], bits=384, at=(0, 0.5))
    f.text(275, 99, "write", 5.4, 'Sans', 'l', GREY)
    f.text(205.5, 99, "read", 5.4, 'Sans', 'r', GREY)
    f.text(240, 88.4, "4 raw bank ports (both ports of both banks)", 5.4, 'SansI', 'c', GREY)

    from figlib import legend
    legend(f, 12, 154, [('bus', "bus, width in bits"), ('ctl', "control"), ('mux', "multiplexer"),
                        ('ops', "add, subtract, multiply (mod q)")], w=46)

    f.caption(n, "Architecture of the ML-KEM SoC. Left: CVA6 offloads custom-0 instructions to the co-processor "
                 "over the CORE-V eXtension Interface (CV-X-IF); both reach the on-chip memory through an AXI4 "
                 "crossbar. Right: the co-processor. Instructions are decoded, queued until CVA6 commits them and "
                 "executed two at a time: one on the memory side (LSU or Keccak unit, which own the AXI master) "
                 "and one on the poly unit. All units exchange whole rows of eight 12-bit coefficients with the "
                 "banked poly memory. Bus widths in bits.", y=188, width=262)
