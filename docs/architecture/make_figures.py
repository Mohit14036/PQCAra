#!/usr/bin/env python3
"""Paper-style architecture figures of ML-KEM-768 on Ara (PQC-only build).

Writes one SVG per figure next to this script (final names, after renumber()):
  fig1_overview.svg   CVA6 + Ara and the PQC unit, with its gather / compute / scatter phases
  fig2_system.svg     CVA6 + Ara + memory system, steps 1-7 of one instruction
  fig3_lane.svg       one Ara lane with its PQC unit
  fig4_pqc_unit.svg   datapath of the PQC unit (vfu_pqc) with its phases
  fig5_mlkem.svg      ML-KEM-768 KeyGen / Encaps / Decaps mapped onto VPQC instructions
  fig6_keccak.svg     Keccak sponge and Keccak-f[1600] core
  fig7_samplers.svg   rejection sampler and CBD sampler
  fig8_ntt.svg        NTT core and its pipelined butterfly
  fig9_basemul.svg    base multiply-accumulate unit
  fig10_control.svg   PQC unit control FSM and the flow of one VPQC instruction
  table1..3_*.svg     VPQC instruction set, ML-KEM-768 results, comparison

Every width and size is taken from the RTL (ara_soc.sv, ara.sv, lane/*.sv,
lane/vfu_pqc.sv, pqc/*.v) for config/pqc_min.mk: NrLanes = 2, VLEN = 16384,
ELEN = 64, PQC_NTT_BF = 16, PQC_KECCAK_R = 1, PQC_BM_G = 1, PQC_STREAM = 1,
PQC_PACK = 1, PQC_STANDALONE_OPS = 0 (FPGA build).

Drawing conventions (as in journal block diagrams):
  - a bus is a line with a short slash and its width in bits next to it;
  - memories / register files are drawn with horizontal row lines;
  - multiplexers are trapezoids, pipeline registers are narrow bars;
  - dashed outlines group blocks, grey dashed blocks are removed in this build;
  - fill colour = function group (colour key in the figures);
  - black numbered circles mark the order of the data flow.
"""
import math
import os

HERE = os.path.dirname(os.path.abspath(__file__))
SANS = "Calibri, Carlito, 'Liberation Sans', Arial, Helvetica, sans-serif"
SERIF = "'Times New Roman', Times, 'DejaVu Serif', serif"

INK = "#1b1b1b"
CTRL = "#6a6a6a"
F_BLOCK = "#e7e7e7"
# Function-group colours, used the same way in every figure and in the colour key.
F_PQC = "#fbe5d6"      # PQC unit, element-wise datapath
F_HASH = "#cfe2f3"     # Keccak / SHA-3 / SHAKE
F_SAMP = "#d9ead3"     # rejection and CBD samplers
F_NTT = "#fff2cc"      # NTT, inverse NTT, base multiplication
F_CODEC = "#e6d7f0"    # encode / decode / compress
F_FO = "#dde4e8"       # Fujisaki-Okamoto helpers (compare, cmov)
F_MEM = "#ffffff"
F_CPU = "#f6f6f6"
F_RM = "#ffffff"


def esc(s):
    return s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")


class Fig:
    def __init__(self, w, h):
        self.w, self.h = w, h
        self.o = [
            f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" '
            f'viewBox="0 0 {w} {h}" font-family="{SANS}">',
            '<defs>'
            f'<marker id="ah" viewBox="0 0 10 10" refX="9.5" refY="5" markerWidth="8" markerHeight="8" '
            f'orient="auto-start-reverse"><path d="M0,1 L10,5 L0,9 z" fill="{INK}"/></marker>'
            f'<marker id="ahc" viewBox="0 0 10 10" refX="9.5" refY="5" markerWidth="7" markerHeight="7" '
            f'orient="auto-start-reverse"><path d="M0,1 L10,5 L0,9 z" fill="{CTRL}"/></marker>'
            '<marker id="aht" viewBox="0 0 10 10" refX="6" refY="5" markerUnits="userSpaceOnUse" markerWidth="22" '
            'markerHeight="22" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="#9a9a9a"/></marker>'
            '</defs>',
            f'<rect width="{w}" height="{h}" fill="white"/>',
        ]

    # ---------------------------------------------------------------- text
    def t(self, x, y, s, size=14, anchor="middle", bold=False, italic=False,
          color=INK, family=None, rotate=None):
        a = [f'x="{x}"', f'y="{y}"', f'font-size="{size}"', f'text-anchor="{anchor}"', f'fill="{color}"']
        if bold:
            a.append('font-weight="bold"')
        if italic:
            a.append('font-style="italic"')
        if family:
            a.append(f'font-family="{family}"')
        if rotate is not None:
            a.append(f'transform="rotate({rotate} {x} {y})"')
        self.o.append(f'<text {" ".join(a)}>{esc(s)}</text>')

    def caption(self, s, y=None):
        y = y or self.h - 22
        self.t(self.w / 2, y, s, 17, family=SERIF)

    # ---------------------------------------------------------------- shapes
    def rect(self, x, y, w, h, fill=F_BLOCK, stroke=INK, sw=1.4, dash=None, rx=0):
        d = f' stroke-dasharray="{dash}"' if dash else ""
        self.o.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" fill="{fill}" '
                      f'stroke="{stroke}" stroke-width="{sw}"{d}/>')

    def blk(self, x, y, w, h, name, sub=(), fill=F_BLOCK, size=15, ssize=12, dash=None,
            stroke=INK, sw=1.4, color=INK):
        """Block with a centred bold name and optional smaller lines below it."""
        self.rect(x, y, w, h, fill, stroke, sw, dash)
        sub = [sub] if isinstance(sub, str) else list(sub)
        lh = ssize + 3
        total = size + len(sub) * lh
        y0 = y + h / 2 - total / 2 + size * 0.82
        self.t(x + w / 2, y0, name, size, bold=True, color=color)
        for i, s in enumerate(sub):
            self.t(x + w / 2, y0 + 4 + (i + 1) * lh, s, ssize, color=color)

    def removed(self, x, y, w, h, name, size=13):
        self.blk(x, y, w, h, name, ["(removed)"], fill=F_RM, dash="5,4", stroke="#9a9a9a",
                 size=size, ssize=11, color="#8a8a8a")

    def group(self, x, y, w, h, label, size=14, anchor="start", fill="none", dash="7,5"):
        self.rect(x, y, w, h, fill, "#555", 1.2, dash, rx=8)
        if anchor == "start":
            self.t(x + 10, y + 19, label, size, anchor="start", bold=True)
        else:
            self.t(x + w / 2, y + 19, label, size, bold=True)

    def mem(self, x, y, w, h, name, sub=(), rows=None, fill=F_MEM, size=15, ssize=12, label_h=None):
        """Memory / register file: a header with the name, then row lines."""
        self.rect(x, y, w, h, fill)
        sub = [sub] if isinstance(sub, str) else list(sub)
        lh = ssize + 3
        hh = label_h or (size + 12 + len(sub) * lh)
        self.t(x + w / 2, y + size + 4, name, size, bold=True)
        for i, s in enumerate(sub):
            self.t(x + w / 2, y + size + 6 + (i + 1) * lh, s, ssize)
        ytop = y + hh
        self.line([(x, ytop), (x + w, ytop)])
        n = rows or max(3, int((h - hh) / 14))
        step = (y + h - ytop) / n
        for i in range(1, n):
            yy = ytop + i * step
            self.line([(x, yy), (x + w, yy)], sw=0.6, color="#888")

    def banks(self, x, y, w, h, n, name, sub=()):
        """Banked register file: a header, then n vertical banks."""
        self.rect(x, y, w, h, F_MEM)
        sub = [sub] if isinstance(sub, str) else list(sub)
        hh = 30 + 15 * len(sub)
        self.t(x + w / 2, y + 20, name, 15, bold=True)
        for i, s in enumerate(sub):
            self.t(x + w / 2, y + 22 + (i + 1) * 15, s, 12)
        self.line([(x, y + hh), (x + w, y + hh)])
        bw = w / n
        for i in range(n):
            bx = x + i * bw
            if i:
                self.line([(bx, y + hh), (bx, y + h)], sw=1)
            for r in range(1, 6):
                yy = y + hh + r * (h - hh) / 6
                self.line([(bx + 3, yy), (bx + bw - 3, yy)], sw=0.5, color="#999")
            self.t(bx + bw / 2, y + h - 6, f"B{i}", 10, color="#555")

    def mux(self, x, y, w, h, label="", sel=None, sel_side="bottom", size=12, rotate=True):
        """Multiplexer: trapezoid, wide side on the left."""
        s = h * 0.18
        pts = [(x, y), (x + w, y + s), (x + w, y + h - s), (x, y + h)]
        p = " ".join(f"{a},{b}" for a, b in pts)
        self.o.append(f'<polygon points="{p}" fill="white" stroke="{INK}" stroke-width="1.4"/>')
        if label:
            if rotate:
                self.t(x + w / 2 + 4, y + h / 2, label, size, bold=True, rotate=-90)
            else:
                self.t(x + w / 2, y + h / 2 + 4, label, size, bold=True)
        if sel:
            if sel_side == "bottom":
                self.arrow([(x + w / 2, y + h + 34), (x + w / 2, y + h - s / 2)], ctrl=True)
                self.t(x + w / 2, y + h + 48, sel, 12, color=CTRL)
            else:
                self.arrow([(x + w / 2, y - 34), (x + w / 2, y + s / 2)], ctrl=True)
                self.t(x + w / 2, y - 40, sel, 12, color=CTRL)

    def preg(self, x, y, h, label=None):
        """Pipeline register: narrow bar with a clock wedge."""
        self.rect(x - 5, y, 10, h, "#d9d9d9", INK, 1.2)
        self.o.append(f'<path d="M{x-5},{y+h-12} L{x},{y+h-6} L{x-5},{y+h}" fill="none" stroke="{INK}" stroke-width="1"/>')
        if label:
            self.t(x, y - 6, label, 11, color="#444")

    def circle_op(self, cx, cy, sym, r=14):
        self.o.append(f'<circle cx="{cx}" cy="{cy}" r="{r}" fill="white" stroke="{INK}" stroke-width="1.4"/>')
        self.t(cx, cy + 6, sym, 18, bold=True)

    # ---------------------------------------------------------------- wires
    def line(self, pts, color=INK, sw=1.4, dash=None):
        d = "M" + " L".join(f"{a},{b}" for a, b in pts)
        da = f' stroke-dasharray="{dash}"' if dash else ""
        self.o.append(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{sw}"{da}/>')

    def dot(self, x, y, r=3.5):
        self.o.append(f'<circle cx="{x}" cy="{y}" r="{r}" fill="{INK}"/>')

    def arrow(self, pts, both=False, ctrl=False, sw=None, head=True):
        color = CTRL if ctrl else INK
        m = "ahc" if ctrl else "ah"
        sw = sw or (1.2 if ctrl else 1.6)
        d = "M" + " L".join(f"{a},{b}" for a, b in pts)
        dash = ' stroke-dasharray="5,4"' if ctrl else ""
        end = f' marker-end="url(#{m})"' if head else ""
        start = f' marker-start="url(#{m})"' if both else ""
        self.o.append(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{sw}"{dash}{end}{start}/>')

    def bus(self, pts, width=None, seg=0, frac=0.5, side=1, label=None, both=False, sw=1.8,
            head=True, lsize=12, loff=None):
        """Data bus with a width slash on segment `seg` at `frac` of its length.

        The width number sits on the `side` (+1 / -1) of the line; `label`
        (bus name) is printed on the opposite side when given.
        """
        self.arrow(pts, both=both, sw=sw, head=head)
        if width is None and label is None:
            return
        (x0, y0), (x1, y1) = pts[seg], pts[seg + 1]
        px, py = x0 + (x1 - x0) * frac, y0 + (y1 - y0) * frac
        horiz = abs(y1 - y0) < abs(x1 - x0)
        if width is not None:
            self.line([(px - 6, py + 7), (px + 6, py - 7)], sw=1.4)
        off = loff or 10
        if horiz:
            if width is not None:
                self.t(px, py - off if side > 0 else py + off + lsize - 2, str(width), lsize, bold=True)
            if label:
                self.t(px, py + off + lsize - 2 if side > 0 else py - off, label, lsize - 1, color="#333")
        else:
            if width is not None:
                self.t(px + (off if side > 0 else -off), py + 4, str(width), lsize, bold=True,
                       anchor="start" if side > 0 else "end")
            if label:
                self.t(px + (-off if side > 0 else off), py + 4, label, lsize - 1, color="#333",
                       anchor="end" if side > 0 else "start")

    def legend(self, x, y, items):
        """items: list of (kind, text); kind in bus, ctrl, removed, pqc, mem, mux, reg."""
        for i, (k, s) in enumerate(items):
            yy = y + i * 24
            if k == "bus":
                self.bus([(x, yy), (x + 46, yy)], "n", frac=0.45, lsize=10, loff=6)
            elif k == "ctrl":
                self.arrow([(x, yy), (x + 46, yy)], ctrl=True)
            elif k == "removed":
                self.rect(x + 4, yy - 9, 38, 18, F_RM, "#9a9a9a", 1.2, "4,3")
            elif k == "pqc":
                self.rect(x + 4, yy - 9, 38, 18, F_PQC)
            elif k == "mem":
                self.rect(x + 4, yy - 9, 38, 18, F_MEM)
                self.line([(x + 4, yy - 3), (x + 42, yy - 3)], sw=0.6)
                self.line([(x + 4, yy + 3), (x + 42, yy + 3)], sw=0.6)
            elif k == "reg":
                self.preg(x + 23, yy - 10, 20)
            self.t(x + 58, yy + 5, s, 13, anchor="start")

    # ---------------------------------------------------------------- annotation
    def badge(self, x, y, n, r=12):
        """Black numbered circle that marks a step of the data flow."""
        self.o.append(f'<circle cx="{x}" cy="{y}" r="{r}" fill="{INK}"/>')
        self.t(x, y + 5, str(n), 14, bold=True, color="white")

    def phase(self, x0, x1, y, n, text, h=32, drop=0):
        """Phase band above a region of a datapath: numbered badge plus a short description.

        drop > 0 adds a short dashed pointer from the band down into its region."""
        if drop:
            self.arrow([((x0 + x1) / 2, y + h), ((x0 + x1) / 2, y + h + drop)], ctrl=True)
        self.rect(x0, y, x1 - x0, h, "#f4f4f4", "#9a9a9a", 1.0, rx=6)
        self.badge(x0 + 20, y + h / 2, n)
        self.t(x0 + 40, y + h / 2 + 5, text, 14, anchor="start")

    def colour_key(self, x, y, items=None, cols=1, dx=230, dy=24, title="Function groups"):
        """Colour key of the function groups (fill colour -> meaning)."""
        items = items or [(F_HASH, "Hashing (Keccak)"), (F_SAMP, "Sampling"), (F_NTT, "Polynomial arithmetic"),
                          (F_CODEC, "Encode / compress"), (F_FO, "FO helpers"), (F_PQC, "Element-wise / PQC unit")]
        if title:
            self.t(x, y, title, 13, anchor="start", bold=True)
            y += 14
        for i, (c, s) in enumerate(items):
            xx, yy = x + (i % cols) * dx, y + (i // cols) * dy
            self.rect(xx, yy, 30, 16, c, INK, 1.0)
            self.t(xx + 38, yy + 13, s, 12.5, anchor="start")

    def shift(self, dy):
        """Move everything drawn after this call down by dy (room for phase bands on top)."""
        self.o.append(f'<g transform="translate(0,{dy})">')
        self.groups = getattr(self, "groups", 0) + 1

    def save(self, name):
        self.o.append("</g>" * getattr(self, "groups", 0))
        self.o.append("</svg>")
        with open(os.path.join(HERE, name), "w") as f:
            f.write("\n".join(self.o))


# ==================================================================== Fig. 1
def fig1():
    f = Fig(1500, 1060)
    # CVA6
    f.group(40, 80, 250, 330, "CVA6 (RV64IMAC)", fill=F_CPU, dash=None)
    for i, (n, s) in enumerate([("Frontend", "PC gen, I$ 16 KiB"), ("Decode", "RVC expand"),
                                ("Issue", "scoreboard"), ("ALU · MUL · BR", "integer units"),
                                ("LSU", "D$ 32 KiB")]):
        f.blk(60, 112 + i * 58, 210, 46, n, s, size=14, ssize=11)
    f.t(165, 400, "FPU removed", 11, italic=True, color="#8a8a8a")

    # Ara
    f.group(430, 60, 1040, 590, "Ara vector processor   (RVV 1.0, 2 lanes, VLEN = 16384 b, ELEN = 64 b)")
    f.blk(470, 100, 200, 74, "Dispatcher", ["RVV + VPQC decode", "vl, vtype CSRs"])
    f.blk(470, 250, 200, 74, "Main sequencer", ["hazard tracking,", "instruction issue"])
    f.group(470, 410, 200, 200, "VLSU", anchor="middle", dash=None, fill="#fafafa")
    f.blk(485, 440, 170, 44, "Address gen.", size=13)
    f.blk(485, 494, 170, 44, "Load unit", size=13)
    f.blk(485, 548, 170, 44, "Store unit", size=13)
    f.removed(1250, 130, 190, 60, "Slide unit")
    f.removed(1250, 210, 190, 60, "Mask unit")

    for li, oy in ((0, 95), (1, 370)):
        ox = 750
        f.group(ox, oy, 470, 255, f"Lane {li}", fill="#fbfbfb")
        f.blk(ox + 15, oy + 35, 130, 54, "Lane seq.", size=13)
        f.mem(ox + 15, oy + 115, 130, 125, "VRF", ["32 KiB"], rows=5)
        f.rect(ox + 245, oy + 35, 210, 120, F_PQC)
        f.t(ox + 350, oy + 54, "PQC unit (Fig. 3)", 14, bold=True)
        for j, (n, fl) in enumerate([("Keccak×6", F_HASH), ("NTT/INTT", F_NTT), ("BaseMul", F_NTT),
                                     ("Samplers", F_SAMP), ("Codec", F_CODEC), ("FO", F_FO)]):
            f.blk(ox + 253 + (j % 3) * 66, oy + 64 + (j // 3) * 44, 62, 38, n, fill=fl, size=10.5)
        f.removed(ox + 245, oy + 180, 100, 60, "ALU", size=12)
        f.removed(ox + 355, oy + 180, 100, 60, "MUL/FPU", size=12)
        f.arrow([(ox + 145, oy + 62), (ox + 245, oy + 62)], ctrl=True)
        f.arrow([(ox + 80, oy + 89), (ox + 80, oy + 115)], ctrl=True)
        f.bus([(ox + 145, oy + 128), (ox + 245, oy + 128)], "2×64", frac=0.45)
        f.bus([(ox + 245, oy + 146), (ox + 145, oy + 146)], 64, frac=0.55, side=-1)

    # CVA6 <-> dispatcher (CV-X style accelerator port)
    f.bus([(290, 125), (470, 125)], 160, frac=0.5, side=-1, lsize=11)
    f.t(380, 112, "insn 32 + rs1 64 + rs2 64", 11)
    f.bus([(470, 165), (290, 165)], 64, frac=0.5, side=-1, lsize=11)
    f.t(380, 196, "result", 11)
    # dispatcher -> sequencer
    f.arrow([(570, 174), (570, 250)], ctrl=True)
    f.t(580, 216, "ara_req", 12, anchor="start", color=CTRL)
    # sequencer -> lanes (pe_req)
    f.line([(670, 287), (712, 287)], color=CTRL, sw=1.2, dash="5,4")
    f.line([(712, 157), (712, 432)], color=CTRL, sw=1.2, dash="5,4")
    f.arrow([(712, 157), (765, 157)], ctrl=True)
    f.arrow([(712, 432), (765, 432)], ctrl=True)
    f.t(704, 380, "pe_req / done", 12, color=CTRL, rotate=-90)
    # sequencer <-> VLSU
    f.arrow([(570, 324), (570, 410)], ctrl=True, both=True)
    # VLSU <-> lanes: 64 b per lane
    f.line([(670, 516), (732, 516)], sw=1.8)
    f.line([(732, 272), (732, 548)], sw=1.8)
    f.bus([(732, 272), (765, 272)], both=False)
    f.bus([(732, 548), (765, 548)])
    f.dot(732, 516)
    f.line([(726, 400), (738, 386)], sw=1.4)
    f.t(744, 330, "ld/st 64 per lane", 12, rotate=-90, bold=True)

    # memory system
    f.rect(40, 720, 1000, 44, "#eeeeee")
    f.t(540, 748, "AXI4 crossbar", 15, bold=True)
    f.bus([(165, 410), (165, 720)], 64, frac=0.5, both=True, label="AXI4")
    f.bus([(570, 610), (570, 720)], 64, frac=0.5, both=True, label="AXI4")
    f.mem(110, 820, 280, 100, "L2 SRAM", ["32 K × 64 b = 256 KiB"], rows=3)
    f.bus([(250, 764), (250, 820)], 64, frac=0.5, both=True)
    f.blk(470, 820, 200, 100, "UART", ["APB"])
    f.bus([(570, 764), (570, 820)], 32, frac=0.5, both=True)
    f.blk(750, 820, 220, 100, "Control regs", ["exit code, counters"])
    f.bus([(860, 764), (860, 820)], 32, frac=0.5, both=True)

    # numbered steps: how one VPQC instruction travels through the system
    for n, (x, y) in enumerate([(195, 640), (304, 100), (590, 685), (545, 216), (980, 118), (452, 572), (320, 196)], 1):
        f.badge(x, y, n)
    f.rect(1070, 680, 420, 236, "#fafafa", INK, 1.2, rx=6)
    f.t(1085, 704, "How one ML-KEM step executes", 15, anchor="start", bold=True)
    steps = ["CVA6 fetches the ML-KEM program from L2",
             "CVA6 sends each vector / VPQC instruction to Ara",
             "vle64.v: VLSU loads the operands L2 → VRF",
             "Sequencer issues the instruction to both lanes",
             "PQC unit: gather → compute → scatter (Fig. 3)",
             "vse64.v: VLSU stores the result VRF → L2",
             "Ara reports completion, CVA6 issues the next"]
    for i, s_ in enumerate(steps):
        f.badge(1097, 732 + i * 26, i + 1, r=10)
        f.t(1116, 737 + i * 26, s_, 13, anchor="start")
    f.legend(70, 970, [("bus", "data bus, width in bits"), ("ctrl", "control")])
    f.legend(400, 970, [("pqc", "added PQC hardware"), ("mem", "memory / register file")])
    f.legend(730, 970, [("removed", "removed in PQC-only build")])
    f.caption("Fig. 1.  System architecture: CVA6 host core and Ara with one PQC unit per lane; steps 1–7 follow one instruction.")
    f.save("fig1_system.svg")


# ==================================================================== Fig. 2
def fig2():
    f = Fig(1520, 700)
    f.group(40, 50, 1240, 570, "Lane i  (i = 0, 1)", fill="#fcfcfc")
    f.arrow([(0, 132), (70, 132)], ctrl=True)
    f.t(4, 122, "pe_req", 12, anchor="start", color=CTRL)
    f.blk(70, 100, 200, 70, "Lane sequencer")
    f.blk(370, 100, 300, 70, "Operand requester", ["VRF bank arbitration"])
    f.arrow([(270, 135), (370, 135)], ctrl=True)
    f.banks(370, 240, 300, 200, 8, "Vector register file", ["8 banks × 512 × 64 b = 32 KiB"])
    f.arrow([(520, 170), (520, 240)], ctrl=True)
    f.t(530, 212, "addr, req", 12, anchor="start", color=CTRL)
    f.blk(440, 490, 160, 56, "Write arbiter", size=14)
    f.bus([(520, 490), (520, 440)], 64, frac=0.5, label="wdata")

    # operand queues
    for n, y in (("StA queue", 150), ("PqcA queue", 245), ("PqcB queue", 315)):
        f.rect(770, y, 140, 44, F_BLOCK)
        for k in range(1, 5):
            f.line([(910 - k * 18, y), (910 - k * 18, y + 44)], sw=0.7, color="#888")
        f.t(800, y + 27, n.split()[0], 13, bold=True, anchor="start")
    f.line([(670, 300), (730, 300)], sw=1.8)
    f.line([(730, 172), (730, 337)], sw=1.8)
    f.dot(730, 300)
    for y in (172, 267, 337):
        f.bus([(730, y), (770, y)])
    f.bus([(670, 300), (730, 300)], 64, frac=0.45, head=False)

    # PQC unit
    f.blk(1010, 220, 240, 150, "PQC unit", ["vfu_pqc", "(Fig. 3)"], fill=F_PQC, size=17)
    f.bus([(910, 267), (1010, 267)], 64, frac=0.5, label="operand A")
    f.bus([(910, 337), (1010, 337)], 64, frac=0.5, label="operand B")
    f.bus([(1130, 370), (1130, 518), (600, 518)], "64 + 8 + addr", seg=1, frac=0.5,
          label="result: wdata, byte-enable, VRF address")
    f.removed(1010, 400, 105, 56, "ALU", 12)
    f.removed(1145, 400, 105, 56, "MUL/FPU", 12)
    # control to PQC unit
    f.line([(170, 100), (170, 75), (1180, 75)], color=CTRL, sw=1.2, dash="5,4")
    f.arrow([(1180, 75), (1180, 220)], ctrl=True)
    f.t(700, 69, "vfu_operation: op 8 b, vd 5 b, vl, id   /   done", 12, color=CTRL)

    # VLSU outside the lane
    f.blk(1320, 120, 170, 110, "VLSU", ["(shared by", "both lanes)"])
    f.bus([(910, 172), (1320, 172)], 64, frac=0.25, label="store data")
    f.bus([(1405, 230), (1405, 580), (560, 580), (560, 546)], 64, seg=1, frac=0.4, label="load data")
    f.legend(1320, 300, [("bus", "data bus, bits"), ("ctrl", "control"),
                         ("pqc", "PQC hardware"), ("removed", "removed")])
    f.caption("Fig. 2.  One Ara lane in the PQC-only build: register file, operand queues and the PQC functional unit.")
    f.save("fig2_lane.svg")


# ==================================================================== Fig. 3
HASH = [("SHA3-512", "G(d ‖ k)", "264 → 512"), ("SHA3-512", "G(m ‖ h)", "512 → 512"),
        ("SHA3-256", "H(pk)", "9,472 → 256"), ("SHAKE128", "XOF(ρ, i, j)", "272 → 6,720"),
        ("SHAKE256", "PRF(σ, n)", "264 → 1,024"), ("SHAKE256", "J(z ‖ c)", "8,960 → 256")]
CODEC = [("ToBytes", "12,288 → 9,216"), ("FromBytes", "9,216 → 12,288"),
         ("Compress du", "12,288 → 7,680"), ("Decompress du", "7,680 → 12,288"),
         ("Compress dv", "4,096 → 1,024"), ("Decompress dv", "1,024 → 4,096"),
         ("FromMsg", "256 → 4,096"), ("ToMsg", "4,096 → 256")]


def fig3():
    f = Fig(1780, 1285)
    # the three phases of every buffered VPQC instruction, over the part of the datapath they use
    f.phase(20, 470, 8, 1, "Gather: PqcA / PqcB words → bufA / bufB", drop=52)
    f.phase(490, 1230, 8, 2, "Launch one start pulse, compute in the block selected by op (n_in → n_out words)", drop=52)
    f.phase(1250, 1760, 8, 3, "Scatter: result → outbuf → VRF, 1 word / cycle", drop=52)
    f.shift(55)
    f.group(20, 40, 1740, 1130, "PQC unit (vfu_pqc)", fill="#fffdfb")
    # inputs
    f.bus([(0, 250), (230, 250)], 64, frac=0.55, label="PqcA")
    f.bus([(0, 520), (230, 520)], 64, frac=0.55, label="PqcB")
    f.mem(230, 140, 140, 230, "bufA", ["192 × 64 b"], rows=10)
    f.mem(230, 410, 140, 230, "bufB", ["192 × 64 b"], rows=10)
    f.t(300, 395, "write word elem_cnt", 11, color=CTRL)
    # distribution buses
    f.line([(370, 250), (420, 250)], sw=3)
    f.line([(420, 100), (420, 1000)], sw=3)
    f.line([(370, 520), (445, 520)], sw=3)
    f.line([(445, 100), (445, 1000)], sw=3)
    f.dot(420, 250, 4.5)
    f.dot(445, 520, 4.5)
    f.line([(412, 185), (428, 167)], sw=1.4)
    f.t(406, 172, "12,288", 12, bold=True, anchor="end")
    f.line([(437, 600), (453, 582)], sw=1.4)
    f.t(458, 592, "12,288", 12, bold=True, anchor="start")
    f.t(402, 1020, "A", 13, bold=True)
    f.t(452, 1020, "B", 13, bold=True)

    X0, W = 500, 690

    def cluster(y, h, name, fill):
        f.group(X0, y, W, h, name, size=14)
        f.arrow([(445, y + h / 2), (X0, y + h / 2)], sw=2.4)
        f.bus([(X0 + W, y + h / 2), (1250, y + h / 2)], sw=2.4)
        return fill

    # hashing
    fill = cluster(85, 265, "Hashing: 6 Keccak sponges, each with its own Keccak-f[1600] core (Fig. 4)", F_HASH)
    for i, (a, b, c) in enumerate(HASH):
        bx, by = X0 + 15 + (i % 3) * 225, 118 + (i // 3) * 112
        f.blk(bx, by, 210, 98, a, [b, c + " b"], fill=fill, size=15, ssize=12)
    # sampling
    fill = cluster(370, 125, "Sampling", F_SAMP)
    f.blk(X0 + 15, 400, 325, 80, "Rejection sampler", ["6,720 → 4,096 + 9 b", "8 candidates / cycle"], fill=fill, ssize=12)
    f.blk(X0 + 350, 400, 325, 80, "CBD (η = 2)", ["1,024 → 4,096 b", "256 coefficients in 1 cycle"], fill=fill, ssize=12)
    # polynomial arithmetic
    fill = cluster(515, 125, "Polynomial arithmetic (q = 3329)", F_NTT)
    f.blk(X0 + 15, 545, 210, 80, "NTT", ["4,096 → 4,096 b", "16 butterflies (Fig. 5)"], fill=fill, ssize=12)
    f.blk(X0 + 240, 545, 210, 80, "Inverse NTT", ["4,096 → 4,096 b", "16 butterflies + scale"], fill=fill, ssize=12)
    f.blk(X0 + 465, 545, 210, 80, "BaseMul-Acc", ["2 × 12,288 → 4,096 b", "(Fig. 6)"], fill=fill, ssize=12)
    # codec
    fill = cluster(660, 225, "Encoding and compression", F_CODEC)
    for i, (a, c) in enumerate(CODEC):
        bx, by = X0 + 15 + (i % 4) * 167, 690 + (i // 4) * 96
        f.blk(bx, by, 158, 84, a, [c + " b"], fill=fill, size=14, ssize=12)
    # FO helpers
    fill = cluster(905, 110, "Fujisaki–Okamoto helpers", F_FO)
    f.blk(X0 + 15, 935, 325, 66, "Ciphertext compare", ["2 × 8,704 → 1 b (constant time)"], fill=fill, ssize=12)
    f.blk(X0 + 350, 935, 325, 66, "Conditional move", ["257 + 256 → 256 b"], fill=fill, ssize=12)

    # elementwise / streaming path
    f.line([(150, 250), (150, 1095), (X0, 1095)], sw=1.8)
    f.dot(150, 250)
    f.line([(180, 520), (180, 1125), (X0, 1125)], sw=1.8)
    f.dot(180, 520)
    f.line([(142, 700), (158, 682)], sw=1.4)
    f.t(162, 700, "64", 12, bold=True, anchor="start")
    f.line([(172, 760), (188, 742)], sw=1.4)
    f.t(192, 760, "64", 12, bold=True, anchor="start")
    f.blk(X0, 1065, W, 90, "Element-wise / streaming datapath  (1 word per cycle, no buffering)",
          ["4 × 16-bit lanes:  Montgomery multiply,  Barrett reduce,  ×2³² mod q,  add,  subtract",
           "ops: MONTMUL, BARRETT, REDUCE, TOMONT, PADD, PSUB"], fill=F_PQC, size=14, ssize=12)

    # result mux and output side
    f.mux(1250, 95, 56, 935, "Result MUX  (one input per block, selected by op)", sel="op", size=13)
    f.bus([(1306, 560), (1370, 560)], "12,288", frac=0.5)
    f.mem(1370, 445, 140, 230, "outbuf", ["192 × 64 b"], rows=10)
    f.bus([(1510, 560), (1550, 560)])
    f.mux(1550, 500, 40, 120, "192:1", sel="elem_cnt", size=11)
    f.bus([(1590, 560), (1650, 560)], 64, frac=0.5)
    f.mux(1650, 470, 40, 200, "2:1", size=11)
    f.line([(1190, 1110), (1670, 1110), (1670, 640)], sw=1.8)
    f.arrow([(1670, 680), (1670, 640)], sw=1.8, head=True)
    f.line([(1662, 900), (1678, 882)], sw=1.4)
    f.t(1684, 897, "64", 12, bold=True, anchor="start")
    f.bus([(1690, 570), (1780, 570)], 64, frac=0.35, label="to VRF")

    # control
    f.blk(1370, 110, 360, 210, "Control FSM (Fig. 7)",
          ["op, vd, id latched at issue", "n_in / n_out word table (per op)",
           "elem_cnt: 8 b word counter", "start: one pulse to the selected block",
           "done: from the selected block", "vinsn_done → lane sequencer"], fill="#f7f7f7", size=15, ssize=12)
    f.arrow([(1370, 215), (1290, 215), (1290, 150)], ctrl=True, head=False)
    f.t(1330, 207, "start / done", 11, color=CTRL)

    f.colour_key(222, 690, dy=26)
    f.caption("Fig. 3.  PQC unit datapath and its three phases (top). Numbers in the blocks are input → output widths in bits.", y=1205)
    f.save("fig3_pqc_unit.svg")


# ==================================================================== Fig. 4
def fig4():
    f = Fig(1500, 960)
    f.t(60, 50, "(a) Sponge wrapper (one instance per hash call site)", 15, anchor="start", bold=True)
    f.mem(40, 90, 150, 200, "in_bytes", ["8 · IN_LEN b"], rows=6)
    f.bus([(190, 190), (250, 190)], "8·IN_LEN", frac=0.5)
    f.mux(250, 120, 50, 140, "block", sel="blk_cnt", size=11)
    f.bus([(300, 190), (370, 190)], "r", frac=0.5)
    f.blk(370, 150, 150, 80, "Pad", ["PAD_BYTE, 0x80", "(last block only)"], ssize=11)
    f.bus([(520, 190), (586, 190)], "r", frac=0.5)
    f.circle_op(600, 190, "⊕")
    f.bus([(614, 190), (700, 190)], 1600, frac=0.5)
    # state register of the sponge
    f.mem(700, 110, 150, 160, "state", ["1600 b"], rows=5)
    f.line([(775, 270), (775, 310), (600, 310), (600, 204)], sw=1.8)
    f.arrow([(600, 240), (600, 205)], sw=1.8)
    f.t(688, 304, "state[r−1:0]", 12)
    f.bus([(850, 190), (930, 190)], 1600, frac=0.5, label="perm_start")
    f.blk(930, 140, 200, 100, "Keccak-f[1600]", ["24 rounds, 1 / cycle", "(b) below"], fill=F_HASH)
    f.bus([(1030, 140), (1030, 95), (775, 95), (775, 110)], 1600, seg=1, frac=0.5)
    f.bus([(1130, 190), (1220, 190)], "r", frac=0.5, label="squeeze")
    f.mem(1220, 110, 230, 160, "out_bytes", ["8 · OUT_LEN b", "written one rate block at a time"], rows=4, ssize=11)
    f.t(735, 360, "Absorb: XOR each r-bit block into the state, permute.  Squeeze: copy r bits out, permute again if more output is needed.",
        13, italic=True)

    # (b) Keccak-f round datapath
    f.t(60, 420, "(b) Keccak-f[1600] core  (PQC_KECCAK_R = 1: one round per clock)", 15, anchor="start", bold=True)
    f.bus([(20, 560), (90, 560)], 1600, frac=0.45, label="state_in")
    f.mux(90, 500, 46, 120, "2:1", sel="start", size=11)
    f.bus([(136, 560), (190, 560)])
    f.mem(190, 480, 140, 160, "st_q", ["1600 b"], rows=5)
    f.bus([(330, 560), (400, 560)], 1600, frac=0.5)
    steps = [("θ", "column parity"), ("ρ", "lane rotate"), ("π", "lane permute"), ("χ", "non-linear"), ("ι", "add RC")]
    for i, (g, s) in enumerate(steps):
        x = 400 + i * 165
        f.blk(x, 515, 120, 90, g, [s], fill=F_HASH, size=22, ssize=12)
        if i < 4:
            f.bus([(x + 120, 560), (x + 165, 560)])
    f.line([(1180, 560), (1240, 560), (1240, 680), (60, 680), (60, 590), (90, 590)], sw=1.8)
    f.arrow([(80, 590), (90, 590)], sw=1.8)
    f.line([(1232, 640), (1248, 622)], sw=1.4)
    f.t(1254, 636, "1600", 12, bold=True, anchor="start")
    f.t(650, 700, "round output back into st_q", 12, color="#444")
    f.bus([(1240, 560), (1330, 560)], 1600, frac=0.5, label="state_out")
    f.mem(1060, 760, 140, 80, "RC ROM", ["24 × 64 b"], rows=2)
    f.bus([(1130, 760), (1130, 605)], 64, frac=0.5)
    f.blk(820, 770, 170, 60, "Round counter", ["5 b, 0 … 23"], ssize=11)
    f.arrow([(990, 800), (1060, 800)], ctrl=True)
    f.t(1340, 620, "done after 24 cycles", 12, anchor="start", color=CTRL)

    # instance table
    tx, ty = 40, 760
    rows = [("Instance", "r (b)", "in (B)", "out (B)", "pad", "perm."),
            ("SHA3-512 G(d‖k)", "576", "33", "64", "0x06", "1"),
            ("SHA3-512 G(m‖h)", "576", "64", "64", "0x06", "1"),
            ("SHA3-256 H(pk)", "1088", "1184", "32", "0x06", "9"),
            ("SHAKE128 XOF", "1344", "34", "840", "0x1F", "5"),
            ("SHAKE256 PRF", "1088", "33", "128", "0x1F", "1"),
            ("SHAKE256 J", "1088", "1120", "32", "0x1F", "9")]
    cw = [190, 70, 70, 70, 60, 60]
    f.line([(tx, ty - 22), (tx + sum(cw), ty - 22)], sw=1.4)
    for r, row in enumerate(rows):
        x = tx
        for c, v in enumerate(row):
            f.t(x + (6 if c == 0 else cw[c] / 2), ty + r * 20 - 6, v, 12, anchor="start" if c == 0 else "middle",
                bold=(r == 0))
            x += cw[c]
        if r == 0:
            f.line([(tx, ty + 2), (tx + sum(cw), ty + 2)], sw=0.8)
    f.line([(tx, ty + len(rows) * 20 - 14), (tx + sum(cw), ty + len(rows) * 20 - 14)], sw=1.4)
    f.caption("Fig. 4.  (a) Keccak sponge used for SHA3-256/512 and SHAKE128/256; (b) the Keccak-f[1600] permutation core.", y=935)
    f.save("fig4_keccak.svg")


# ==================================================================== Fig. 5
def fig5():
    f = Fig(1500, 940)
    f.t(60, 50, "(a) NTT core (forward NTT; the inverse NTT core has the same structure)", 15, anchor="start", bold=True)
    f.bus([(0, 250), (60, 250)], 4096, frac=0.45, label="bufA")
    f.mem(60, 110, 170, 280, "Coefficients", ["256 × 16 b registers"], rows=12)
    f.bus([(230, 250), (290, 250)], 4096, frac=0.5)
    f.blk(290, 110, 160, 280, "Operand select", ["pick r[j], r[j+len]", "for 16 butterflies", "", "j = 2L·(b / L)", "    + (b mod L)"], ssize=12)
    f.bus([(450, 250), (520, 250)], "16×32", frac=0.5)
    # stacked butterflies
    for k in (2, 1, 0):
        f.rect(520 + k * 10, 120 + k * 10, 300, 240, F_NTT)
    f.blk(520, 120, 300, 240, "Butterfly × 16", ["Cooley–Tukey, 4-stage pipeline", "(b) below"], fill=F_NTT, size=17)
    f.bus([(850, 250), (920, 250)], "16×32", frac=0.5)
    f.blk(920, 110, 170, 280, "Write-back", ["per-coefficient", "write enable and", "source select", "(registered)"], ssize=12)
    f.line([(1005, 110), (1005, 80), (145, 80), (145, 110)], sw=1.8)
    f.arrow([(145, 95), (145, 110)], sw=1.8)
    f.line([(567, 88), (583, 72)], sw=1.4)
    f.t(575, 66, "4096", 12, bold=True)
    f.bus([(1090, 250), (1180, 250)], 4096, frac=0.5, label="coeffs_out")
    f.mem(520, 430, 170, 90, "Zeta ROM", ["128 × 16 b"], rows=2)
    f.bus([(605, 430), (605, 385)], "16×16", frac=0.5)
    f.blk(60, 430, 390, 90, "Layer / index control", ["layer l = 0 … 6,  len L = 128 >> l", "b = 0 … 127 (16 per cycle),  zeta k = 2^l + b / L"], ssize=12)
    f.arrow([(450, 475), (520, 475)], ctrl=True)
    f.arrow([(370, 430), (370, 390)], ctrl=True)
    f.blk(1230, 110, 245, 280, "Schedule", ["7 layers", "× (128 / 16 = 8 issue cycles", "+ 4 drain cycles)", "",
                                           "Inverse NTT: Gentleman–", "Sande butterflies, then", "scale by f = 1441", "(16 per cycle)"],
          fill="#f7f7f7", ssize=12)

    # (b) one butterfly
    f.t(60, 590, "(b) One butterfly:  t = fqmul(ζ, r[j+len]),   r[j] ← r[j] + t,   r[j+len] ← r[j] − t", 15, anchor="start", bold=True)
    y0 = 640
    f.t(40, y0 + 30, "r[j+len]", 13, anchor="start")
    f.t(40, y0 + 110, "ζ", 13, anchor="start")
    f.t(40, y0 + 200, "r[j]", 13, anchor="start")
    for x, lab in ((130, "S0"), (370, "S1"), (640, "S2"), (930, "S3")):
        f.preg(x, y0 + 10, 210, lab)
    f.bus([(100, y0 + 35), (125, y0 + 35)])
    f.bus([(100, y0 + 115), (125, y0 + 115)])
    f.bus([(100, y0 + 205), (125, y0 + 205)])
    f.blk(185, y0 + 40, 130, 70, "×", ["16 × 16 → 32"], fill=F_NTT, size=22, ssize=11)
    f.bus([(135, y0 + 35), (160, y0 + 35), (160, y0 + 60), (185, y0 + 60)], 16, seg=0, frac=0.5)
    f.bus([(135, y0 + 115), (160, y0 + 115), (160, y0 + 92), (185, y0 + 92)], 16, seg=0, frac=0.5, side=-1)
    f.bus([(315, y0 + 75), (365, y0 + 75)], 32, frac=0.5, label="p")
    f.blk(430, y0 + 40, 160, 70, "× QINV", ["t = p[15:0] · (−3327)"], fill=F_NTT, size=16, ssize=11)
    f.bus([(375, y0 + 75), (430, y0 + 75)])
    f.bus([(590, y0 + 75), (635, y0 + 75)], 16, frac=0.5, label="t")
    f.line([(375, y0 + 75), (400, y0 + 75), (400, y0 + 135), (630, y0 + 135)], sw=1.4)
    f.t(520, y0 + 129, "p (delayed)", 11, color="#444")
    f.blk(700, y0 + 40, 180, 90, "(p − t·q) >> 16", ["Montgomery result", "q = 3329"], fill=F_NTT, size=15, ssize=11)
    f.bus([(645, y0 + 75), (700, y0 + 75)])
    f.bus([(645, y0 + 135), (670, y0 + 135), (670, y0 + 110), (700, y0 + 110)])
    f.bus([(880, y0 + 85), (925, y0 + 85)], 16, frac=0.5, label="t")
    f.line([(135, y0 + 205), (925, y0 + 205)], sw=1.4)
    f.t(530, y0 + 199, "r[j] delayed 3 cycles", 11, color="#444")
    f.blk(990, y0 + 40, 110, 60, "+", fill=F_NTT, size=22)
    f.blk(990, y0 + 140, 110, 60, "−", fill=F_NTT, size=22)
    f.bus([(935, y0 + 85), (960, y0 + 85), (960, y0 + 60), (990, y0 + 60)])
    f.bus([(960, y0 + 85), (960, y0 + 160), (990, y0 + 160)])
    f.bus([(935, y0 + 205), (975, y0 + 205), (975, y0 + 85), (990, y0 + 85)], head=True)
    f.bus([(975, y0 + 185), (990, y0 + 185)])
    f.bus([(1100, y0 + 70), (1200, y0 + 70)], 16, frac=0.5, label="new r[j]")
    f.bus([(1100, y0 + 170), (1200, y0 + 170)], 16, frac=0.5, label="new r[j+len]")
    f.t(1220, y0 + 75, "to write-back", 12, anchor="start")
    f.t(1220, y0 + 175, "to write-back", 12, anchor="start")
    f.caption("Fig. 5.  (a) NTT core with 16 butterflies per cycle; (b) the pipelined Cooley–Tukey butterfly with Montgomery reduction.", y=915)
    f.save("fig5_ntt.svg")


# ==================================================================== Fig. 6
def fig6():
    f = Fig(1500, 900)
    f.t(60, 50, "(a) Base multiply-accumulate:  r = Barrett( Σ a_k ∘ b_k , k = 0, 1, 2 ),  one group of 4 coefficients per cycle", 15,
        anchor="start", bold=True)
    for k in range(3):
        y = 90 + k * 140
        f.mem(40, y, 120, 56, f"a{k}", ["bufA"], rows=1, size=14, ssize=11, label_h=42)
        f.mem(40, y + 64, 120, 56, f"b{k}", ["bufB"], rows=1, size=14, ssize=11, label_h=42)
        f.mux(200, y, 36, 56, "", size=10)
        f.mux(200, y + 64, 36, 56, "", size=10)
        f.bus([(160, y + 28), (200, y + 28)], 4096, frac=0.5, lsize=10)
        f.bus([(160, y + 92), (200, y + 92)], 4096, frac=0.5, lsize=10, side=-1)
        f.bus([(236, y + 28), (330, y + 28)], 64, frac=0.5)
        f.bus([(236, y + 92), (330, y + 92)], 64, frac=0.5, side=-1)
        f.blk(330, y + 5, 200, 110, f"BaseMul group {k}", ["10 × fqmul", "latency 7", "(b) below"], fill=F_NTT, size=15, ssize=12)
        f.bus([(530, y + 60), (640, y + 60)], 64, frac=0.5, label="4 × 16")
    f.t(218, 520, "group g (0 … 63) selects", 12, color=CTRL)
    f.t(218, 536, "coefficients 4g … 4g+3", 12, color=CTRL)
    f.mem(330, 560, 200, 70, "Zeta ROM", ["zetas[64 + g], 16 b"], rows=1, size=14, ssize=11, label_h=48)
    f.line([(560, 595), (560, 95)], color=CTRL, sw=1.2, dash="5,4")
    f.line([(530, 595), (560, 595)], color=CTRL, sw=1.2, dash="5,4")
    for k in range(3):
        f.arrow([(560, 95 + k * 140), (530, 95 + k * 140)], ctrl=True)
    f.t(572, 330, "ζ, −ζ", 12, color=CTRL, anchor="start")
    # adders and Barrett
    f.line([(640, 150), (640, 430)], sw=1.8)
    f.blk(640, 230, 150, 120, "Σ", ["4 × 3-input", "adders (16 b)"], fill=F_NTT, size=24, ssize=12)
    f.bus([(790, 290), (860, 290)], 64, frac=0.5)
    f.preg(870, 230, 120)
    f.blk(900, 230, 170, 120, "Barrett × 4", ["pipelined,", "3 cycles"], fill=F_NTT, size=16, ssize=12)
    f.bus([(1070, 290), (1140, 290)], 64, frac=0.5, label="r[4g … 4g+3]")
    f.mem(1140, 170, 150, 240, "r", ["256 × 16 b"], rows=8)
    f.bus([(1290, 290), (1400, 290)], 4096, frac=0.5, label="to result MUX")
    f.t(1000, 470, "64 groups → 64 issue cycles + 11 pipeline cycles;  30 multipliers and 4 Barrett reducers in total", 13, italic=True)

    # (b) basemul group detail
    f.t(60, 690, "(b) One BaseMul group (two Kyber basemul() calls, coefficients 4g … 4g+3)", 15, anchor="start", bold=True)
    items = [("a1·b1", "× ζ", "r0 = a1b1ζ + a0b0"), ("a0·b0", None, None), ("a0·b1", None, "r1 = a0b1 + a1b0"),
             ("a1·b0", None, None), ("a3·b3", "× (−ζ)", "r2 = a3b3(−ζ) + a2b2"), ("a2·b2", None, None),
             ("a2·b3", None, "r3 = a2b3 + a3b2"), ("a3·b2", None, None)]
    for i, (p, z, r) in enumerate(items):
        x = 60 + i * 172
        f.blk(x, 720, 150, 44, "fqmul " + p, size=13, fill=F_NTT)
        if z:
            f.blk(x, 784, 150, 36, "fqmul " + z, size=12, fill=F_NTT)
            f.arrow([(x + 75, 764), (x + 75, 784)])
        if r:
            f.t(x + 161, 850, r, 13, bold=True)
            f.line([(x + 75, 820 if z else 764), (x + 75, 835), (x + 247, 835), (x + 247, 764)], sw=1.2)
    f.caption("Fig. 6.  (a) Base multiply-accumulate unit for K = 3; (b) one BaseMul group with 10 pipelined Montgomery multipliers.", y=885)
    f.save("fig6_basemul.svg")


# ==================================================================== Fig. 7
def fig7():
    f = Fig(1500, 900)
    f.t(60, 50, "(a) Control FSM of the PQC unit", 15, anchor="start", bold=True)

    def st(x, y, name, w=150):
        f.o.append(f'<rect x="{x - w/2}" y="{y - 26}" width="{w}" height="52" rx="26" fill="{F_PQC}" stroke="{INK}" stroke-width="1.4"/>')
        f.t(x, y + 5, name, 14, bold=True)

    S = {"IDLE": (130, 200), "GATHER": (390, 120), "LAUNCH": (630, 120), "COMPUTE": (870, 120),
         "SCATTER": (1110, 120), "DONE": (1110, 290), "STREAM": (630, 290), "EW_RUN": (130, 380)}
    for n, (x, y) in S.items():
        st(x, y, n, 160 if n in ("COMPUTE", "SCATTER") else 140)

    def edge(pts, lab, lx, ly, anchor="middle"):
        f.arrow(pts)
        f.t(lx, ly, lab, 12, anchor=anchor, color="#333")

    edge([(200, 186), (320, 134)], "buffered op", 245, 140)
    edge([(460, 120), (560, 120)], "n_in words", 510, 108)
    edge([(700, 120), (790, 120)], "1 cycle", 745, 108)
    edge([(950, 120), (1030, 120)], "done[op]", 990, 108)
    edge([(1110, 146), (1110, 264)], "n_out words", 1120, 210, "start")
    edge([(200, 214), (560, 284)], "REDUCE, TOMONT, PADD, PSUB", 330, 270)
    edge([(700, 290), (1040, 290)], "64 words, 1 per cycle", 870, 280)
    f.arrow([(1110, 316), (1110, 470), (30, 470), (30, 200), (60, 200)])
    f.t(620, 462, "vinsn_done → IDLE", 12, color="#333")
    f.arrow([(100, 354), (100, 226)])
    f.arrow([(160, 226), (160, 354)])
    f.t(172, 300, "MONTMUL, BARRETT", 12, anchor="start", color="#333")
    f.t(88, 300, "1 word", 12, anchor="end", color="#333")
    f.t(1200, 180, "GATHER: word k of PqcA → bufA[64k +: 64]", 12, anchor="start", color="#333")
    f.t(1200, 200, "(and of PqcB → bufB when the op has 2 sources)", 12, anchor="start", color="#333")
    f.t(1200, 230, "LAUNCH: one-cycle start pulse to the block", 12, anchor="start", color="#333")
    f.t(1200, 260, "SCATTER: outbuf[64k +: 64] → VRF vd + k", 12, anchor="start", color="#333")

    # (b) data flow of one VPQC instruction
    f.t(60, 560, "(b) One VPQC instruction issued by the program  (example: VPQC_NTT, n_in = n_out = 64 words per lane)", 15,
        anchor="start", bold=True)
    flow = [("L2 memory", "128 words\n(lane-replicated)", F_MEM), ("VLSU", "vle64.v v8\n64 b / cycle", "#ffffff"),
            ("VRF v8 … v15", "64 words\nper lane", F_MEM), ("PQC unit", "gather 64 →\nNTT → scatter 64", F_PQC),
            ("VRF v24 … v31", "64 words\nper lane", F_MEM), ("VLSU", "vse64.v v24\n64 b / cycle", "#ffffff"),
            ("L2 memory", "128 words", F_MEM)]
    for i, (n, s, fill) in enumerate(flow):
        x = 40 + i * 205
        f.blk(x, 610, 165, 100, n, s.split("\n"), fill=fill, size=14, ssize=12)
        if i < len(flow) - 1:
            f.bus([(x + 165, 660), (x + 205, 660)], 64 if i in (0, 4, 5) else "64", frac=0.5)
    f.t(750, 760, "The instruction is  .insn r 0x2B, 0, funct7 = op, v24 (vd), v16 (vs1), v8 (vs2)  after  vsetvli vl = 2·n_in, e64, m8.",
        13)
    f.t(750, 784, "Each lane receives the whole object (word k is stored at memory words 2k and 2k+1), so both lanes produce the same result.",
        13)
    f.t(750, 808, "vse64.v starts only after the last result word is written (pqc_result_last), so it never reads stale data.", 13)
    f.caption("Fig. 7.  (a) PQC unit control FSM; (b) data movement of one VPQC instruction through the system.", y=875)
    f.save("fig7_control.svg")


# ==================================================================== Tables
ISA = [
    # funct7, mnemonic, function, n_in, n_out, class, cycles
    (0, "VPQC_MONTMUL", "4 × Montgomery multiply per word", "1 / word", "1 / word", "element-wise", "1 / word"),
    (1, "VPQC_BARRETT", "4 × Barrett reduce per word", "1 / word", "1 / word", "element-wise", "1 / word"),
    (2, "VPQC_KECCAKPERM", "Keccak-f[1600] permutation", "25", "25", "not built (FPGA)", "–"),
    (3, "VPQC_CBD2", "CBD η = 2 noise polynomial", "16", "64", "buffered", "87"),
    (4, "VPQC_POLYMUL", "full polynomial multiply", "64 + 64", "64", "not built (FPGA)", "–"),
    (5, "VPQC_SHA3_512_33", "G(d ‖ k)", "5", "8", "buffered", "51"),
    (6, "VPQC_SHA3_512_64", "G(m ‖ H(pk))", "8", "8", "buffered", "54"),
    (7, "VPQC_SHA3_256_PK", "H(pk)", "148", "4", "buffered", "422"),
    (8, "VPQC_SHAKE128_XOF", "XOF(ρ, i, j), 840 B", "5", "105", "buffered", "264"),
    (9, "VPQC_SHAKE256_PRF", "PRF(σ, n), 128 B", "5", "16", "buffered", "59"),
    (10, "VPQC_SHAKE256_RK", "J(z ‖ c)", "140", "4", "buffered", "414"),
    (11, "VPQC_NTT", "forward NTT", "64", "64", "buffered", "221"),
    (12, "VPQC_INVNTT", "inverse NTT, scale by f", "64", "64", "buffered", "241"),
    (13, "VPQC_REDUCE", "Barrett reduce polynomial", "64", "64", "streaming", "≈ 69"),
    (14, "VPQC_TOMONT", "× 2³² mod q", "64", "64", "streaming", "≈ 69"),
    (15, "VPQC_PADD", "a + b", "64 + 64", "64", "streaming", "≈ 69"),
    (16, "VPQC_PSUB", "a − b", "64 + 64", "64", "streaming", "≈ 69"),
    (17, "VPQC_BASEMUL_ACC", "Σ a_k ∘ b_k (K = 3)", "192 + 192", "64", "buffered", "341"),
    (18, "VPQC_REJ", "rejection sampling", "105", "65", "buffered", "218"),
    (19, "VPQC_TOBYTES", "polyvec → 1152 B", "192", "144", "buffered", "343"),
    (20, "VPQC_FROMBYTES", "1152 B → polyvec", "144", "192", "buffered", "343"),
    (21, "VPQC_PVCOMP", "compress du = 10", "192", "120", "buffered", "515"),
    (22, "VPQC_PVDECOMP", "decompress du = 10", "120", "192", "buffered", "515"),
    (23, "VPQC_PCOMP", "compress dv = 4", "64", "16", "buffered", "120"),
    (24, "VPQC_PDECOMP", "decompress dv = 4", "16", "64", "buffered", "216"),
    (25, "VPQC_FROMMSG", "32 B message → poly", "4", "64", "buffered", "75"),
    (26, "VPQC_TOMSG", "poly → 32 B message", "64", "4", "buffered", "108"),
    (27, "VPQC_CTVERIFY", "c = c′ (constant time)", "136 + 136", "1", "buffered", "147"),
    (28, "VPQC_CMOV", "ss = fail ? J : K′", "5 + 5", "4", "buffered", "19"),
]


def table(fname, title, head, rows, cw, aligns, note, h_extra=0):
    rh = 26
    w = sum(cw) + 80
    h = 110 + rh * (len(rows) + 1) + 70 + h_extra
    f = Fig(w, h)
    f.t(w / 2, 40, title, 17, family=SERIF)
    x0, y0 = 40, 70
    f.line([(x0, y0), (x0 + sum(cw), y0)], sw=1.6)
    for r, row in enumerate([head] + rows):
        x = x0
        y = y0 + (r + 1) * rh - 8
        for c, v in enumerate(row):
            a = aligns[c]
            tx = x + 8 if a == "start" else (x + cw[c] / 2 if a == "middle" else x + cw[c] - 8)
            f.t(tx, y, str(v), 13, anchor=a, bold=(r == 0),
                family="'DejaVu Sans Mono', Consolas, monospace" if (c == 1 and r > 0 and fname.startswith("table1")) else None)
            x += cw[c]
        if r == 0:
            f.line([(x0, y0 + rh + 1), (x0 + sum(cw), y0 + rh + 1)], sw=0.9)
    yb = y0 + (len(rows) + 1) * rh + 6
    f.line([(x0, yb), (x0 + sum(cw), yb)], sw=1.6)
    for i, n in enumerate(note):
        f.t(x0, yb + 24 + i * 20, n, 12.5, anchor="start", family=SERIF)
    f.save(fname)


def tables():
    table("table1_isa.svg", "TABLE I.  VPQC CUSTOM INSTRUCTIONS (opcode 0x2B, funct3 = 0, funct7 = op)",
          ("funct7", "Mnemonic", "Function", "n_in", "n_out", "Path", "Cycles"),
          [(str(a), b, c, d, e, g, h) for a, b, c, d, e, g, h in ISA],
          [70, 220, 280, 110, 80, 150, 90], ["middle", "start", "start", "middle", "middle", "start", "middle"],
          ["n_in / n_out: 64-bit words per lane read from vs2 (and vs1) and written to vd.  Cycles: measured latency of the whole",
           "instruction in the lane (gather + compute + scatter), default configuration.  Streaming ops: 64 words, one per cycle."])
    table("table2_ops.svg", "TABLE II.  ML-KEM-768 ON THE FULL SYSTEM (Verilator, NIST KAT vector 0, PQC-only build)",
          ("Operation", "VPQC instr.", "Cycles", "Inputs", "Outputs"),
          [("KeyGen", "58", "28,353", "d, z (2 × 32 B)", "pk 1,184 B, sk 2,400 B"),
           ("Encaps", "61", "28,308", "pk 1,184 B, m 32 B", "ct 1,088 B, ss 32 B"),
           ("Decaps", "77", "38,252", "sk 2,400 B, ct 1,088 B", "ss 32 B")],
          [150, 120, 110, 230, 230], ["start", "middle", "middle", "start", "start"],
          ["All 100 NIST KAT vectors pass on the full system (CVA6 + Ara, 2 lanes)."])
    table("table3_compare.svg", "TABLE III.  COMPARISON WITH PUBLISHED KYBER / ML-KEM DESIGNS",
          ("Design", "Technology, clock", "Level", "Cycles  KeyGen / Encaps / Decaps", "Time (µs)  KeyGen / Encaps / Decaps", "Area"),
          [("This work: CVA6 + Ara (2 lanes) + PQC unit", "FPGA UltraScale+, 38.9 MHz†", "768", "28,353 / 28,308 / 38,252",
            "728.6 / 727.5 / 983.0", "622k LUT, 413k FF, 576 DSP, 156 BRAM"),
           ("VPQC [Xin et al., TCAS-I 2020]", "28 nm ASIC, 300 MHz", "512", "18,556 / 45,886 / 79,989",
            "61.9 / 153.0 / 266.6", "942k GE + 37k GE core, 12 KB SRAM"),
           ("", "", "1024", "39,689 / 81,569 / 136,475", "132.3 / 271.9 / 454.9", ""),
           ("Xing & Li [TCHES 2021], dedicated", "FPGA Artix-7, ≈ 161 MHz", "768", "6,316 / 7,925 / 10,049",
            "39.2 / 49.1 / 62.3", "7,412 LUT, 4,644 FF, 2 DSP, 3 BRAM"),
           ("Bisheh-Niasar et al. [TCAS-I 2021], dedicated", "FPGA Artix-7, 115 MHz (level 1)", "768", "–",
            "Encaps + Decaps: 209", "level 1: 18k LUT, 5k FF, 6 DSP, 15 BRAM"),
           ("RISQrypt [ePrint 2026/312], unified ML-KEM/ML-DSA ‡", "FPGA/ASIC, masked", "768", "decaps ≈ 109,000 (masked)",
            "–", "–"),
           ("OpenTitan OTBN + Keccak [ePrint 2024/1192] ‡", "RISC-V SoC, ISA extension", "–", "up to 8.87× fewer than software",
            "–", "+11.4 % core area"),
           ("RISC-V GPGPU [arXiv 2609.22343] ‡", "FPGA ECP5 (projected)", "768", "≈ 17,344 (projected, ML-KEM total)",
            "–", "≈ 724 LC (estimate)"),
           ("Sapphire [as quoted by VPQC]", "40 nm ASIC, 72 MHz", "512", "74,519 / 131,698 / 142,309",
            "1,035 / 1,829 / 1,977", "106k GE, 40.25 KB SRAM"),
           ("", "", "1024", "148,547 / 223,469 / 240,977", "2,063 / 3,104 / 3,347", ""),
           ("Cortex-M4 software [as quoted by VPQC]", "MCU", "512", "468,578 / 594,543 / 552,657", "–", "–"),
           ("CVA6 + ML-KEM co-processor (this project)", "FPGA Artix-7, 65 MHz", "768", "5,013 / 4,548 / 7,984",
            "77.1 / 70.0 / 122.8", "23,069 LUT, 7,343 FF, 40 DSP, 9 BRAM"),
           ],
          [330, 230, 60, 270, 250, 300], ["start", "start", "middle", "middle", "middle", "start"],
          ["† Fmax of the whole routed system on UltraScale+ (xcu250): 10 ns constraint, worst slack −15.7 ns, so 1000 / 25.7 ns = 38.9 MHz. The critical path",
           "   (87 % wire delay) is in the polyvec base-multiply block of the PQC unit; a PQC unit alone reaches 64.9 MHz. Area is the routed whole-SoC result.",
           "‡ Taken from the paper abstracts; the result tables of these three were not available, so entries are partial and not checked against the tables.",
           "Bisheh-Niasar et al. report time as Encaps + Decaps (key generation offline); this work: 727.5 + 983.0 = 1,710 µs. Levels differ: VPQC and Sapphire report Kyber-512/1024 (round 2), Xing & Li Kyber round 3, this work FIPS 203 ML-KEM-768.",
           "Cycles of this work: Verilator simulation of the complete system, NIST KAT vector 0. ASIC and FPGA area are not comparable."], h_extra=30)



# ==================================================================== overview
def stack(f, x, y, w, h, name, n_label=None, depth=2, fill=F_BLOCK, size=15, sub=()):
    """Vectorised unit drawn as a stack of identical blocks (paper style)."""
    for k in range(depth, 0, -1):
        f.rect(x + 7 * k, y - 7 * k, w, h, fill)
    f.blk(x, y, w, h, name, sub, fill=fill, size=size)
    if n_label:
        f.t(x + w + 7 * depth + 4, y - 7 * depth + 12, n_label, 12, anchor="start", bold=True)


def fig_overview():
    f = Fig(1720, 840)
    # what happens inside the PQC unit for every VPQC instruction, left to right
    f.phase(470, 845, 4, 1, "Gather operand words into bufA / bufB", drop=40)
    f.phase(865, 1320, 4, 2, "Compute in the block selected by op", drop=40)
    f.phase(1340, 1700, 4, 3, "Scatter outbuf to the VRF, 64 b / cycle", drop=40)
    f.shift(40)
    # ---- left: the whole system, small
    f.rect(20, 140, 400, 500, "white", INK, 1.4, rx=26)
    f.blk(40, 175, 120, 90, "CVA6", ["RV64 core"], size=17)
    f.blk(40, 500, 120, 100, "L2 SRAM", ["256 KiB"], size=16)
    f.rect(230, 165, 150, 450, F_CPU, INK, 1.4)
    f.t(305, 188, "Ara", 17, bold=True)
    f.blk(245, 200, 120, 48, "Dispatch / Seq.", size=12)
    f.blk(245, 258, 120, 48, "VLSU", size=13)
    for k, y in enumerate((325, 470)):
        f.rect(245, y, 120, 130, "white", INK, 1.2)
        f.t(305, y + 18, f"Lane {k}", 13, bold=True)
        f.blk(255, y + 28, 100, 36, "VRF", size=12)
        f.blk(255, y + 74, 100, 44, "PQC unit", size=13, fill=F_PQC)
    # thick interface arrows (grey, double)
    def thick(x0, y0, x1, y1):
        f.o.append(f'<path d="M{x0},{y0} L{x1},{y1}" stroke="#bbbbbb" stroke-width="9" fill="none" '
                   f'marker-end="url(#aht)" marker-start="url(#aht)"/>')
    thick(170, 200, 220, 200)
    f.t(195, 186, "insn", 11, bold=True)
    thick(170, 240, 220, 240)
    f.t(195, 262, "result", 11, bold=True)
    thick(100, 278, 100, 487)
    f.t(110, 380, "AXI 64", 12, anchor="start", bold=True)
    thick(170, 550, 220, 550)
    f.t(195, 536, "AXI 64", 11, bold=True)
    # zoom lines from lane 0's PQC unit to the detailed view
    f.line([(355, 399), (470, 40)], color="#555", sw=1.1, dash="6,4")
    f.line([(355, 443), (470, 760)], color="#555", sw=1.1, dash="6,4")

    # ---- right: the PQC unit, detailed
    X, Y, W, H = 470, 40, 1230, 720
    f.rect(X, Y, W, H, "white", INK, 1.6, rx=40)
    f.t(1560, 78, "PQC unit (one per lane)", 18, bold=True)
    # ports on the left
    f.bus([(X - 25, 150), (530, 150)], 64, frac=0.3, label="PqcA")
    f.bus([(X - 25, 230), (530, 230)], 64, frac=0.3, label="PqcB")
    f.bus([(530, 330), (X - 25, 330)], 64, frac=0.7, label="wdata")
    f.t(X + 2, 368, "+ be 8, addr", 11, anchor="start")
    f.blk(530, 110, 100, 470, "Gather /\nScatter", size=15)
    f.o[-2:] = f.o[-2:]  # keep
    # gather/scatter name on two lines
    f.o.pop()
    f.t(580, 340, "Gather /", 15, bold=True)
    f.t(580, 360, "Scatter", 15, bold=True)
    f.mem(680, 105, 130, 72, "bufA", ["192 × 64 b"], rows=2, size=14, ssize=11)
    f.mem(680, 195, 130, 72, "bufB", ["192 × 64 b"], rows=2, size=14, ssize=11)
    f.bus([(630, 141), (680, 141)], 64, frac=0.5)
    f.bus([(630, 231), (680, 231)], 64, frac=0.5)
    f.line([(810, 141), (850, 141)], sw=2.6)
    f.line([(810, 231), (850, 231)], sw=2.6)
    f.line([(850, 95), (850, 680)], sw=3.2)
    f.dot(850, 141, 4.5); f.dot(850, 231, 4.5)
    f.line([(842, 300), (858, 282)], sw=1.4)
    f.t(846, 276, "2 × 12,288", 12, bold=True, anchor="end")

    BX = 900
    rows = [  # (y, name, in, out, stacked count, sub)
        (85, "Keccak sponge", "≤ 9,472", "≤ 6,720", "× 6", F_HASH),
        (180, None, "4,096", "4,096", None, F_NTT),
        (300, "BaseMul-Acc", "2 × 12,288", "4,096", "× 3", F_NTT),
        (390, None, "≤ 6,720", "≤ 4,105", None, F_SAMP),
        (480, "Encode / Compress", "≤ 12,288", "≤ 12,288", "× 8", F_CODEC),
        (570, "CT compare, CMOV", "≤ 2 × 8,704", "≤ 256", None, F_FO),
    ]
    for y, name, wi, wo, n, fl in rows:
        h = 60
        if name:
            if n:
                stack(f, BX, y, 260, h, name, n, fill=fl)
            else:
                f.blk(BX, y, 260, h, name, size=15, fill=fl)
        f.bus([(850, y + h / 2), (BX, y + h / 2)], wi, frac=0.5, lsize=11)
        x_out = 1290 if name is None and y == 180 else BX + 300
        f.bus([(x_out, y + h / 2), (1360, y + h / 2)], wo, frac=0.45, lsize=11)
    # NTT core (dashed group, like the paper)
    f.rect(BX - 10, 162, 400, 98, "none", INK, 1.3, "6,4")
    f.t(BX + 190, 254, "NTT Core", 14, bold=True)
    f.blk(BX, 172, 100, 60, "Operand", ["select"], size=13, ssize=13, fill=F_NTT)
    stack(f, BX + 115, 180, 120, 52, "Butterfly × 16", None, depth=2, size=13, fill=F_NTT)
    f.blk(BX + 270, 172, 100, 60, "Write-", ["back"], size=13, ssize=13, fill=F_NTT)
    # samplers
    f.blk(BX, 390, 125, 60, "Rejection", ["sampler"], size=14, ssize=14, fill=F_SAMP)
    f.blk(BX + 135, 390, 125, 60, "CBD", ["sampler"], size=14, ssize=14, fill=F_SAMP)
    # element-wise path straight from the operand ports
    f.blk(BX, 660, 260, 60, "Element-wise × 4", size=15, fill=F_PQC)
    f.line([(500, 150), (500, 690), (BX, 690)], sw=1.6)
    f.dot(500, 150)
    f.arrow([(BX - 20, 690), (BX, 690)])
    f.t(870, 682, "2 × 64", 11, bold=True)
    f.line([(515, 230), (515, 708), (BX - 20, 708)], sw=1.6)
    f.arrow([(BX - 20, 708), (BX, 708)])
    f.dot(515, 230)
    # result mux, outbuf, word select
    f.mux(1360, 90, 44, 520, "Result MUX", sel="op", size=13)
    f.bus([(1404, 350), (1440, 350)])
    f.t(1422, 340, "12,288", 11, bold=True)
    f.mem(1440, 310, 120, 80, "outbuf", ["192 × 64 b"], rows=2, size=14, ssize=11)
    f.mux(1590, 320, 32, 60, "", sel=None)
    f.bus([(1560, 350), (1590, 350)])
    f.bus([(1622, 350), (1640, 350), (1640, 300), (1652, 300)])
    f.mux(1652, 260, 30, 130, "")
    f.line([(1160, 690), (1667, 690), (1667, 368)], sw=1.6)
    f.arrow([(1667, 400), (1667, 372)])
    f.t(1675, 560, "64", 11, bold=True, anchor="start")
    # output back to the left port (scatter writes the VRF)
    f.line([(1682, 325), (1700, 325), (1700, 740), (590, 740), (590, 580)], sw=1.6)
    f.arrow([(590, 600), (590, 582)])
    f.t(1140, 734, "result word, 64 b per cycle", 12, bold=True)
    # control
    f.blk(650, 600, 170, 60, "Control FSM", size=15)
    f.arrow([(X - 25, 630), (650, 630)], ctrl=True)
    f.t(X + 2, 620, "Instr.", 12, anchor="start", bold=True)
    f.arrow([(650, 650), (X - 25, 650)], ctrl=True)
    f.t(X + 2, 670, "Done", 12, anchor="start", bold=True)
    f.arrow([(820, 615), (845, 615)], ctrl=True)
    f.t(735, 690, "start / done / elem_cnt", 11, color=CTRL)
    f.colour_key(30, 668, cols=2, dx=195, dy=22)
    f.caption("Fig. 1.  Architecture overview: CVA6 and Ara (left) and the PQC unit in every lane (right), with its three phases 1–3.", y=790)
    f.save("fig1_overview.svg")


# ==================================================================== samplers
def fig_samplers():
    f = Fig(1500, 700)
    # (a) rejection sampler
    f.t(40, 40, "(a) Rejection sampler (uniform matrix A)", 15, anchor="start", bold=True)
    f.mem(40, 80, 130, 250, "XOF buffer", ["840 B"], rows=8)
    f.bus([(170, 205), (220, 205)], "6,720", frac=0.5, lsize=11)
    f.mux(220, 140, 40, 130, "12 B", sel="cycle (0 … 69)", size=11)
    f.bus([(260, 205), (310, 205)], 96, frac=0.5)
    f.blk(310, 165, 110, 80, "Split", ["8 × 12 b"], size=14, fill=F_SAMP)
    f.bus([(420, 205), (480, 205)], "8 × 12", frac=0.5, lsize=11)
    stack(f, 480, 170, 120, 70, "COMP", "× 8", depth=2, fill=F_SAMP)
    f.t(540, 270, "candidate < q (3329)", 11)
    f.bus([(600, 205), (680, 205)], "8 × 12", frac=0.5, lsize=11)
    f.blk(680, 150, 150, 110, "Compaction", ["prefix sum,", "order-preserving"], size=15, fill=F_SAMP)
    f.arrow([(600, 228), (640, 228), (640, 240), (680, 240)])
    f.t(655, 258, "valid 8", 11, bold=True)
    f.bus([(830, 190), (900, 190)], "8 × 16", frac=0.5, lsize=11)
    f.bus([(830, 235), (900, 235)], 4, frac=0.5, label="count", lsize=11)
    f.blk(900, 160, 130, 100, "Take", ["min(count,", "256 − ctr)"], size=15, fill=F_SAMP)
    f.bus([(1030, 205), (1100, 205)], "≤ 8 × 16", frac=0.5, lsize=11)
    f.mem(1100, 80, 140, 250, "r", ["256 × 16 b"], rows=8)
    f.blk(940, 300, 110, 50, "ctr", ["9 b"], size=14, fill=F_SAMP)
    f.arrow([(990, 300), (990, 260)], ctrl=True)
    f.arrow([(1050, 325), (1170, 325), (1170, 330)], ctrl=True)
    f.t(1110, 316, "write address", 11, color=CTRL)
    f.bus([(1240, 205), (1330, 205)], "4,096 + 9", frac=0.5, lsize=11, label="r, ctr")
    f.t(700, 380, "12 bytes (8 candidates) per cycle; at most 70 cycles for the 840-byte buffer; stops when 256 coefficients are accepted.",
        13, italic=True)

    # (b) CBD sampler
    f.t(40, 440, "(b) Centred binomial sampler, η = 2 (noise polynomials)", 15, anchor="start", bold=True)
    f.mem(40, 480, 130, 160, "PRF output", ["128 B"], rows=5)
    f.bus([(170, 560), (230, 560)], "1,024", frac=0.5, lsize=11)
    f.blk(230, 520, 110, 80, "Split", ["256 × 4 b"], size=14, fill=F_SAMP)
    f.bus([(340, 545), (420, 545)], 2, frac=0.5)
    f.bus([(340, 580), (420, 580)], 2, frac=0.5, side=-1)
    f.blk(420, 520, 70, 40, "HW", size=14, fill=F_SAMP)
    f.blk(420, 565, 70, 40, "HW", size=14, fill=F_SAMP)
    f.bus([(490, 540), (560, 540), (560, 552), (580, 552)], 2, frac=0.5)
    f.bus([(490, 585), (560, 585), (560, 572), (580, 572)], 2, frac=0.5, side=-1)
    f.circle_op(594, 562, "−")
    f.bus([(608, 562), (690, 562)], 16, frac=0.6)
    f.rect(400, 495, 230, 125, "none", INK, 1.2, "6,4")
    f.t(515, 489, "× 256 (all in one cycle)", 12, bold=True)
    f.mem(690, 480, 140, 160, "r", ["256 × 16 b"], rows=5)
    f.bus([(830, 560), (920, 560)], "4,096", frac=0.5, lsize=11)
    f.blk(980, 500, 120, 40, "HW", size=14, fill=F_SAMP)
    f.t(1110, 526, "Hamming weight of 2 bits (0, 1 or 2)", 13, anchor="start")
    f.blk(980, 560, 120, 40, "COMP", size=14, fill=F_SAMP)
    f.t(1110, 586, "comparator with q = 3329", 13, anchor="start")
    f.rect(960, 485, 450, 130, "none", INK, 1.0)
    f.t(975, 480, "Legend", 12, bold=True, anchor="start")
    f.caption("Fig. 7.  (a) Rejection sampler with 8 parallel comparators; (b) centred binomial sampler for η = 2.", y=680)
    f.save("fig_samplers.svg")


# ==================================================================== ML-KEM mapping
# One entry per VPQC instruction type issued by apps/mlkem/main.c: (label, count, colour).
H, S, P, C, O, E = F_HASH, F_SAMP, F_NTT, F_CODEC, F_FO, F_PQC
MLKEM = [
    ("KeyGen", "58 VPQC instructions · 28,353 cycles", ["d  (32 B)", "z  (32 B)"], ["pk  1,184 B", "sk  2,400 B"], [
        (["Expand seed"], [("SHA3-512  G", 1, H)], "ρ, σ"),
        (["Generate matrix A"], [("SHAKE128 XOF", 9, H), ("Rejection", 9, S)], "A  (3 × 3 polys)"),
        (["Sample noise s, e"], [("SHAKE256 PRF", 6, H), ("CBD  η = 2", 6, S)], "s, e  (6 polys)"),
        (["Transform s, e", "to NTT domain"], [("NTT", 6, P), ("Reduce", 6, E)], "ŝ, ê"),
        (["t = A ∘ s + e"], [("BaseMul-Acc", 3, P), ("ToMont", 3, E), ("Add", 3, E), ("Reduce", 3, E)], "t̂  (3 polys)"),
        (["Encode keys"], [("ToBytes", 2, C), ("SHA3-256  H(pk)", 1, H)], "pk, sk"),
    ]),
    ("Encaps", "61 VPQC instructions · 28,308 cycles", ["pk  (1,184 B)", "m  (32 B)"], ["ct  1,088 B", "ss = K  32 B"], [
        (["Derive K, r"], [("SHA3-256  H(pk)", 1, H), ("SHA3-512  G", 1, H)], "K, r"),
        (["Decode pk, m"], [("FromBytes", 1, C), ("FromMsg", 1, C)], "t̂, m (poly)"),
        (["Generate matrix A"], [("SHAKE128 XOF", 9, H), ("Rejection", 9, S)], "A"),
        (["Sample r, e1, e2"], [("SHAKE256 PRF", 7, H), ("CBD  η = 2", 7, S)], "r, e1, e2"),
        (["Transform r", "to NTT domain"], [("NTT", 3, P), ("Reduce", 3, E)], "r̂"),
        (["u = Aᵀr + e1", "v = tᵀr + e2 + m"], [("BaseMul-Acc", 4, P), ("Inverse NTT", 4, P), ("Add", 5, E),
                                                ("Reduce", 4, E)], "u, v"),
        (["Compress"], [("Compress du", 1, C), ("Compress dv", 1, C)], "ct = (c1, c2)"),
    ]),
    ("Decaps", "77 VPQC instructions · 38,252 cycles", ["sk  (2,400 B)", "ct  (1,088 B)"], ["ss  32 B"], [
        (["Decode sk, ct"], [("FromBytes", 1, C), ("Decompress du", 1, C), ("Decompress dv", 1, C)], "ŝ, u, v"),
        (["Transform u", "to NTT domain"], [("NTT", 3, P), ("Reduce", 3, E)], "û"),
        (["m′ = v − sᵀu"], [("BaseMul-Acc", 1, P), ("Inverse NTT", 1, P), ("Sub", 1, E), ("Reduce", 1, E),
                            ("ToMsg", 1, C)], "m′  (32 B)"),
        (["Derive K′, r′"], [("SHA3-512  G", 1, H)], "K′, r′"),
        (["Re-encrypt m′"], [("Encaps steps 2 – 7", 59, "#f2f2f2")], "c′  (1,088 B)"),
        (["Verify, select ss"], [("CT compare", 1, O), ("SHAKE256  J(z ‖ c)", 1, H), ("CMOV", 1, O)],
         "ss = (c = c′) ? K′ : J"),
    ]),
]


def fig_mlkem():
    W = 1910
    SW, GAP, X0 = 178, 30, 232            # stage width, gap between stages, first stage x
    XO = X0 + 7 * (SW + GAP) - GAP + 36   # output column, the same for all three rows
    CH, CS = 22, 27                        # chip height and pitch
    heights = []
    for _, _, _, _, stages in MLKEM:
        heights.append(max(len(t) * 17 + 22 + len(ch) * CS + 30 for t, ch, _ in stages))
    H = 30 + sum(h + 70 for h in heights) + 120
    f = Fig(W, H)
    y = 20
    for (name, stats, ins, outs, stages), bh in zip(MLKEM, heights):
        # row frame and title
        f.rect(14, y, W - 28, bh + 58, "#fbfbfb", "#9a9a9a", 1.0, rx=8)
        f.t(30, y + 24, name, 18, anchor="start", bold=True)
        f.t(30 + len(name) * 10 + 22, y + 24, stats, 14, anchor="start", color="#333")
        by = y + 40
        # inputs
        f.blk(30, by, 160, bh, "Input", ins, fill="white", size=14, ssize=13)
        f.bus([(190, by + bh / 2), (X0, by + bh / 2)])
        for i, (title, chips, prod) in enumerate(stages):
            x = X0 + i * (SW + GAP)
            f.rect(x, by, SW, bh, "white", INK, 1.3)
            f.badge(x + 2, by + 2, i + 1, r=11)
            for k, tl in enumerate(title):
                f.t(x + SW / 2, by + 20 + k * 17, tl, 13.5, bold=True)
            cy = by + 14 + len(title) * 17
            for lab, n, col in chips:
                f.rect(x + 8, cy, SW - 16, CH, col, "#555", 1.0, rx=3)
                f.t(x + 14, cy + 16, lab, 12, anchor="start")
                f.t(x + SW - 14, cy + 16, f"× {n}", 12, anchor="end", bold=True)
                cy += CS
            f.t(x + SW / 2, by + bh - 10, "→ " + prod, 12.5, italic=True, color="#333")
            nxt = x + SW + GAP if i < len(stages) - 1 else XO
            f.bus([(x + SW, by + bh / 2), (nxt, by + bh / 2)])
        f.blk(XO, by, 150, bh, "Output", outs, fill="white", size=14, ssize=13)
        y += bh + 70
    # key
    f.colour_key(30, y + 6, cols=7, dx=262, title="Chip colour = PQC-unit block that executes the instruction",
                 items=[(F_HASH, "Hashing (Keccak)"), (F_SAMP, "Sampling"), (F_NTT, "Polynomial arithmetic"),
                        (F_CODEC, "Encode / compress"), (F_FO, "FO helpers"), (F_PQC, "Element-wise"),
                        ("#f2f2f2", "Sequence of instructions")])
    f.t(30, y + 66, "Each chip is one VPQC instruction type, × N = number of times it is issued.  Between instructions the "
        "polynomials stay in L2 memory; every instruction is vle64 → VPQC → vse64 (Fig. 2, steps 3, 5, 6).", 13, anchor="start")
    f.caption("Fig. 5.  ML-KEM-768 KeyGen, Encaps and Decaps mapped onto the instructions of the PQC unit (FIPS 203, K = 3).",
              y=H - 16)
    f.save("fig_mlkem.svg")


# ---------------------------------------------------------------- numbering
ORDER = [  # (generator output, final file, figure number before -> after; None = caption already final)
    ("fig1_overview.svg", "fig1_overview.svg", None),
    ("fig1_system.svg", "fig2_system.svg", 1),
    ("fig2_lane.svg", "fig3_lane.svg", 2),
    ("fig3_pqc_unit.svg", "fig4_pqc_unit.svg", 3),
    ("fig_mlkem.svg", "fig5_mlkem.svg", None),
    ("fig4_keccak.svg", "fig6_keccak.svg", 4),
    ("fig_samplers.svg", "fig7_samplers.svg", None),
    ("fig5_ntt.svg", "fig8_ntt.svg", 5),
    ("fig6_basemul.svg", "fig9_basemul.svg", 6),
    ("fig7_control.svg", "fig10_control.svg", 7),
]
RENUM = [(7, 10), (6, 9), (5, 8), (4, 6), (3, 4), (2, 3), (1, 2)]


def renumber():
    """Apply the final figure numbers to captions and cross references."""
    for src, dst, old in ORDER:
        path = os.path.join(HERE, src)
        txt = open(path).read()
        if old is not None:
            for a, b in RENUM:
                txt = txt.replace(f"Fig. {a}.", f"Fig. @{b}.").replace(f"(Fig. {a})", f"(Fig. @{b})")
            txt = txt.replace("Fig. @", "Fig. ")
        os.remove(path)
        with open(os.path.join(HERE, dst), "w") as fh:
            fh.write(txt)


if __name__ == "__main__":
    fig_overview(); fig1(); fig2(); fig3(); fig_mlkem(); fig4(); fig_samplers(); fig5(); fig6(); fig7(); tables()
    renumber()
    print("written")
