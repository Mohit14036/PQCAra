# Architecture diagrams of CVA6 + ML-KEM co-processor (Phase 10), A3 landscape.
# Every width below is taken from the RTL (mlkem_cop_*.sv, cvxif_types.svh,
# ariane_axi_pkg.sv, rtl_cfg_pkg.sv of the mlkem_cv64a6 target).
import sys, math
from reportlab.pdfgen import canvas
from reportlab.lib.pagesizes import A3, landscape
from reportlab.lib import colors

PW, PH = landscape(A3)
MM = 72 / 25.4
def X(x): return x * MM
def Y(y): return PH - y * MM

C = dict(cva6='#dfe7f2', cva6s='#3c5a80', fe='#e8eef7', q='#eef3e2', ex='#fdf3d8', lsu='#fde3cf',
         kec='#eadcf5', poly='#d9ecfb', mem='#fff6c4', axi='#e5e5e5', cop='#f6fbf3', cops='#3a7a2c',
         bus='#1f1f1f', ctl='#7a7a7a', data='#0b4f9c', axic='#555555', note='#555555')

def col(h): return colors.HexColor(h)

class D:
    def __init__(self, c): self.c = c
    def text(self, x, y, s, size=7, bold=False, color='#000000', align='left', italic=False):
        f = 'Helvetica-Bold' if bold else ('Helvetica-Oblique' if italic else 'Helvetica')
        self.c.setFont(f, size); self.c.setFillColor(col(color))
        if align == 'center': self.c.drawCentredString(X(x), Y(y), s)
        elif align == 'right': self.c.drawRightString(X(x), Y(y), s)
        else: self.c.drawString(X(x), Y(y), s)
    def lines(self, x, y, ls, size=6.6, lead=3.1, align='left', color='#000000', bold_first=False):
        for i, s in enumerate(ls):
            self.text(x, y + i * lead, s, size, bold=(bold_first and i == 0), align=align, color=color)
    def box(self, x, y, w, h, title=None, fill='#ffffff', stroke='#333333', lw=0.8, tsize=8.5,
            lines=(), lsize=6.6, lead=3.1, dash=None, radius=1.5, tcolor='#000000'):
        c = self.c
        c.setLineWidth(lw); c.setStrokeColor(col(stroke)); c.setFillColor(col(fill))
        if dash: c.setDash(*dash)
        c.roundRect(X(x), Y(y + h), w * MM, h * MM, radius * MM, stroke=1, fill=1)
        c.setDash()
        ty = y + 4.2
        if title:
            self.text(x + w / 2, ty, title, tsize, bold=True, align='center', color=tcolor); ty += 4
        if lines: self.lines(x + 2, ty + 0.4, lines, lsize, lead)
    def arrowhead(self, x1, y1, x2, y2, color, size=1.6):
        c = self.c
        a = math.atan2(-(y2 - y1), x2 - x1)
        p = c.beginPath()
        p.moveTo(X(x2), Y(y2))
        for s in (+1, -1):
            ang = a + math.pi - s * 0.42
            p.lineTo(X(x2) + size * MM * math.cos(ang), Y(y2) + size * MM * math.sin(ang))
        p.close(); c.setFillColor(col(color)); c.drawPath(p, stroke=0, fill=1)
    def tag(self, x, y, s, color, size=6.0):
        """Bus width on a white background, centred at (x, y)."""
        w = 0.62 * size * len(s) / MM + 1.0
        self.c.setFillColor(colors.white); self.c.setStrokeColor(colors.white)
        self.c.rect(X(x - w / 2), Y(y + 1.0), w * MM, 2.9 * MM, stroke=0, fill=1)
        self.text(x, y + 1.0 - 0.15, s, size, bold=True, align='center', color=color)
    def bus(self, pts, bits=None, color='#1f1f1f', lw=None, ends='end', num_at=(0, 0.5), num_off=(0, 0),
            label=None, lpos=None, lsize=6.0, lcolor=None, halo=True):
        """Orthogonal polyline; bits > 1 draws a thick line with a slash and its width."""
        c = self.c
        if lw is None: lw = 1.5 if (bits and bits > 1) else 0.6
        def path():
            p = c.beginPath(); p.moveTo(X(pts[0][0]), Y(pts[0][1]))
            for q in pts[1:]: p.lineTo(X(q[0]), Y(q[1]))
            return p
        if halo:
            c.setStrokeColor(colors.white); c.setLineWidth(lw + 2.2); c.drawPath(path(), stroke=1, fill=0)
        c.setStrokeColor(col(color)); c.setLineWidth(lw); c.drawPath(path(), stroke=1, fill=0)
        if ends in ('end', 'both'): self.arrowhead(*pts[-2], *pts[-1], color)
        if ends in ('start', 'both'): self.arrowhead(*pts[1], *pts[0], color)
        if bits and bits > 1:
            seg, f = num_at
            (ax, ay), (bx, by) = pts[seg], pts[seg + 1]
            mx, my = ax + (bx - ax) * f, ay + (by - ay) * f
            c.setStrokeColor(col(color)); c.setLineWidth(0.7)
            c.line(X(mx - 1.0), Y(my + 1.0), X(mx + 1.0), Y(my - 1.0))
            if by == ay: self.tag(mx + num_off[0], my - 2.6 + num_off[1], str(bits), color)
            else: self.tag(mx + 3.2 + num_off[0], my - 0.3 + num_off[1], str(bits), color)
        if label:
            lx, ly = lpos
            for i, s in enumerate(label if isinstance(label, (list, tuple)) else [label]):
                self.text(lx, ly + i * 2.8, s, lsize, color=lcolor or color)
    def header(self, title, sub):
        self.text(10, 11, title, 15, bold=True)
        self.text(10, 16.5, sub, 8, color='#444444')
    def footer(self, n, total):
        self.text(410, 291, f"Page {n} / {total}", 7, align='right', color='#666666')
        self.text(10, 291, "ML-KEM-768/512/1024 co-processor for CVA6, Phase 10 RTL. Bit widths are from the RTL; "
                  "[n] = n-bit bus, thin line = 1-bit control.", 7, color='#666666')
    def legend(self, x, y):
        self.bus([(x, y), (x + 10, y)], bits=96, color=C['data'])
        self.text(x + 12, y + 0.8, "data bus, width in bits", 6.5)
        self.bus([(x + 52, y), (x + 62, y)], color=C['ctl'])
        self.text(x + 64, y + 0.8, "1-bit control / handshake", 6.5)
        self.bus([(x + 108, y), (x + 118, y)], bits=64, color=C['axic'])
        self.text(x + 120, y + 0.8, "AXI4 channel", 6.5)

def mux(d, x, y, w, h, label, fill='#ffffff'):
    c = d.c
    p = c.beginPath()
    p.moveTo(X(x), Y(y)); p.lineTo(X(x + w), Y(y + 2)); p.lineTo(X(x + w), Y(y + h - 2)); p.lineTo(X(x), Y(y + h)); p.close()
    c.setFillColor(col(fill)); c.setStrokeColor(col('#333333')); c.setLineWidth(0.8); c.drawPath(p, stroke=1, fill=1)
    for i, s in enumerate(label): d.text(x + w / 2, y + h / 2 - (len(label) - 1) * 1.5 + i * 3 + 1, s, 6.2, bold=(i == 0), align='center')

TOTAL = 4

# =====================================================================  PAGE 1: system
def page_system(d):
    d.header("1. System: CVA6 (RV64GC) with the ML-KEM co-processor on CV-X-IF",
             "CVA6 offloads custom-0 instructions over the CORE-V eXtension Interface (CV-X-IF). The co-processor reads and writes "
             "main memory itself through its own AXI4 master on the SoC crossbar.")
    B = '#8a5a00'
    # ---------------- CVA6
    d.box(10, 24, 140, 200, fill=C['cva6'], stroke=C['cva6s'], lw=1.2)
    d.text(80, 30, "CVA6 core: mlkem_cv64a6 (RV64IMAFDC, Sv39, 6 stages, single issue)", 8.2, bold=True, align='center', color=C['cva6s'])
    d.box(14, 36, 40, 26, "Frontend", '#ffffff', lines=["PC gen, branch prediction", "(BHT, BTB, RAS)", "instruction queue"])
    d.box(58, 36, 40, 26, "ID: decode", '#ffffff', lines=["decoder, RVC expander", "custom-0 instructions go", "to the CV-X-IF unit"])
    d.box(102, 36, 44, 26, "Issue + scoreboard", '#ffffff', lines=["8 entries (trans. id [3])", "int RF 32 x 64 bit", "FP RF 32 x 64 bit"])
    d.bus([(54, 49), (58, 49)], bits=None, color=C['data'], lw=1.2)
    d.bus([(98, 49), (102, 49)], bits=None, color=C['data'], lw=1.2)
    d.box(14, 70, 40, 24, "I-cache (HPICache)", '#ffffff', lines=["16 KiB, 4-way", "128-bit lines"])
    d.bus([(34, 70), (34, 62)], bits=128, color=C['data'], num_at=(0, 0.5))
    d.box(14, 102, 132, 64, "Execute", '#f4f7fb')
    fus = [("Load / store", ["MMU, PMP"]), ("ALU / branch", ["64 bit"]), ("MULT / DIV", ["64 bit"]), ("FPU (FPnew)", ["RV64 F + D"]), ("CSR", ["8 PMP entries"])]
    for i, (t, ls) in enumerate(fus):
        d.box(17 + i * 25.6, 110, 23.5, 17, t, '#ffffff', tsize=6.8, lines=ls)
    d.bus([(124, 62), (124, 102)], bits=128, color=C['data'], num_at=(0, 0.45))
    d.text(127, 88, "rs1, rs2 values", 6, color=C['data'])
    d.box(33, 133, 30, 30, "Commit", '#ffffff', tsize=7.2, lines=["2 ports, in order;", "commit (id) when", "a CV-X-IF instr.", "retires; kill on", "pipeline flush"])
    d.box(67, 133, 76, 30, "CV-X-IF functional unit (cvxif_fu)", '#fff3cc', tsize=7.2, lines=[
        "offers the instruction and its rs1 / rs2", "values to the co-processor; writes its", "64-bit result to rd (PSYNC, PSTAT, PRDC)"])
    d.box(14, 174, 132, 44, "D-cache (HPDcache)", '#ffffff', lines=[
        "32 KiB, 8-way, write-through, 128-bit lines", "",
        "software keeps it coherent with the co-processor's own accesses:",
        "  cbo.clean: write back lines the co-processor will read",
        "  cbo.inval: drop lines the co-processor has written", "",
        "I-cache and D-cache refill through one AXI4 master (noc)"])
    d.bus([(24, 127), (24, 174)], bits=64, color=C['data'], ends='both', num_at=(0, 0.3))
    d.text(26, 172.4, "ld / st data", 5.6, color=C['data'])
    # ---------------- CV-X-IF channels
    d.text(210, 112, "CV-X-IF  (CORE-V eXtension Interface)", 9, bold=True, align='center', color=B)
    d.text(210, 117, "cvxif_req = 449 bits, cvxif_resp = 178 bits;  hartid is 64 bits, id is 3 bits (8 scoreboard entries)", 6.2,
           align='center', color=B)
    d.text(210, 121, "the compressed-instruction channel exists but the co-processor never accepts it", 6.2, align='center', color=B)
    ch = [(137, 'r', 99, "issue  (valid / ready):  instr [32], hartid [64], id [3]"),
          (145, 'l', 4, "issue response:  accept, writeback, register_read [2]"),
          (153, 'r', 197, "register  (valid / ready):  rs[0] [64], rs[1] [64], rs_valid [2], id [3], hartid [64]"),
          (161, 'l', 137, "result  (valid / ready):  data [64], rd [5], we, id [3], hartid [64]")]
    for yy, dirn, b, s_ in ch:
        pts = [(143, yy), (270, yy)] if dirn == 'r' else [(270, yy), (143, yy)]
        d.bus(pts, bits=b, color=B, num_at=(0, 0.9 if dirn == 'r' else 0.1))
        d.text(153, yy - 1.4, s_, 6.0, color=B)
    d.bus([(48, 163), (48, 170), (270, 170)], bits=68, color=B, num_at=(1, 0.93))
    d.text(153, 168.6, "commit  (valid):  id [3], hartid [64], commit_kill", 6.0, color=B)
    # ---------------- co-processor (summary)
    d.box(270, 24, 140, 200, fill=C['cop'], stroke=C['cops'], lw=1.2)
    d.text(340, 30, "ML-KEM co-processor (mlkem_cop): detail on page 2", 8.2, bold=True, align='center', color=C['cops'])
    d.box(274, 130, 32, 46, "Front end", C['fe'], tsize=7.2, lines=["decode custom-0", "accept / reject", "result to rd", "PSTAT counters"])
    d.box(274, 106, 32, 18, "Work queue", C['q'], tsize=7.2, lines=["8 x 140 bits"])
    d.box(274, 36, 32, 64, "Executor", C['ex'], tsize=7.2, lines=["in order,", "dual issue:", "memory side", "(LSU or", "Keccak)", "+ poly unit", "at once"])
    d.bus([(290, 130), (290, 124)], bits=140, color=C['data'], num_at=(0, 0.5), num_off=(2, 2.6))
    d.bus([(290, 106), (290, 100)], bits=140, color=C['data'], num_at=(0, 0.5), num_off=(2, 2.6))
    d.box(320, 36, 36, 22, "LSU", C['lsu'], tsize=7.2, lines=["PLOAD / PSTORE", "(de)compress"])
    d.box(320, 62, 36, 30, "Keccak unit", C['kec'], tsize=7.2, lines=["Keccak-f[1600]", "2 rounds / cycle", "GENA, NOISE"])
    d.box(320, 96, 36, 42, "Poly unit", C['poly'], tsize=7.2, lines=["8 butterfly", "lanes", "NTT, INTT,", "BASEMUL,", "PADD, PSUB"])
    d.box(368, 36, 38, 102, "Poly memory", C['mem'], tsize=7.2, lines=["12 KiB", "32 slots", "x 32 rows", "x 96 bit", "", "row = 8 coef.", "x 12 bit", "",
          "2 banks of", "512 x 96 bit", "dual-port", "block RAM"])
    d.bus([(306, 46), (320, 46)], bits=76, color=C['ctl'], num_at=(0, 0.5))
    d.bus([(306, 77), (320, 77)], bits=115, color=C['ctl'], num_at=(0, 0.5))
    d.bus([(306, 97), (320, 97)], bits=20, color=C['ctl'], num_at=(0, 0.5))
    d.bus([(356, 47), (368, 47)], bits=108, color=C['data'], num_at=(0, 0.5))
    d.bus([(356, 80), (368, 80)], bits=108, color=C['data'], num_at=(0, 0.5))
    d.bus([(356, 112), (368, 112)], bits=428, color=C['data'], num_at=(0, 0.5))
    d.bus([(368, 126), (356, 126)], bits=384, color=C['data'], num_at=(0, 0.5))
    d.box(320, 146, 86, 28, "AXI mux", C['axi'], tsize=7.5, lines=["LSU or Keccak owns the AXI master", "1 INCR burst in flight, 64-bit beats,",
          "<= 16 beats, no 4 KiB crossing"])
    d.lines(274, 179.5, ["internal buses: 76 / 115 / 20 = executor to LSU / Keccak / poly unit,",
                         "108 = side port (en, we, addr 10, wdata 96), 428 / 384 = 4 raw ports; detail: page 2"], 5.6, 2.8, color='#444444')
    d.lines(274, 188, ["AXI4 master (cop_req_o / cop_resp_i), crossbar master 2:",
                       "  AW: id [5], addr [64], len [8], size [3], burst [2], lock, cache [4], prot [3], qos [4],",
                       "      region [4], atop [6], user [64]",
                       "  W: data [64], strb [8], last, user [64]      B: id [5], resp [2], user [64]",
                       "  AR: id [5], addr [64], len [8], size [3], burst [2], ...   R: id [5], data [64], resp [2], last, user [64]"],
            5.9, 3.0, color=C['axic'])
    # ---------------- crossbar
    d.box(10, 232, 400, 44, fill='#f2f2f2', stroke='#555555', lw=1)
    d.text(210, 237.5, "corev_apu SoC: AXI4 crossbar, 3 masters x 10 slaves (address 64, data 64, id 5, user 64 bit)", 8.5, bold=True, align='center')
    d.box(18, 245, 64, 26, "master 0: CVA6 (noc)", '#ffffff', tsize=7.2, lines=["cache refills, write-through", "stores, uncached accesses"])
    d.box(88, 245, 64, 26, "master 1: debug module", '#ffffff', tsize=7.2, lines=["system bus access (JTAG)"])
    d.box(158, 245, 64, 26, "master 2: ML-KEM co-processor", '#e9f5e4', tsize=7.2, lines=["PLOAD / PSTORE data, KABSORB,", "KSQUEEZE, GENA / NOISE seeds"])
    d.box(230, 245, 174, 26, "slaves", '#ffffff', tsize=7.2, lines=["DRAM at 0x8000_0000 (512 MiB on Nexys Video), boot ROM, UART,",
          "CLINT, PLIC, Timer, SPI, GPIO, Ethernet, Debug"])
    d.bus([(50, 218), (50, 245)], bits=64, color=C['axic'], ends='both', num_at=(0, 0.25))
    d.text(53, 222.5, "AXI4 (noc)", 6, color=C['axic'])
    d.bus([(363, 174), (363, 180), (414, 180), (414, 241), (190, 241), (190, 245)], bits=64, color=C['axic'], ends='both',
          num_at=(3, 0.5))
    d.bus([(222, 258), (230, 258)], bits=None, color=C['axic'], ends='both', lw=1.2)
    d.legend(10, 284)

# =====================================================================  PAGE 2: co-processor
def page_cop(d):
    d.header("2. Inside the co-processor (mlkem_cop): units and every interface between them",
             "Instructions flow left to right: CV-X-IF front end -> work queue -> executor -> units. All units move whole "
             "96-bit rows (8 coefficients x 12 bits) to and from the banked poly memory.")
    B = '#8a5a00'
    d.box(66, 24, 346, 254, fill=C['cop'], stroke=C['cops'], lw=1.2)
    d.text(239, 29.5, "mlkem_cop", 9, bold=True, align='center', color=C['cops'])
    d.text(8, 30, "CV-X-IF", 9, bold=True, color=B)
    cv = [(46, 'in', 99, "issue (valid / ready)", "instr [32], hartid [64], id [3]", ""),
          (60, 'out', 4, "issue response", "accept, writeback,", "register_read [2]"),
          (74, 'in', 197, "register (valid / ready)", "rs[0] [64], rs[1] [64], rs_valid [2],", "id [3], hartid [64]"),
          (88, 'in', 68, "commit (valid)", "id [3], hartid [64], commit_kill", ""),
          (102, 'out', 137, "result (valid / ready)", "data [64], rd [5], we, id [3],", "hartid [64]")]
    for yy, dirn, b, n, f1, f2 in cv:
        pts = [(8, yy), (70, yy)] if dirn == 'in' else [(70, yy), (8, yy)]
        d.bus(pts, bits=b, color=B, num_at=(0, 0.88 if dirn == 'in' else 0.12), num_off=(0, 5.0))
        d.text(9, yy - 7.4, n, 6.0, bold=True, color=B)
        d.text(9, yy - 4.6, f1, 5.6, color=B)
        if f2: d.text(9, yy - 1.8, f2, 5.6, color=B)
    # front end
    d.box(70, 36, 54, 74, "Front end", C['fe'], lines=[
        "accept when opcode = 0001011", "(custom-0), funct3 = 000 and", "funct7 is one of 17 operations;",
        "otherwise CVA6 raises an", "illegal-instruction exception", "",
        "rs1 [64]: address or value", "rs2 [64]: descriptor (page 4)", "",
        "ops without rd: result at once", "PSYNC / PRDC: result when the", "queue has drained",
        "PSTAT: status, busy cycles,", "executed, killed (64 bit each)"], lsize=6.2, lead=3.0)
    # queue
    d.box(70, 122, 54, 84, "Work queue (8 entries)", C['q'])
    fields = [("op", 7, 6), ("rs1", 64, 15), ("desc", 64, 15), ("id", 3, 6), ("c", 1, 4), ("k", 1, 4)]
    xx = 73
    for n, b, w in fields:
        d.box(xx, 131, w, 8, None, '#ffffff', lw=0.5, radius=0.3)
        d.text(xx + w / 2, 134.5, n, 5.8, bold=True, align='center'); d.text(xx + w / 2, 137.7, str(b), 5.6, align='center')
        xx += w
    d.lines(73, 143.5, ["entry = 140 bits; op = funct7,", "desc = rs2 value, c = committed,", "k = killed"], 6, 2.9)
    for i in range(8):
        d.c.setStrokeColor(col('#999999')); d.c.setLineWidth(0.3); d.c.setFillColor(colors.white)
        d.c.rect(X(74), Y(153 + i * 4 + 3.4), 46 * MM, 3.4 * MM, stroke=1, fill=1)
        d.text(75, 155.6 + i * 4, f"entry {i}", 5.2, color='#666666')
    d.lines(73, 189, ["runs an entry only after CVA6", "commits it; commit_kill drops", "every uncommitted entry"], 6, 2.9)
    d.bus([(97, 110), (97, 122)], bits=140, color=C['data'], num_at=(0, 0.5), num_off=(0, 3.4))
    d.text(99.5, 115, "push", 6, color=C['data'])
    d.bus([(116, 110), (116, 122)], color=C['ctl'])
    d.text(118, 115, "commit / kill", 5.6, color=C['ctl'])
    # executor
    d.box(138, 36, 50, 186, "Executor (dual issue)", C['ex'], lines=[
        "takes queue entries in order", "",
        "memory-side slot:", "  LSU: PLOAD, PSTORE", "  Keccak: KINIT, KABSORB,", "  KSQUEEZE, GENA, NOISE",
        "poly slot: NTT, INTT,", "  BASEMUL, PADD, PSUB", "",
        "the two slots run at once", "unless they use the same", "poly slot (hazard check:", "memory side writes dst that",
        "poly reads or writes, or", "PSTORE reads a slot that", "poly writes)", "",
        "simple ops, both units idle:", "  PZERO: 32 row writes", "  PWRC: read row, replace", "   one 12-bit coefficient,",
        "   write row back", "  PRDC: read row, return", "   one coefficient", "",
        "PSYNC answers when queue", "and units are idle"], lsize=6.2, lead=3.0)
    d.bus([(124, 170), (138, 170)], bits=140, color=C['data'], num_at=(0, 0.5), num_off=(0, 6))
    d.text(125, 167, "head", 5.8, color=C['data'])
    d.bus([(138, 180), (124, 180)], color=C['ctl'])
    d.text(125, 183.2, "pop", 5.8, color=C['ctl'])
    # units
    UX, UW = 222, 70
    d.box(UX, 36, UW, 54, "LSU: PLOAD / PSTORE", C['lsu'], lines=[
        "PLOAD: AXI R [64] -> 192-bit bit buffer", "  -> unpack 8 x d bits -> Decompress_d", "  (8 lanes) -> 1 row [96] per cycle",
        "PSTORE: row [96] -> Compress_d (8 lanes,", "  3 stages) -> 8 x d bits -> buffer", "  -> AXI W [64]",
        "32 rows = 256 coefficients = 32*d bytes", "d = 1..12; range flag: d = 12 value >= q"], lsize=6.0, lead=2.9)
    d.box(UX, 100, UW, 72, "Keccak unit", C['kec'], lines=[
        "rd stream: AXI AR/R -> 16-byte buffer", "Keccak-f[1600] core: 25 x 64-bit lanes,",
        "  2 rounds per cycle, 12 cycles / perm.", "  SHA3-256 (rate 136 B), SHA3-512 (72),", "  SHAKE128 (168), SHAKE256 (136)",
        "wr stream: 64 bit -> AXI AW/W/B (KSQUEEZE)", "sampler: 128-bit squeeze buffer",
        "  GENA: 6 bytes / cycle -> 4 candidates", "    x 12 bit, keep < 3329 -> buffer of", "    12 coef. -> 1 row [96]",
        "  NOISE: 16*eta bits -> 8 CBD coef.", "    -> 1 row [96] per cycle", "detail: page 4"], lsize=6.0, lead=2.9)
    d.box(UX, 186, UW, 76, "Poly unit (8 lanes)", C['poly'], lines=[
        "8 lanes, each: mod-q multiplier", "  (12 x 12 bit, Barrett, 5 stages, DSP)", "  + modular add / subtract",
        "gather net: 2 rows (16 coef.) -> 8 (a, b)", "scatter net: 8 (a', b') -> 2 rows", "zeta ROM: 8 x 12-bit reads per cycle",
        "row scoreboard (32 bits): a step waits", "  for rows still being written", "read -> write: 9 cycles (17 BASEMUL)", "",
        "cycles: NTT 124, INTT 140,", "  BASEMUL 81, PADD / PSUB 73", "detail: page 3"], lsize=6.0, lead=2.9)
    # executor -> units
    def ctl(y, bits, lines_, back, back_lbl):
        d.bus([(188, y), (UX, y)], bits=bits, color=C['ctl'], num_at=(0, 0.5), num_off=(0, 5.4))
        for i, t in enumerate(lines_): d.text(190, y - 1.4 - (len(lines_) - 1 - i) * 2.7, t, 5.6, color='#444444')
        d.bus([(UX, back), (188, back)], color=C['ctl'])
        d.text(190, back - 1.2, back_lbl, 5.6, color='#444444')
    ctl(58, 76, ["start, store, addr [64],", "slot [5], d [4], cmp"], 70, "busy, done, err, range")
    ctl(126, 115, ["start, op [3], mode [2],", "addr [64], len [24], slot [5],", "imm0 [8], imm1 [8]"], 138, "done, err")
    ctl(208, 20, ["start, op [3], dst [5],", "sa [5], sb [5], acc"], 218, "done")
    # side-port mux and poly memory
    mux(d, 312, 96, 12, 86, ["side", "port", "mux", "", "one", "owner", "at a", "time"])
    MX = 346
    d.box(MX, 96, 62, 176, "Poly memory (12 KiB)", C['mem'], lines=[
        "32 slots x 32 rows x 96 bit", "row = 8 coefficients x 12 bit", "",
        "row r of slot s:", "  bank = parity(r) = ^r", "  bank address = {s [5], r[4:1] [4]}", "  = 9 bits, 512 rows per bank", "",
        "bank 0, bank 1: 512 x 96 bit,", "  true dual-port block RAM,", "  read data one cycle later", "",
        "raw ports (poly unit): both", "  ports of both banks, 4 rows", "  per cycle, always first", "",
        "side port: 1 row per cycle at any", "  address {s, r} [10]; uses the port", "  of the bank the poly unit leaves", "  idle; s_gnt says if it is free", "",
        "an NTT step's two rows differ in", "  one row bit, so they are always", "  in different banks"], lsize=6.0, lead=2.9)
    # LSU <-> mux
    d.bus([(UX + UW, 80), (306, 80), (306, 104), (312, 104)], bits=108, color=C['data'], num_at=(1, 0.5))
    d.bus([(312, 112), (302, 112), (302, 86), (UX + UW, 86)], bits=96, color=C['data'], num_at=(0, 0.5))
    # Keccak -> mux
    d.bus([(UX + UW, 156), (312, 156)], bits=108, color=C['data'], num_at=(0, 0.5))
    # simple ops through the gap between Keccak and Poly
    d.bus([(188, 176), (312, 176)], bits=108, color=C['data'], num_at=(0, 0.93))
    d.bus([(312, 180), (188, 180)], bits=96, color=C['data'], num_at=(0, 0.07), num_off=(0, 5.6))
    d.text(191, 174.4, "simple ops: en, we, addr [10], wdata [96]", 5.6, color=C['data'])
    d.text(206, 183.6, "rdata [96] (PWRC, PRDC)", 5.6, color=C['data'])
    # mux <-> memory
    d.bus([(324, 120), (MX, 120)], bits=108, color=C['data'], num_at=(0, 0.5))
    d.bus([(MX, 132), (324, 132)], bits=96, color=C['data'], num_at=(0, 0.5))
    d.bus([(MX, 142), (324, 142)], color=C['ctl'])
    d.lines(325.5, 113.6, ["s: en, we,", "addr [10], wd [96]"], 5.0, 2.3, color=C['data'])
    d.text(326, 138.6, "s_rdata [96]", 5.0, color=C['data'])
    d.text(326, 145.6, "s_gnt", 5.0, color=C['ctl'])
    d.lines(298, 190, ["side-port users (one at a time):", "  LSU: write rows (PLOAD), read rows (PSTORE)",
                       "  Keccak: write rows (GENA, NOISE)", "  executor: PZERO, PWRC, PRDC",
                       "s_gnt goes to LSU and Keccak; they wait", "  while the poly unit uses both ports"], 5.6, 2.7, color='#444444')
    # poly <-> memory raw ports
    d.bus([(UX + UW, 234), (MX, 234)], bits=428, color=C['data'], num_at=(0, 0.5))
    d.bus([(MX, 252), (UX + UW, 252)], bits=384, color=C['data'], num_at=(0, 0.5))
    d.lines(295, 222, ["4 raw ports = bank 0 / 1 x port a / b,", "each: en, we, addr [9], wdata [96] = 107"], 5.6, 2.7, color=C['data'])
    d.lines(295, 257.5, ["4 x rdata [96]"], 5.6, 2.7, color=C['data'])
    # AXI
    d.box(330, 36, 78, 50, "AXI mux", C['axi'], lines=[
        "owner: the running memory-side", "instruction (LSU or Keccak); it", "finishes all its transactions before",
        "done. 1 INCR burst in flight,", "<= 16 beats of 64 bits", "",
        "AW: id 5, addr 64, len 8, size 3, burst 2, ...", "W: data 64, strb 8, last   B: resp 2",
        "AR: id 5, addr 64, len 8, ...   R: data 64, resp 2"], lsize=5.8, lead=2.8)
    d.bus([(UX + UW, 44), (330, 44)], bits=64, color=C['axic'], ends='both', num_at=(0, 0.5))
    d.text(UX + UW + 2, 41.6, "AXI (LSU)", 5.6, color=C['axic'])
    d.bus([(UX + UW, 110), (296, 110), (296, 64), (330, 64)], bits=64, color=C['axic'], ends='both', num_at=(2, 0.6))
    d.text(UX + UW + 2, 61.6, "AXI (Keccak)", 5.6, color=C['axic'])
    d.bus([(408, 44), (418, 44)], bits=64, color=C['axic'], ends='end', num_at=(0, 0.5), lw=1.5)
    d.text(418, 51.5, "to crossbar", 5.6, align='right', color=C['axic'])
    d.text(418, 54.3, "(master 2)", 5.6, align='right', color=C['axic'])
    d.legend(10, 284)

# =====================================================================  PAGE 3: poly unit
def page_poly(d):
    d.header("3. Poly unit and poly memory: one butterfly step per cycle across 8 lanes",
             "A step reads rows X and Y (2 x 96 bits = 16 coefficients), forms 8 (a, b) pairs, runs 8 butterflies and writes "
             "both rows back. X and Y are always in different banks, so both reads and both writes happen in the same cycle.")
    d.box(10, 30, 52, 134, None, C['mem'])
    d.text(36, 35, "Poly memory", 8.5, bold=True, align='center')
    d.box(14, 40, 44, 44, "bank 0", '#ffffff', lines=["512 x 96 bit", "rows r with", "parity(r) = 0", "address", "{slot, r[4:1]}"])
    d.box(14, 92, 44, 44, "bank 1", '#ffffff', lines=["512 x 96 bit", "rows r with", "parity(r) = 1", "address", "{slot, r[4:1]}"])
    d.lines(14, 144, ["NTT / INTT step:", "  port a of each bank reads,", "  port b of each bank writes", "the side port uses the idle port"], 6, 2.9)
    d.bus([(58, 56), (82, 56)], bits=96, color=C['data'], num_at=(0, 0.5))
    d.text(60, 61, "row X or Y", 6, color=C['data'])
    d.bus([(58, 108), (82, 108)], bits=96, color=C['data'], num_at=(0, 0.5))
    d.text(60, 113, "row Y or X", 6, color=C['data'])
    mux(d, 82, 40, 22, 84, ["gather", "network", "", "forms 8", "(a, b) pairs", "per layer", "type"], '#f0f7ff')
    d.text(106, 31, "8 lanes, each a [12], b [12] in, a' [12], b' [12] out: 8 x 24 = 192 bits each way", 6.4, bold=True, color=C['data'])
    lx = 116
    for i in range(8):
        y = 34 + i * 15
        d.box(lx, y, 112, 13, None, C['poly'], lw=0.6)
        d.text(lx + 2, y + 4.4, f"lane {i}", 6.6, bold=True)
        d.bus([(104, y + 6), (lx + 14, y + 6)], color=C['data'], lw=1.1)
        d.text(lx + 2, y + 9, "a, b", 5.8)
        d.box(lx + 14, y + 2, 34, 9, None, '#ffffff', lw=0.5, radius=0.5)
        d.text(lx + 31, y + 5.6, "mulmod: t = z * b mod q", 5.6, bold=True, align='center')
        d.text(lx + 31, y + 9, "12 x 12 -> 24 bit, Barrett", 5.2, align='center')
        d.bus([(lx + 48, y + 6.5), (lx + 54, y + 6.5)], color=C['data'], lw=1.1)
        d.box(lx + 54, y + 2, 32, 9, None, '#ffffff', lw=0.5, radius=0.5)
        d.text(lx + 70, y + 5.6, "a + t, a - t  (mod q)", 5.6, bold=True, align='center')
        d.text(lx + 70, y + 9, "INTT: a + b, z * (b - a)", 5.2, align='center')
        d.bus([(lx + 86, y + 6), (230, y + 6)], color=C['data'], lw=1.1)
        d.text(lx + 89, y + 9, "a', b'", 5.8)
    d.box(116, 157, 112, 18, "zeta ROM (128 x 12 bit) and zeta2 ROM for BASEMUL (128 x 12 bit)", '#ffffff', tsize=6.6,
          lines=["8 lookups per cycle, one 7-bit index per lane from the step counter;", "layers m <= 4 share one zeta, m = 5 and 6 use one per pair"])
    d.bus([(172, 157), (172, 153)], bits=96, color=C['data'], num_at=(0, 0.5), num_off=(3, 0))
    d.text(181, 155.4, "8 x zeta [12]", 5.8, color=C['data'])
    mux(d, 230, 40, 22, 84, ["scatter", "network", "", "inverse of", "gather"], '#f0f7ff')
    d.bus([(252, 56), (262, 56), (262, 25), (6, 25), (6, 62), (14, 62)], bits=96, color=C['data'], num_at=(2, 0.5))
    d.text(200, 23.6, "row X' -> port b of its bank", 6, color=C['data'])
    d.bus([(252, 108), (266, 108), (266, 182), (4, 182), (4, 118), (14, 118)], bits=96, color=C['data'], num_at=(2, 0.5), num_off=(0, 5.4))
    d.text(200, 185.6, "row Y' -> port b of its bank", 6, color=C['data'])
    d.box(276, 30, 134, 52, "Sequencer and control", C['ex'], lines=[
        "inputs from the executor: op [3], dst [5], sa [5], sb [5], acc", "",
        "NTT / INTT: 7 layers (m = 0..6), len = 128 >> m, 16 steps each",
        "  m <= 4: X and Y = X + len/8 are different rows; lane i: a = X[i], b = Y[i]",
        "  m = 5 (len 4): X = 2s, Y = 2s+1; lanes 0-3 take pairs (q, q+4) of X,", "    lanes 4-7 those of Y",
        "  m = 6 (len 2): as m = 5 with pairs (0,2), (1,3), (4,6), (5,7)",
        "  INTT last layer folds in 128^-1 = 3303: two cycles per step", "",
        "row scoreboard: 32 busy bits (one per row of the slot); a step", "  waits while X or Y still has a write in flight",
        "tag pipeline (17 stages): valid, basemul, half, layer, X, Y, ...;", "  travels with the data and drives the write-back",
        "write-back 9 cycles after the read (BASEMUL: 17, two passes)"], lsize=6.2, lead=3.0)
    d.box(276, 90, 134, 42, "BASEMUL (Karatsuba): one row = 4 pairs every 2 cycles", C['poly'], tsize=7.5, lines=[
        "reads row r of sa and of sb (same row index, so same bank, both ports)", "  in cycle h = 0",
        "h = 0: lanes 0-3 a0*b0, lanes 4-7 a1*b1",
        "h = 1: lanes 0-3 (a0+a1)*(b0+b1), lanes 4-7 (a1*b1)*zeta2",
        "c0 = a0*b0 + (a1*b1)*zeta2", "c1 = (a0+a1)*(b0+b1) - a0*b0 - a1*b1   (all mod q)",
        "acc = 1: the dst row is read at stage 13 and added before the write (17)",
        "4 multiplications per pair instead of 5", "",
        "PADD / PSUB: one row every 2 cycles (sa and sb share a bank),", "  no multiplier"], lsize=6.2, lead=3.0)
    d.box(10, 192, 196, 88, "Memory organisation: where a coefficient lives", '#ffffff', tsize=8)
    d.lines(14, 203, ["polynomial in slot s (0..31): coefficients c[0..255], 12 bits each, values 0..3328",
                      "row r (0..31) holds c[8r .. 8r+7]; coefficient 8r+i sits in bits [12i+11 : 12i]",
                      "bank of row r = r[4] ^ r[3] ^ r[2] ^ r[1] ^ r[0]   (parity)",
                      "address inside the bank = {s, r[4:1]} (9 bits);  side-port address = {s, r} (10 bits)"], 6.4, 3.3)
    rx, ry = 14, 222
    for i in range(8):
        d.box(rx + i * 23, ry, 23, 9, None, '#fff6c4', lw=0.5, radius=0.2)
        d.text(rx + i * 23 + 11.5, ry + 4, f"c[8r+{7 - i}]", 6, bold=True, align='center')
        d.text(rx + i * 23 + 11.5, ry + 7.3, f"[{12 * (7 - i) + 11}:{12 * (7 - i)}]", 5.6, align='center')
    d.text(rx, ry - 1.5, "one 96-bit row", 6.4, bold=True)
    d.lines(14, 239, ["example: slot 5, row 19 (coefficients 152..159): parity(10011) = 1, so bank 1,",
                      "  address {00101, 1001} = 89",
                      "",
                      "the driver keeps every polynomial of a KEM operation in its own slot (32 slots);",
                      "GENA of the next matrix entry writes a different slot (two slots alternate)",
                      "while BASEMUL uses the current one"], 6.4, 3.3)
    d.box(214, 192, 196, 88, "Lane arithmetic (all mod q = 3329)", '#ffffff', tsize=8)
    d.lines(218, 203, ["mulmod: n = a * b (24 bit); qe = (n * M) >> 28 with M = floor(2^28 / q) = 80635",
                       "  r = n - qe * q (13 bit; qe * q as shifts, q = 2^11 + 2^10 + 2^8 + 1); if r >= q: r = r - q",
                       "  5 pipeline stages, one result per cycle, placed in DSP slices (no reset)",
                       "add_q(a, b) = a + b, minus q if >= q;   sub_q(a, b) = a - b, plus q if negative",
                       "NTT (Cooley-Tukey):       a' = a + z*b,       b' = a - z*b",
                       "INTT (Gentleman-Sande):   a' = a + b,         b' = z*(b - a)",
                       "INTT last layer:          a' = 3303*(a + b),  b' = (zeta[1]*3303)*(b - a)",
                       "every result equals the C reference (mlkem.c) bit for bit, inputs up to 4095",
                       "",
                       "throughput: 8 butterflies per cycle; an NTT is 7 layers x 128 = 896 butterflies",
                       "NTT 124 cycles = 112 issue cycles + pipeline fill and scoreboard waits"], 6.4, 3.3)

# =====================================================================  PAGE 4: Keccak, LSU, encoding
def page_kec(d):
    d.header("4. Keccak unit, load/store unit and the instruction format",
             "Hashing and sampling run on the memory side, in parallel with the poly unit. Every byte stream is 64 bits wide "
             "and moves up to 8 bytes per cycle.")
    d.box(10, 24, 272, 118, None, C['kec'], stroke='#6b3fa0', lw=1)
    d.text(146, 29.5, "Keccak unit (mlkem_cop_keccak)", 9, bold=True, align='center', color='#6b3fa0')
    d.box(16, 40, 46, 26, "rd stream", '#ffffff', tsize=7.5, lines=["AXI AR / R, 64-bit beats", "16-byte buffer", "any byte alignment"])
    d.bus([(4, 56), (16, 56)], bits=64, color=C['axic'], num_at=(0, 0.5))
    d.text(4, 60.2, "AXI R", 5.6, color=C['axic'])
    d.box(84, 40, 72, 52, "Keccak-f[1600] core", '#ffffff', tsize=7.5, lines=[
        "state: 25 lanes x 64 bit = 1600 bits", "2 rounds per cycle: 12 cycles per", "  permutation (24 rounds)",
        "absorb: XOR bytes at position pos;", "  permute when pos reaches the rate", "squeeze: pad on the first request",
        "  (domain byte at pos, 0x80 at rate-1)", "rate: 136 / 72 / 168 / 136 bytes for", "  SHA3-256 / SHA3-512 / SHAKE128 / 256"])
    d.bus([(62, 50), (84, 50)], bits=64, color=C['data'], num_at=(0, 0.5))
    d.text(63, 53.6, "in_data, in_n [4]", 5.4, color=C['data'])
    d.bus([(84, 62), (62, 62)], bits=4, color=C['ctl'], num_at=(0, 0.5), lw=0.8, num_off=(0, 5.2))
    d.text(63, 66.0, "in_max", 5.4, color=C['ctl'])
    d.box(186, 36, 56, 24, "wr stream", '#ffffff', tsize=7.5, lines=["AXI AW / W / B", "KSQUEEZE output", "done after every B response"])
    d.bus([(156, 46), (186, 46)], bits=64, color=C['data'], num_at=(0, 0.5))
    d.text(158, 49.6, "out_data, out_n [4]", 5.4, color=C['data'])
    d.bus([(242, 52), (288, 52)], bits=64, color=C['axic'], num_at=(0, 0.5))
    d.text(250, 55.6, "AXI W", 5.6, color=C['axic'])
    d.bus([(156, 80), (186, 80)], bits=64, color=C['data'], num_at=(0, 0.5))
    d.text(158, 83.6, "out_data, out_n [4]", 5.4, color=C['data'])
    d.bus([(186, 90), (156, 90)], bits=4, color=C['ctl'], num_at=(0, 0.5), lw=0.8, num_off=(0, 5.2))
    d.text(158, 94.0, "out_take", 5.4, color=C['ctl'])
    d.box(186, 66, 92, 72, "sampler (GENA / NOISE)", '#ffffff', tsize=7.5, lines=[
        "squeeze buffer sb: 128 bits, up to 8 bytes in per cycle", "",
        "GENA, SampleNTT (FIPS 203 Alg. 7), SHAKE128(rho || j || i):", "  6 bytes per cycle = 2 groups of 3 bytes,",
        "  d1 = b0 + 256*(b1 mod 16), d2 = b1/16 + 16*b2", "  -> 4 candidates x 12 bit; keep those < 3329 in order",
        "  -> coefficient buffer cb: 12 x 12 bit", "  -> write a row [96] once 8 are buffered and s_gnt", "",
        "NOISE, PRF + CBD (Alg. 8), SHAKE256(sigma || N):", "  64*eta bytes; 16*eta bits per cycle -> 8 coefficients",
        "  x - y mod q (x, y = bit counts of eta-bit groups)", "  -> 1 row [96] per cycle"], lsize=6.0, lead=2.9)
    d.bus([(278, 120), (290, 120)], bits=108, color=C['data'], num_at=(0, 0.5))
    d.lines(16, 100, ["inputs from the executor:", "  op [3], mode [2], addr [64], len [24],", "  slot [5], imm0 [8] (j or N), imm1 [8] (i or eta)", "",
                      "timing (unit testbench, no bus stalls):", "  GENA 146 cycles per matrix entry", "  NOISE 77 cycles per polynomial (eta 3)",
                      "  with random AXI stalls: 159 / 96"], 6.2, 3.0)
    d.text(279, 123.8, "side port", 5.4, color=C['data'])
    # LSU
    d.box(296, 24, 114, 118, None, C['lsu'], stroke='#b5651d', lw=1)
    d.text(353, 29.5, "LSU (mlkem_cop_lsu)", 9, bold=True, align='center', color='#b5651d')
    d.text(300, 37, "PLOAD (memory -> slot)", 7.2, bold=True)
    def blk(x, y, w, t1, t2):
        d.box(x, y, w, 11, None, '#ffffff', lw=0.5); d.text(x + w / 2, y + 4.4, t1, 6, bold=True, align='center'); d.text(x + w / 2, y + 8.2, t2, 5.4, align='center')
    d.bus([(298, 46), (306, 46)], bits=64, color=C['axic'], num_at=(0, 0.4), num_off=(0, 0))
    blk(306, 40.5, 22, "bit buffer", "192 bit")
    d.bus([(328, 46), (334, 46)], color=C['data'], lw=1.2)
    blk(334, 40.5, 22, "unpack", "8 x d bit (e)")
    d.bus([(356, 46), (362, 46)], color=C['data'], lw=1.2)
    blk(362, 40.5, 30, "Decompress_d", "8 lanes (w)")
    d.bus([(377, 51.5), (377, 60)], bits=96, color=C['data'], num_at=(0, 0.5))
    d.text(380, 59, "row -> side port", 5.6, color=C['data'])
    d.text(300, 70, "PSTORE (slot -> memory)", 7.2, bold=True)
    blk(300, 74, 22, "row [96]", "side port")
    d.bus([(322, 79.5), (328, 79.5)], color=C['data'], lw=1.2)
    blk(328, 74, 30, "Compress_d", "8 lanes, 3 stages")
    d.bus([(358, 79.5), (364, 79.5)], color=C['data'], lw=1.2)
    blk(364, 74, 26, "pack 8 x d bit", "into buffer 192")
    d.bus([(390, 79.5), (408, 79.5)], bits=64, color=C['axic'], num_at=(0, 0.5))
    d.text(395, 84.5, "AXI W", 5.6, color=C['axic'])
    d.lines(300, 95, ["Decompress_d(y) = (y*q + 2^(d-1)) >> d", "Compress_d(x) = ((x << d) + q/2) / q mod 2^d,",
                      "  division as (n * 2580335) >> 33 (exact)", "a row is 8*d bits; 32 rows = 32*d bytes",
                      "AXI: 64-bit beats, <= 16 per burst, no 4 KiB", "  crossing; 8-byte aligned; non-OKAY -> err",
                      "inputs: store, addr [64], slot [5], d [4], cmp", "range flag: d = 12 without cmp and a value >= q"], 6.2, 3.0)
    # encoding
    d.box(10, 148, 400, 134, None, '#ffffff', stroke='#333333', lw=1)
    d.text(14, 154.5, "Instruction format (R-type, custom-0) and the 64-bit descriptor in rs2", 9, bold=True)
    f = [("funct7 = op", 7, "31:25"), ("rs2", 5, "24:20"), ("rs1", 5, "19:15"), ("funct3 = 000", 3, "14:12"), ("rd", 5, "11:7"), ("0001011", 7, "6:0")]
    x0 = 14
    for n, b, r in f:
        w = b * 5.4
        d.box(x0, 158, w, 11, None, '#f3f3f3', lw=0.6, radius=0.2)
        d.text(x0 + w / 2, 162.4, n, 6.4, bold=True, align='center'); d.text(x0 + w / 2, 166.8, f"[{r}]", 5.8, align='center')
        x0 += w
    d.text(190, 162.4, "rs1 value [64]: memory address (PLOAD, PSTORE, KABSORB, KSQUEEZE, GENA rho, NOISE sigma),", 6.4)
    d.text(190, 166.4, "   or the coefficient value for PWRC (bits [11:0])", 6.4)
    dsc = [("len", 24, "63:40"), ("n1", 8, "39:32"), ("n0", 8, "31:24"), ("rsvd", 3, "23:21"), ("cmp", 1, "20"), ("acc", 1, "19"),
           ("d", 4, "18:15"), ("sb", 5, "14:10"), ("sa", 5, "9:5"), ("dst", 5, "4:0")]
    x0 = 14
    for n, b, r in dsc:
        w = max(b * 4.2, 10)
        d.box(x0, 173, w, 11, None, '#eef3e2', lw=0.6, radius=0.2)
        d.text(x0 + w / 2, 177.4, n, 6.4, bold=True, align='center'); d.text(x0 + w / 2, 181.8, f"[{r}]", 5.8, align='center')
        x0 += w
    d.text(x0 + 4, 177.4, "rs2 value = descriptor [64]; slots are 5 bits (0..31),", 6.4)
    d.text(x0 + 4, 181.8, "d = bit width 1..12, n0 / n1 = small parameters", 6.4)
    rows = [("op", "funct7", "operands", "does", "cycles"),
            ("PSYNC", "0x00", "rd", "rd <- status once every earlier instruction has finished", ""),
            ("PSTAT", "0x01", "rd, rs2[1:0]", "rd <- status / busy cycles / executed / killed, at once", ""),
            ("PLOAD", "0x02", "rs1, dst, d, cmp", "dst <- ByteDecode_d(mem[rs1]), optional Decompress_d", ""),
            ("PSTORE", "0x03", "rs1, sa, d, cmp", "mem[rs1] <- ByteEncode_d(sa), optional Compress_d", ""),
            ("KINIT", "0x04", "n1 = mode", "reset sponge: 0 SHA3-256, 1 SHA3-512, 2 SHAKE128, 3 SHAKE256", ""),
            ("KABSORB", "0x05", "rs1, len", "absorb len bytes from mem[rs1]", ""),
            ("KSQUEEZE", "0x06", "rs1, len", "squeeze len bytes to mem[rs1]", ""),
            ("GENA", "0x07", "rs1, dst, n0 = j, n1 = i", "dst <- SampleNTT(SHAKE128(rho || j || i))", "146"),
            ("NOISE", "0x08", "rs1, dst, n0 = N, n1 = eta", "dst <- CBD_eta(SHAKE256(sigma || N))", "77"),
            ("NTT / INTT", "0x09 / 0x0A", "dst", "dst <- NTT(dst) / NTT^-1(dst) incl. 128^-1", "124 / 140"),
            ("BASEMUL", "0x0B", "dst, sa, sb, acc", "dst <- (acc ? dst : 0) + sa o sb (NTT domain)", "81"),
            ("PADD / PSUB", "0x0C / 0x0D", "dst, sa, sb", "dst <- sa +/- sb mod q", "73"),
            ("PZERO", "0x0E", "dst", "dst <- 0", ""),
            ("PWRC / PRDC", "0x10 / 0x11", "dst / sa, n0, rs1 / rd", "debug: write / read one coefficient", "")]
    cw = [24, 20, 40, 106, 18]
    y0 = 191
    for i, r in enumerate(rows):
        xx = 14
        for j, s_ in enumerate(r):
            d.text(xx, y0 + i * 5.7, s_, 6.4 if i else 6.6, bold=(i == 0 or j == 0))
            xx += cw[j]
    d.lines(232, 191, ["Instruction sequence of ML-KEM-768 Encaps (driver mlkem_hw.c):",
                       "  SHA3-256 H(ek), SHA3-512 G(m || H(ek)): KINIT, KABSORB, KSQUEEZE",
                       "  PLOAD t[j] (d = 12)  x 3",
                       "  NOISE y[j] (eta1) and NTT y[j]  x 3",
                       "  NOISE e1[i] (eta2) x 3, NOISE e2 x 1",
                       "  per i (x 3): GENA A[j][i] and BASEMUL acc (x 3), INTT u[i], PADD e1[i]",
                       "     (GENA alternates two slots, so it overlaps BASEMUL)",
                       "  BASEMUL acc t[j] * y[j] x 3, INTT v, PADD e2",
                       "  PLOAD m (d = 1, Decompress_1), PADD",
                       "  PSTORE u[i] (d = 10, Compress) x 3, PSTORE v (d = 4, Compress)",
                       "  PSYNC: CVA6 waits here for the result",
                       "",
                       "CVA6 queues all of these without waiting; only PSYNC, PSTAT",
                       "and PRDC return a value to rd.",
                       "Measured on the whole system (ML-KEM-768): KeyGen 5,013,",
                       "  Encaps 4,548, Decaps 7,984 cycles"], 6.4, 3.3)

out = sys.argv[1]
c = canvas.Canvas(out, pagesize=(PW, PH))
c.setTitle("CVA6 + ML-KEM co-processor: architecture")
for n, fn in enumerate([page_system, page_cop, page_poly, page_kec], 1):
    d = D(c); fn(d); d.footer(n, TOTAL); c.showPage()
c.save()
