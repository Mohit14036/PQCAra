#!/usr/bin/env python3
"""Architecture diagrams of ML-KEM-768 on Ara (PQC-only configuration).

Writes three SVG pages next to this script:
  1_system.svg       CVA6 + Ara + memory, with every interface width
  2_pqc_unit.svg     inside one lane's PQC unit: every compute block with its
                     input / output width in bits and its word counts
  3_execution.svg    how one VPQC instruction executes, and the KeyGen /
                     Encaps / Decaps instruction mix

All widths are taken from the RTL (ara_soc.sv, intf_typedef.svh, ara.sv,
lane/vfu_pqc.sv, pqc/*.v) for config/pqc_min.mk: NrLanes = 2, VLEN = 16384,
ELEN = 64, PQC_NTT_BF = 16, PQC_KECCAK_R = 1, PQC_BM_G = 1, PQC_STREAM = 1,
PQC_STANDALONE_OPS = 0 (FPGA build).
"""
import os

HERE = os.path.dirname(os.path.abspath(__file__))

# ---------------------------------------------------------------- styling
FONT = "DejaVu Sans, Arial, Helvetica, sans-serif"
MONO = "DejaVu Sans Mono, Consolas, monospace"
C = {
    "cva6": "#dbe9f6", "cva6s": "#2f6fa8",
    "ara": "#f7f7f7", "aras": "#555555",
    "ctl": "#e8e3f3", "ctls": "#5b4a9b",
    "mem": "#fdf0d5", "mems": "#b07d10",
    "lane": "#eef6ee", "lanes": "#3c7d3c",
    "vrf": "#ffffff",
    "pqc": "#fde3e1", "pqcs": "#b23a2e",
    "hash": "#e1effa", "samp": "#e9f5e1", "poly": "#fff1dc", "pack": "#f1e6f7",
    "fo": "#e6eef0", "path": "#fff9d6",
    "rm": "#f2f2f2", "rms": "#9a9a9a",
    "bus": "#333333", "wbus": "#1a5fb4",
}


class Svg:
    def __init__(self, w, h, title):
        self.w, self.h = w, h
        self.o = [f'<svg xmlns="http://www.w3.org/2000/svg" width="{w}" height="{h}" '
                  f'viewBox="0 0 {w} {h}" font-family="{FONT}">',
                  '<defs>'
                  '<marker id="a" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" '
                  'markerHeight="7" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="#333"/></marker>'
                  '<marker id="ab" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" '
                  'markerHeight="7" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="#1a5fb4"/></marker>'
                  '<marker id="ap" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" '
                  'markerHeight="7" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="#5b4a9b"/></marker>'
                  '<marker id="ar" viewBox="0 0 10 10" refX="9" refY="5" markerWidth="7" '
                  'markerHeight="7" orient="auto-start-reverse"><path d="M0,0 L10,5 L0,10 z" fill="#b23a2e"/></marker>'
                  '</defs>',
                  f'<rect x="0" y="0" width="{w}" height="{h}" fill="white"/>']
        self.text(w / 2, 34, title, 22, bold=True, anchor="middle")

    def rect(self, x, y, w, h, fill, stroke, sw=1.5, dash=None, rx=6):
        d = f' stroke-dasharray="{dash}"' if dash else ""
        self.o.append(f'<rect x="{x}" y="{y}" width="{w}" height="{h}" rx="{rx}" '
                      f'fill="{fill}" stroke="{stroke}" stroke-width="{sw}"{d}/>')

    def text(self, x, y, s, size=13, bold=False, anchor="start", color="#111",
             mono=False, italic=False):
        fam = f' font-family="{MONO}"' if mono else ""
        wt = ' font-weight="bold"' if bold else ""
        it = ' font-style="italic"' if italic else ""
        s = s.replace("&", "&amp;").replace("<", "&lt;").replace(">", "&gt;")
        self.o.append(f'<text x="{x}" y="{y}" font-size="{size}" text-anchor="{anchor}" '
                      f'fill="{color}"{fam}{wt}{it}>{s}</text>')

    def lines(self, x, y, rows, size=13, gap=None, **kw):
        gap = gap or size + 4
        for i, r in enumerate(rows):
            if isinstance(r, tuple):
                self.text(x, y + i * gap, r[0], size, **{**kw, **r[1]})
            else:
                self.text(x, y + i * gap, r, size, **kw)

    def box(self, x, y, w, h, title, rows=(), fill="#fff", stroke="#333", size=12,
            dash=None, tsize=14, sw=1.5):
        self.rect(x, y, w, h, fill, stroke, sw=sw, dash=dash)
        self.text(x + 10, y + 20, title, tsize, bold=True)
        self.lines(x + 10, y + 20 + tsize + 4, rows, size)

    def arrow(self, pts, label=None, lx=None, ly=None, both=False, color="#333",
              sw=2, lsize=12, lanchor="middle", lcolor="#000", mono=True):
        d = "M" + " L".join(f"{x},{y}" for x, y in pts)
        m = {C["wbus"]: "ab", C["ctls"]: "ap", C["pqcs"]: "ar"}.get(color, "a")
        start = f' marker-start="url(#{m})"' if both else ""
        self.o.append(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{sw}" '
                      f'marker-end="url(#{m})"{start}/>')
        if label:
            if lx is None:
                (x0, y0), (x1, y1) = pts[0], pts[-1]
                lx, ly = (x0 + x1) / 2, (y0 + y1) / 2 - 6
            for i, part in enumerate(label.split("\n")):
                self.text(lx, ly + i * (lsize + 3), part, lsize, anchor=lanchor,
                          color=lcolor, mono=mono)

    def group(self, dx=0, dy=0):
        self.o.append(f'<g transform="translate({dx},{dy})">')

    def end_group(self):
        self.o.append('</g>')

    def vtext(self, x, y, s, size=12, color="#111", bold=False):
        """Text rotated 90 degrees counter-clockwise, centred on (x, y)."""
        wt = ' font-weight="bold"' if bold else ""
        self.o.append(f'<text x="{x}" y="{y}" font-size="{size}" text-anchor="middle" fill="{color}"'
                      f'{wt} transform="rotate(-90 {x} {y})">{s}</text>')

    def line(self, pts, color="#333", sw=2, dash=None):
        d = "M" + " L".join(f"{x},{y}" for x, y in pts)
        da = f' stroke-dasharray="{dash}"' if dash else ""
        self.o.append(f'<path d="{d}" fill="none" stroke="{color}" stroke-width="{sw}"{da}/>')

    def save(self, name):
        self.o.append("</svg>")
        with open(os.path.join(HERE, name), "w") as f:
            f.write("\n".join(self.o))


# ================================================================ page 1
def page_system():
    s = Svg(1860, 1250, "ML-KEM-768 on Ara: system architecture "
            "(PQC-only build, config/pqc_min.mk: 2 lanes, VLEN = 16384 bits, ELEN = 64 bits)")

    # ------------------------------------------------ left column: CVA6 + memory
    s.box(30, 90, 400, 400, "CVA6 scalar core (RV64)", [
        "Fetches and issues every instruction of the",
        "ML-KEM program; runs the scalar parts",
        "(loops, 34-byte seed set-up, byte copies).",
        "",
        "Frontend + I-cache",
        "Issue / scoreboard",
        "Integer ALU, multiplier, branch unit",
        "Load/store unit + write-through D-cache",
        "",
        ("Removed in pqc_min:", {"bold": True}),
        "  FPU (F/D), fcsr - not used by the program",
        "",
        "Vector and custom-1 instructions are handed",
        "to Ara through the accelerator port (right).",
    ], fill=C["cva6"], stroke=C["cva6s"])

    s.box(30, 640, 400, 120, "AXI crossbar", [
        "Routes CVA6 (64-bit narrow port) and",
        "Ara's VLSU (64-bit wide port) to the L2",
        "memory and to the UART / control registers.",
    ], fill=C["mem"], stroke=C["mems"])
    s.box(110, 830, 240, 170, "L2 memory (SRAM)", [
        "FPGA build:",
        "32,768 words x 64 bits",
        "= 2,097,152 bits = 256 KiB",
        "Program, KAT inputs and",
        "every ML-KEM object, in the",
        "lane-replicated layout (p. 3)",
    ], fill=C["mem"], stroke=C["mems"], size=12)
    s.box(30, 1060, 190, 70, "UART", ["APB 32 b: printf"], fill=C["mem"], stroke=C["mems"])
    s.box(240, 1060, 190, 70, "Control regs", ["exit code, counters"], fill=C["mem"], stroke=C["mems"])

    s.arrow([(230, 490), (230, 640)], "AXI4 (CVA6 port)\ndata 64 b\naddr 64 b", 240, 545, both=True, lanchor="start")
    s.arrow([(230, 760), (230, 830)], "AXI4 64 b", 240, 800, both=True, lanchor="start")
    s.arrow([(65, 760), (65, 1060)], None, both=True)
    s.arrow([(395, 760), (395, 1060)], None, both=True)
    s.vtext(55, 910, "AXI-Lite / APB  32 b", 11)
    s.vtext(410, 910, "AXI-Lite  32 b", 11)

    # ------------------------------------------------ accelerator port labels (gap 430..560)
    s.arrow([(430, 160), (590, 160)], None)
    s.text(437, 130, "request", 12, bold=True)
    s.lines(437, 178, ["insn     32 b", "rs1      64 b", "rs2      64 b", "frm       3 b",
                       "trans_id, valid"], 11, mono=True)
    s.arrow([(590, 330), (430, 330)], None)
    s.text(437, 320, "response", 12, bold=True)
    s.lines(437, 348, ["result   64 b", "exception", "fflags    5 b", "ld/st done"], 11, mono=True)

    # ------------------------------------------------ Ara
    s.rect(560, 70, 1270, 1160, C["ara"], C["aras"], sw=2.5)
    s.text(580, 98, "Ara vector processor (RVV 1.0) with one PQC unit in every lane", 18, bold=True)

    s.box(590, 120, 330, 240, "Dispatcher", [
        "Decodes RVV instructions (vsetvli,",
        "vle64.v, vse64.v) and the custom-1",
        "VPQC instruction:",
        ("opcode 0x2B, funct3 = 0", {"mono": True}),
        ("funct7 = op index 0..28", {"mono": True}),
        ("rs2/rs1/rd = vs2/vs1/vd (5 b each)", {"mono": True}),
        "Holds vl, vtype; checks legality",
        "(pqc_min: anything else traps).",
    ], fill=C["ctl"], stroke=C["ctls"], size=12)
    s.box(590, 420, 330, 140, "Main sequencer", [
        "Tracks read/write hazards between",
        "vector instructions (chaining),",
        "issues each instruction to the lanes",
        "and the VLSU, collects 'done'.",
    ], fill=C["ctl"], stroke=C["ctls"], size=12)
    s.box(590, 640, 330, 230, "Vector load/store unit (VLSU)", [
        "addrgen: base + stride / index",
        "vldu: AXI read data -> lanes",
        "vstu: lanes -> AXI write data",
        "",
        "Lane interface: 64 b per lane.",
        "AXI port: 64 b per cycle in total,",
        "so vle64.v / vse64.v move one",
        "64-bit element per cycle,",
        "alternating between the lanes.",
    ], fill=C["ctl"], stroke=C["ctls"], size=12)
    s.box(590, 930, 155, 100, "Slide unit", ["removed", "(no slides,", "no re-layout)"],
          fill=C["rm"], stroke=C["rms"], dash="7,5", size=11)
    s.box(765, 930, 155, 100, "Mask unit", ["removed", "(no masked", "instructions)"],
          fill=C["rm"], stroke=C["rms"], dash="7,5", size=11)

    s.arrow([(755, 360), (755, 420)], "ara_req: op 8 b,\nvs1/vs2/vd 5 b,\nvl, vtype, eew", 765, 380,
            lanchor="start", lsize=11, color=C["ctls"])
    s.arrow([(755, 560), (755, 640)], "pe_req / done", 765, 605, lanchor="start", lsize=11,
            color=C["ctls"], both=True)
    s.arrow([(590, 750), (430, 750)], None, both=True)
    s.lines(437, 775, ["AXI4 wide port", "data 64 b", "(= 32 x NrLanes)", "addr 64 b"], 11, mono=True)

    # control bus: sequencer -> lane sequencers
    cx = 945
    s.line([(920, 490), (cx, 490)], color=C["ctls"], sw=2)
    s.line([(cx, 210), (cx, 770)], color=C["ctls"], sw=2)
    s.arrow([(cx, 210), (1005, 210)], None, color=C["ctls"], both=True)
    s.arrow([(cx, 770), (1005, 770)], None, color=C["ctls"], both=True)
    s.vtext(cx - 8, 380, "pe_req (instruction) / done", 11, color=C["ctls"])

    # data bus: VLSU <-> lane operand requesters
    dx = 970
    s.line([(920, 820), (dx, 820)], color=C["wbus"], sw=3)
    s.line([(dx, 560), (dx, 1090)], color=C["wbus"], sw=3)
    s.arrow([(dx, 560), (1005, 560)], None, color=C["wbus"], both=True)
    s.arrow([(dx, 1090), (1005, 1090)], None, color=C["wbus"], both=True)
    s.vtext(dx - 8, 665, "load/store data 64 b/lane", 11, color=C["wbus"])

    # ------------------------------------------------ lanes
    for li, y0 in ((0, 120), (1, 640)):
        s.rect(990, y0, 820, 500, C["lane"], C["lanes"], sw=2)
        s.text(1005, y0 + 26, f"Lane {li}", 17, bold=True)
        s.text(1075, y0 + 26, f"(holds vector elements e with e mod 2 = {li})", 13, italic=True)
        s.box(1005, y0 + 45, 230, 90, "Lane sequencer", [
            "turns each vector", "instruction into operand", "requests for this lane"],
            fill="#fff", stroke=C["lanes"], size=11)
        s.box(1005, y0 + 155, 230, 205, "Vector register file", [
            "32 registers x 16384 b / 2 lanes",
            "= 262,144 bits = 32 KiB",
            "8 banks x 64 bits",
            "",
            "VPQC uses LMUL = 8 groups:",
            "v8  = source A (vs2)",
            "v16 = source B (vs1)",
            "v24 = destination (vd)",
        ], fill=C["vrf"], stroke=C["lanes"], size=11)
        s.box(1005, y0 + 380, 230, 100, "Operand requester", [
            "reads VRF banks, fills the", "operand queues; arbitrates", "VRF write-back"],
            fill="#fff", stroke=C["lanes"], size=11)
        s.box(1330, y0 + 45, 460, 300, "PQC unit (vfu_pqc)  -  see page 2", [
            "Executes the 29 VPQC_* operations:",
            "SHA3-256/512, SHAKE128/256 (6 sponges),",
            "CBD eta=2, rejection sampling, NTT,",
            "inverse NTT, base multiply-accumulate,",
            "reduce / tomont / add / sub,",
            "(de)serialise, (de)compress, msg <-> poly,",
            "ct compare, constant-time select.",
            "",
            "Gathers n_in 64-bit words, runs one block,",
            "scatters n_out words (n = 1..192 words).",
            "Area per unit (Vivado synth): ~281k LUTs",
        ], fill=C["pqc"], stroke=C["pqcs"], size=12, sw=2.5)
        s.box(1330, y0 + 370, 215, 110, "Vector ALU", ["removed in pqc_min", "(no integer vector",
              " arithmetic used)"], fill=C["rm"], stroke=C["rms"], dash="7,5", size=11)
        s.box(1575, y0 + 370, 215, 110, "Mul / div / FPU", ["removed in pqc_min", "(no multiply, divide",
              " or floating point)"], fill=C["rm"], stroke=C["rms"], dash="7,5", size=11)
        s.arrow([(1235, y0 + 250), (1330, y0 + 250)], None, color=C["wbus"])
        s.lines(1240, y0 + 205, ["PqcA 64 b", "PqcB 64 b"], 11, mono=True, color=C["wbus"])
        s.text(1240, y0 + 238, "per cycle", 10, color=C["wbus"])
        s.arrow([(1330, y0 + 310), (1235, y0 + 310)], None, color=C["wbus"])
        s.lines(1240, y0 + 326, ["64 b data", "+ 8 b byte-en", "+ VRF addr"], 11, mono=True, color=C["wbus"])
        s.arrow([(1120, y0 + 380), (1120, y0 + 360)], None, both=True, color=C["wbus"])
        s.arrow([(1120, y0 + 135), (1120, y0 + 155)], None)

    # legend
    s.rect(30, 1150, 500, 80, "#fff", "#999", sw=1)
    s.text(40, 1170, "Legend", 13, bold=True)
    s.line([(45, 1190), (85, 1190)], color=C["wbus"], sw=2.5)
    s.text(95, 1195, "vector data path (bits per cycle)", 12)
    s.line([(45, 1215), (85, 1215)], color=C["ctls"], sw=2)
    s.text(95, 1220, "control (instruction issue / completion)", 12)
    s.rect(330, 1180, 40, 20, C["rm"], C["rms"], dash="5,4", rx=3)
    s.text(378, 1195, "removed in pqc_min", 12)
    s.save("1_system.svg")


# ================================================================ page 2
BLOCKS = [
    # (group, op name, funct7, module, function, in words, out words, in bits, out bits, note, cycles)
    ("hash", "VPQC_SHA3_512_33", 5, "keccak_sponge", "G = SHA3-512(d || k)", "5", "8", "264", "512",
     "rate 72 B; own Keccak-f[1600] core", "51"),
    ("hash", "VPQC_SHA3_512_64", 6, "keccak_sponge", "G = SHA3-512(m || H(pk))", "8", "8", "512", "512",
     "rate 72 B; own Keccak-f[1600] core", "54"),
    ("hash", "VPQC_SHA3_256_PK", 7, "keccak_sponge", "H(pk) = SHA3-256(pk)", "148", "4", "9,472", "256",
     "rate 136 B, 9 blocks; own core", "422"),
    ("hash", "VPQC_SHAKE128_XOF", 8, "keccak_sponge", "XOF(rho, i, j) -> 840 B", "5", "105", "272", "6,720",
     "rate 168 B, 5 squeezes; own core", "264"),
    ("hash", "VPQC_SHAKE256_PRF", 9, "keccak_sponge", "PRF(sigma, n) -> 128 B", "5", "16", "264", "1,024",
     "rate 136 B; own core", "59"),
    ("hash", "VPQC_SHAKE256_RK", 10, "keccak_sponge", "J(z || ct) = rejection key", "140", "4", "8,960", "256",
     "rate 136 B, 9 blocks; own core", "414"),
    ("samp", "VPQC_REJ", 18, "rej_uniform", "uniform sampling of A[i][j]", "105", "65", "6,720", "4,096 + 9",
     "4 x 12-bit candidates / cycle", "218"),
    ("samp", "VPQC_CBD2", 3, "poly_cbd_eta2", "CBD eta=2 noise polynomial", "16", "64", "1,024", "4,096",
     "256 coeffs x 16 b", "87"),
    ("poly", "VPQC_NTT", 11, "ntt_fwd", "forward NTT (7 layers)", "64", "64", "4,096", "4,096",
     "16 butterflies/cycle, 4-stage pipeline", "221"),
    ("poly", "VPQC_INVNTT", 12, "ntt_inv", "inverse NTT + scaling by f", "64", "64", "4,096", "4,096",
     "16 butterflies/cycle, 4-stage pipeline", "241"),
    ("poly", "VPQC_BASEMUL_ACC", 17, "polyvec_basemul_acc", "sum_k a_k o b_k (NTT domain)", "192 + 192", "64",
     "2 x 12,288", "4,096", "3 polys per operand, pipelined", "341"),
    ("pack", "VPQC_TOBYTES", 19, "polyvec_tobytes", "polyvec -> 1152 B (12 b/coeff)", "192", "144", "12,288", "9,216",
     "", "343"),
    ("pack", "VPQC_FROMBYTES", 20, "polyvec_frombytes", "1152 B -> polyvec", "144", "192", "9,216", "12,288",
     "", "343"),
    ("pack", "VPQC_PVCOMP", 21, "polyvec_compress", "compress du = 10 -> 960 B", "192", "120", "12,288", "7,680",
     "", "515"),
    ("pack", "VPQC_PVDECOMP", 22, "polyvec_decompress", "960 B -> polyvec", "120", "192", "7,680", "12,288",
     "", "515"),
    ("pack", "VPQC_PCOMP", 23, "poly_compress", "compress dv = 4 -> 128 B", "64", "16", "4,096", "1,024",
     "", "120"),
    ("pack", "VPQC_PDECOMP", 24, "poly_decompress", "128 B -> poly", "16", "64", "1,024", "4,096",
     "", "216"),
    ("pack", "VPQC_FROMMSG", 25, "poly_frommsg", "32 B message -> poly", "4", "64", "256", "4,096",
     "", "75"),
    ("pack", "VPQC_TOMSG", 26, "poly_tomsg", "poly -> 32 B message", "64", "4", "4,096", "256",
     "", "108"),
    ("fo", "VPQC_CTVERIFY", 27, "ct_verify", "ct == ct' (constant time)", "136 + 136", "1", "2 x 8,704", "1 (fail)",
     "1088-byte ciphertexts", "147"),
    ("fo", "VPQC_CMOV", 28, "cmov_bytes", "ss = fail ? J(z,ct) : K'", "5 + 5", "4", "257 + 256", "256",
     "constant-time select", "19"),
]
GROUPS = {
    "hash": ("Hashing: 6 Keccak sponges (FIPS 202), 1 round per cycle, 24 cycles per permutation", C["hash"]),
    "samp": ("Sampling", C["samp"]),
    "poly": ("Polynomial arithmetic, q = 3329, 256 coefficients x 16 bits", C["poly"]),
    "pack": ("Encoding / compression", C["pack"]),
    "fo": ("Fujisaki-Okamoto helpers (decapsulation)", C["fo"]),
}


def page_pqc():
    s = Svg(1800, 1420, "Inside one PQC unit (vfu_pqc, one per lane): every block with its input and output width")

    # left: input side
    s.box(30, 70, 300, 150, "Operand queues (from VRF)", [
        "PqcA: 64 b / cycle  (vs2 = v8)",
        "PqcB: 64 b / cycle  (vs1 = v16)",
        "word count = vl / 2 lanes",
        "(set by vsetvli: vl = n_in x 2)",
    ], fill="#fff", stroke=C["lanes"], size=12)
    s.box(30, 260, 300, 190, "Gather FSM", [
        "Writes one 64-bit word per cycle",
        "into bufA (and bufB if the op has",
        "two sources) until n_in words",
        "have arrived, then pulses 'start'",
        "of the one block selected by the",
        "op (funct7). n_in = 1..192 words.",
    ], fill=C["path"], stroke="#8a7a00", size=12)
    s.box(30, 490, 300, 110, "bufA  12,288 b", [
        "= 192 x 64-bit words", "= 3 polynomials or 1536 bytes"], fill="#fff", stroke=C["pqcs"], size=12, sw=2)
    s.box(30, 620, 300, 110, "bufB  12,288 b", [
        "= 192 x 64-bit words", "second source (basemul, add,", "sub, ct compare, cmov)"], fill="#fff", stroke=C["pqcs"], size=12, sw=2)
    s.arrow([(180, 220), (180, 260)], "64 b + 64 b", 190, 245, lanchor="start", color=C["wbus"])
    s.arrow([(180, 450), (180, 490)], "64 b", 190, 475, lanchor="start", color=C["wbus"])

    # direct (non-buffered) paths
    s.box(30, 780, 300, 175, "Elementwise path (no buffering)", [
        "VPQC_MONTMUL (0): 4 x fqmul",
        "VPQC_BARRETT (1): 4 x Barrett",
        "in: 64 b (+64 b) per cycle",
        "    = 4 coefficients x 16 b",
        "out: 64 b per cycle",
    ], fill=C["path"], stroke="#8a7a00", size=12)
    s.box(30, 975, 300, 200, "Streaming path (no buffering)", [
        "VPQC_REDUCE (13): Barrett",
        "VPQC_TOMONT (14): x 2^32 mod q",
        "VPQC_PADD   (15): a + b",
        "VPQC_PSUB   (16): a - b",
        "in: 64 b (+64 b) per cycle",
        "out: 64 b per cycle, same cycle",
        "64 words per polynomial (~69 cyc)",
    ], fill=C["path"], stroke="#8a7a00", size=12)
    s.box(30, 1195, 300, 120, "Not built in the FPGA build", [
        "VPQC_KECCAKPERM (2): 1600 -> 1600 b",
        "VPQC_POLYMUL (4): 2 x 4,096 -> 4,096 b",
        "(PQC_STANDALONE_OPS = 0)",
    ], fill=C["rm"], stroke=C["rms"], dash="7,5", size=12)

    # input bus
    bx = 370
    s.line([(330, 560), (bx, 560)], color=C["wbus"], sw=4)
    s.line([(330, 680), (bx, 680)], color=C["wbus"], sw=4)
    s.line([(bx, 80), (bx, 1320)], color=C["wbus"], sw=5)
    s.text(bx - 6, 1345, "bufA / bufB", 12, anchor="middle", color=C["wbus"], bold=True)
    s.text(bx - 6, 1361, "(slices)", 11, anchor="middle", color=C["wbus"])

    # output bus
    ox = 1450
    s.line([(ox, 80), (ox, 1320)], color=C["pqcs"], sw=5)
    s.text(ox, 1345, "block outputs", 12, anchor="middle", color=C["pqcs"], bold=True)

    # blocks table
    x0, w = 410, 1000
    y = 70
    colx = [x0 + 10, x0 + 250, x0 + 520, x0 + 640, x0 + 760, x0 + 905]
    hdr = ["operation (funct7)", "function", "in -> out words", "in bits", "out bits", "cycles*"]
    cur = None
    for b in BLOCKS:
        g = b[0]
        if g != cur:
            cur = g
            title, col = GROUPS[g]
            y += 10
            s.rect(x0, y, w, 26, col, "#777", sw=1, rx=3)
            s.text(x0 + 10, y + 18, title, 13, bold=True)
            y += 26
            for cx, h in zip(colx, hdr):
                s.text(cx, y + 15, h, 11, bold=True, color="#444")
            y += 20
        _, op, f7, mod, fn, wi, wo, bi, bo, note, cyc = b
        hgt = 40
        s.rect(x0, y, w, hgt, "#fff", "#999", sw=1, rx=3)
        s.text(colx[0], y + 17, f"{op} ({f7})", 12, bold=True, mono=True)
        s.text(colx[0], y + 33, mod, 11, color="#555", mono=True)
        s.text(colx[1], y + 17, fn, 12)
        if note:
            s.text(colx[1], y + 33, note, 11, color="#555", italic=True)
        s.text(colx[2], y + 17, f"{wi} -> {wo}", 12, mono=True)
        s.text(colx[3], y + 17, bi, 12, mono=True, bold=True, color=C["wbus"])
        s.text(colx[4], y + 17, bo, 12, mono=True, bold=True, color=C["pqcs"])
        s.text(colx[5], y + 17, cyc, 12, mono=True)
        # bus taps
        s.arrow([(bx, y + 20), (x0, y + 20)], None, color=C["wbus"], sw=1.5)
        s.arrow([(x0 + w, y + 20), (ox, y + 20)], None, color=C["pqcs"], sw=1.5)
        y += hgt + 4
    s.text(x0, y + 22, "* cycles: measured latency of the whole instruction in the lane "
           "(gather + compute + scatter), default configuration, NIST KAT vector 0.", 12, italic=True)
    s.text(x0, y + 40, "Word = 64 bits. 'in bits' are the bytes the block actually consumes "
           "(e.g. 33-byte seed = 264 b, padded to 5 words = 320 b in bufA).", 12, italic=True)

    # right: result side
    s.box(1490, 70, 290, 170, "Result multiplexer", [
        "Selects the finished block's",
        "output (one-hot by op) into a",
        "12,288-bit result word.",
        "Every block has its own",
        "start pulse and done flag.",
    ], fill="#fff", stroke=C["pqcs"], size=12)
    s.box(1490, 280, 290, 110, "outbuf  12,288 b", [
        "= 192 x 64-bit words", "(largest result: 3 polys)"], fill="#fff", stroke=C["pqcs"], size=12, sw=2)
    s.box(1490, 430, 290, 210, "Scatter FSM", [
        "Sends n_out words, one per",
        "cycle, to the VRF write port",
        "of v24 (vd); n_out = 1..192.",
        "Marks the instruction done",
        "after the last word, so a",
        "chained vse64.v only starts",
        "on complete results.",
    ], fill=C["path"], stroke="#8a7a00", size=12)
    s.box(1490, 680, 290, 140, "To the VRF write port", [
        "64 b data", "+ 8 b byte enable", "+ VRF address", "one word per cycle"], fill="#fff", stroke=C["lanes"], size=12)
    s.arrow([(ox, 155), (1490, 155)], None, color=C["pqcs"], lsize=11)
    s.arrow([(1635, 240), (1635, 280)], None, color=C["pqcs"])
    s.arrow([(1635, 390), (1635, 430)], "12,288 b", 1645, 415, lanchor="start", color=C["pqcs"], lsize=11)
    s.arrow([(1635, 640), (1635, 680)], "64 b", 1645, 665, lanchor="start", color=C["pqcs"], lsize=11)

    s.box(1490, 870, 290, 330, "Arithmetic cells", [
        "fqmul_pipe: a*b, then",
        "  Montgomery reduce (3 cycles)",
        "barrett_pipe: Barrett reduce",
        "  (3 cycles)",
        "One multiplier per cycle, so",
        "the clock is not limited by",
        "chained multipliers.",
        "",
        "q = 3329, QINV = -3327,",
        "Barrett v = 20159,",
        "tomont f = 1353, invntt",
        "f = 1441 (all 16-bit signed)",
    ], fill="#fff", stroke="#777", size=12)
    s.box(1490, 1230, 290, 160, "Keccak-f[1600] core", [
        "state 1600 b = 25 x 64 b",
        "1 round per cycle",
        "(PQC_KECCAK_R = 1),",
        "24 cycles per permutation.",
        "Each sponge owns one core.",
    ], fill=C["hash"], stroke="#2f6fa8", size=12)
    s.save("2_pqc_unit.svg")


# ================================================================ page 3
def page_exec():
    s = Svg(1800, 1100, "How the program uses the hardware: one VPQC instruction, and a whole ML-KEM-768 operation")

    s.text(40, 80, "A. One VPQC instruction, as the C macro vpqc_op(op, a, b, d) issues it "
           "(example: VPQC_NTT, n_in = n_out = 64 words)", 15, bold=True)
    steps = [
        ("1", "vsetvli (vl = 128, e64, m8)", "CVA6 -> Ara", "vl = n_in x 2 lanes = 128 elements of 64 b",
         "sets SEW = 64, LMUL = 8"),
        ("2", "vle64.v v8, (a)", "VLSU", "AXI 64 b/cycle, alternating lanes",
         "128 x 64 b = 8,192 b from memory: 4,096 b per lane"),
        ("3", "vle64.v v16, (b)  [2-source ops]", "VLSU", "same as step 2",
         "only for BASEMUL_ACC, PADD/PSUB, CTVERIFY, CMOV"),
        ("4", ".insn r 0x2b, 0, 11, x24, x16, x8", "PQC unit", "gather 64 words -> NTT -> scatter 64 words",
         "each lane: 4,096 b in, 4,096 b out (221 cycles)"),
        ("5", "vsetvli (vl = 128, e64, m8)", "CVA6 -> Ara", "vl = n_out x 2", ""),
        ("6", "vse64.v v24, (d)", "VLSU", "64 b per lane -> AXI 64 b/cycle",
         "result back to memory; starts only after step 4 is done"),
    ]
    y = 100
    cols = [40, 80, 470, 600, 1000]
    for i, h in enumerate(["#", "instruction", "unit", "data movement", "notes"]):
        s.text(cols[i], y + 16, h, 13, bold=True)
    y += 24
    for st in steps:
        s.rect(30, y, 1740, 34, "#fff", "#bbb", sw=1, rx=3)
        s.text(cols[0] + 6, y + 22, st[0], 13, bold=True)
        s.text(cols[1], y + 22, st[1], 13, mono=True)
        s.text(cols[2], y + 22, st[2], 13)
        s.text(cols[3], y + 22, st[3], 13)
        s.text(cols[4], y + 22, st[4], 12, italic=True)
        y += 38

    y += 20
    s.text(40, y, "B. Data layout in memory (why both lanes compute the same result)", 15, bold=True)
    y += 20
    s.rect(30, y, 1740, 150, "#fff", "#999", sw=1)
    s.lines(45, y + 25, [
        "Ara places vector element e in lane (e mod 2). Every PQC block works on a whole object (a polynomial, a key, a ciphertext),",
        "so each lane must receive the whole object. The program therefore stores word k of every object twice, at memory words",
        "2k (-> lane 0) and 2k+1 (-> lane 1). Both lanes compute the full result; the program reads lane 0's copy.",
        "Example: one polynomial = 256 coefficients x 16 b = 4,096 b = 64 words; in memory it takes 128 words (8,192 b).",
        "The largest operand (3 polynomials, 192 words = 12,288 b) fits one lane's share of an LMUL = 8 register group:",
        "8 registers x 16,384 b / 2 lanes = 65,536 b per lane.",
    ], 13)

    y += 180
    s.text(40, y, "C. Whole operations (measured on the full system, Verilator, NIST KAT vector 0, "
           "pqc_min configuration)", 15, bold=True)
    y += 20
    rows = [
        ("", "KeyGen", "Encaps", "Decaps"),
        ("VPQC instructions", "58", "61", "77"),
        ("cycles", "28,353", "28,308", "38,252"),
        ("inputs", "d, z (2 x 32 B)", "pk 1,184 B, m 32 B", "sk 2,400 B, ct 1,088 B"),
        ("outputs", "pk 1,184 B, sk 2,400 B", "ct 1,088 B, ss 32 B", "ss 32 B"),
    ]
    cw = [300, 470, 470, 470]
    for r, row in enumerate(rows):
        x = 30
        for c, cell in enumerate(row):
            fill = "#eef3fa" if r == 0 or c == 0 else "#fff"
            s.rect(x, y, cw[c], 32, fill, "#aaa", sw=1, rx=0)
            s.text(x + 10, y + 21, cell, 13, bold=(r == 0 or c == 0))
            x += cw[c]
        y += 32

    y += 30
    s.text(40, y, "D. KeyGen as executed (straight-line sequence of VPQC instructions; "
           "scalar code only sets seeds and copies 32-byte values)", 15, bold=True)
    y += 30
    s.text(45, y, "#", 12, bold=True)
    s.text(80, y, "VPQC instructions", 12, bold=True)
    s.text(520, y, "what it computes", 12, bold=True)
    s.text(1500, y, "repeats x instr = count", 12, bold=True)
    y += 10
    seq = [
        ("1", "SHA3_512_33", "(rho, sigma) = G(d || 3)", "1 x 1 = 1"),
        ("2", "SHAKE128_XOF + REJ", "matrix A[i][j] in NTT domain, 3 x 3 polynomials", "9 x 2 = 18"),
        ("3", "SHAKE256_PRF + CBD2", "noise s (3 polys) and e (3 polys)", "6 x 2 = 12"),
        ("4", "NTT + REDUCE", "s^ = NTT(s), e^ = NTT(e)", "6 x 2 = 12"),
        ("5", "BASEMUL_ACC, TOMONT, PADD, REDUCE", "t^ = A o s^ + e^ (one row per iteration)", "3 x 4 = 12"),
        ("6", "TOBYTES", "sk_pke = encode(s^), pk = encode(t^) || rho", "2 x 1 = 2"),
        ("7", "SHA3_256_PK", "H(pk) stored in sk", "1 x 1 = 1"),
    ]
    for st in seq:
        s.rect(30, y, 1740, 30, "#fff", "#ccc", sw=1, rx=3)
        s.text(45, y + 20, st[0], 13, bold=True)
        s.text(80, y + 20, st[1], 13, mono=True)
        s.text(520, y + 20, st[2], 13)
        s.text(1500, y + 20, st[3], 13, mono=True)
        y += 34
    s.text(40, y + 20, "Total: 1 + 18 + 12 + 12 + 12 + 2 + 1 = 58 VPQC instructions.", 13, italic=True)
    s.save("3_execution.svg")


if __name__ == "__main__":
    page_system()
    page_pqc()
    page_exec()
    print("wrote 1_system.svg, 2_pqc_unit.svg, 3_execution.svg")
