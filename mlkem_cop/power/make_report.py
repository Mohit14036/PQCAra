#!/usr/bin/env python3
"""Report: ML-KEM SoC with on-chip memory, power from switching activity, GOPS and
energy, and a comparison with published designs.

Usage: make_report.py <metrics.json> <out.pdf> [pwropt.json]
"""
import json
import sys
from reportlab.lib import colors
from reportlab.lib.pagesizes import A4
from reportlab.lib.styles import getSampleStyleSheet, ParagraphStyle
from reportlab.lib.units import mm
from reportlab.platypus import SimpleDocTemplate, Paragraph, Spacer, Table, TableStyle, KeepTogether

ss = getSampleStyleSheet()
B = ParagraphStyle('b', parent=ss['BodyText'], fontSize=8.6, leading=11)
S = ParagraphStyle('s', parent=B, fontSize=7.2, leading=9)
C = ParagraphStyle('c', parent=B, fontSize=7.4, leading=9)
CH = ParagraphStyle('ch', parent=C, fontName='Helvetica-Bold')
H1 = ParagraphStyle('h1', parent=ss['Heading1'], fontSize=14, leading=17)
H2 = ParagraphStyle('h2', parent=ss['Heading2'], fontSize=10.5, leading=13, spaceBefore=8)

# Op counts per KEM operation (power/metrics.py): K = 2, 3, 4.
OPS = {2: (15360, 21376, 32000), 3: (26496, 33920, 48384), 4: (39936, 48768, 67072)}
# SoC cycles (Verilator model of the SoC running power_bench, warm caches).
CYC = {2: (3280, 2985, 5671), 3: (5059, 4545, 7982), 4: (7277, 6642, 11088)}


def tbl(rows, widths, head=1, zebra=True):
    data = [[Paragraph(str(c), CH if r < head else C) for c in row] for r, row in enumerate(rows)]
    t = Table(data, colWidths=[w * mm for w in widths], repeatRows=head)
    st = [('GRID', (0, 0), (-1, -1), 0.4, colors.HexColor('#888888')),
          ('BACKGROUND', (0, 0), (-1, head - 1), colors.HexColor('#e4e4e4')),
          ('VALIGN', (0, 0), (-1, -1), 'MIDDLE'),
          ('TOPPADDING', (0, 0), (-1, -1), 1.5), ('BOTTOMPADDING', (0, 0), (-1, -1), 1.5)]
    t.setStyle(TableStyle(st))
    return t


def f(x, d=1):
    return ('{:,.%df}' % d).format(x)


def main():
    m = json.load(open(sys.argv[1]))
    out = sys.argv[2]
    po = json.load(open(sys.argv[3])) if len(sys.argv) > 3 else None
    a7, u = m['a7_25'], m['u250_66.7']
    W = ('keygen', 'encaps', 'decaps')
    s = []
    s.append(Paragraph("ML-KEM SoC with on-chip memory: power, energy and GOPS", H1))
    s.append(Paragraph("CVA6 + ML-KEM co-processor + 256 KiB BRAM, Vivado 2022.2, power from ML-KEM switching activity. "
                       "15 Dec 2026.", S))
    s.append(Spacer(1, 4))

    s.append(Paragraph("1. Summary", H2))
    for t in [
        "A complete system on chip: CVA6, the co-processor, an AXI4 crossbar, 256 KiB of on-chip BRAM holding program, data "
        "and stack, and a UART. ML-KEM-768 runs entirely from the BRAM (no external memory). It meets timing at 25 MHz on "
        "the Artix-7 200T and at 66.7 MHz on the Alveo U250.",
        "Power is not a vectorless guess here: the SoC's Verilator model records the switching activity (SAIF) of every "
        "register while KeyGen, Encaps and Decaps run, and Vivado computes the power of the routed design from it.",
        "ML-KEM-768 on the Artix-7 at 25 MHz: about 0.38 W in total, of which 0.13 W is the device's static power. "
        "Energy 77 / 70 / 118 µJ for KeyGen / Encaps / Decaps; 4,942 / 5,501 / 3,132 operations per second.",
        "Arithmetic throughput 0.13 to 0.19 GOPS at 25 MHz and 0.35 to 0.50 GOPS at 66.7 MHz (modular operations of the "
        "polynomial arithmetic, defined in section 4); the 8 lanes peak at 24 operations per cycle, 0.6 and 1.6 GOPS.",
        "Against published designs: fewer cycles than all of them; about 7.5 to 13 times less energy than Cortex-M4 "
        "software; 11 to 25 times more energy than the 28 nm ASIC VPQC, which is the expected FPGA-against-ASIC gap "
        "(static power of a large FPGA alone is 0.13 W on Artix-7, four times VPQC's whole 32 mW).",
    ] + (["power_opt_design (section 6) meets timing too and cuts the vectorless estimate by 5 % (0.451 to 0.427 W), but under the "
          "real ML-KEM activity the power is unchanged (0.384 W for Encaps)."] if po else []):
        s.append(Paragraph("• " + t, B))

    s.append(Paragraph("2. Implementation of the SoC", H2))
    s.append(tbl([
        ["Device", "Clock", "Timing (setup / hold slack)", "LUTs", "FFs", "DSPs", "BRAM tiles",
         "Power, vectorless", "Power, ML-KEM SAIF (Encaps)"],
        ["Artix-7 200T (xc7a200t-1)", "25 MHz", "met, +0.008 / +0.070 ns", "81,051 (60.6 %)", "37,082", "67",
         "97 (26.6 %)", "0.451 W (0.323 dyn.)", "0.384 W (0.256 dyn.)"],
        ["Alveo U250 (xcu250)", "66.7 MHz", "met, +0.157 / +0.021 ns", "78,097 (4.5 %)", "37,079", "67",
         "96 (3.6 %)", "3.662 W (0.705 dyn.)", "3.459 W (0.505 dyn.)"],
    ], [27, 13, 26, 21, 13, 10, 17, 23, 28]))
    s.append(Paragraph("The BRAM tiles include the 256 KiB memory (64 RAMB36), the caches of CVA6 and the poly memory. "
                       "Out-of-context implementation, memory initialised with the benchmark program.", S))

    s.append(Paragraph("3. Power from switching activity", H2))
    s.append(Paragraph(
        "Method. power_bench (sw/apps) runs KeyGen, Encaps and Decaps of ML-KEM-768 back to back from BRAM and prints the "
        "cycle window of each. The SoC model (Verilator 5.050) is rerun once per window with SAIF tracing, with the time "
        "stamps of the target clock (40 ns or 15 ns). power/saif_remap.py renames the scopes to the netlist's names (Vivado "
        "joins generate blocks with dots) and writes the activity of each RTL register bit also under the name of the "
        "register's output net, which synthesis often renames. read_saif then annotates 18.5k nets directly (all "
        "co-processor and memory registers whose names survive synthesis, 14.2k of the 42k sequential cells); Vivado "
        "propagates the activity through the logic in between. The remaining registers are mostly CVA6 struct fields "
        "renamed by synthesis; they get propagated activity.", B))
    rows = [["Window", "Cycles", "Total (W)", "Dynamic", "Co-processor", "of it: Keccak", "poly unit", "LSU",
             "CVA6", "BRAM"]]
    hier = {
        'a7': {'keygen': (0.378, 0.250, 0.167, 0.134, 0.024, 0.006, 0.078, 0.003),
               'encaps': (0.384, 0.256, 0.178, 0.140, 0.027, 0.006, 0.072, 0.003),
               'decaps': (0.369, 0.241, 0.148, 0.115, 0.025, 0.005, 0.084, 0.006),
               'whole loop': (0.376, 0.248, 0.162, 0.128, 0.025, 0.006, 0.079, 0.004)},
        'u250': {'keygen': (3.482, 0.527, 0.286, 0.230, 0.039, 0.008, 0.222, 0.014),
                 'encaps': (3.459, 0.505, 0.305, 0.239, 0.048, 0.008, 0.181, 0.014),
                 'decaps': (3.437, 0.483, 0.258, 0.199, 0.042, 0.008, 0.205, 0.014),
                 'whole loop': (3.460, 0.506, 0.279, 0.219, 0.043, 0.008, 0.207, 0.014)}}
    cyc = {'keygen': 5059, 'encaps': 4545, 'decaps': 7982, 'whole loop': 70142}
    for dev, lab in (('a7', 'Artix-7, 25 MHz'), ('u250', 'U250, 66.7 MHz')):
        rows.append([lab, "", "", "", "", "", "", "", "", ""])
        for w, v in hier[dev].items():
            rows.append([w, f(cyc[w], 0)] + ['%.3f' % x for x in v])
    t = tbl(rows, [30, 18, 18, 18, 24, 22, 18, 14, 16, 14])
    t.setStyle(TableStyle([('SPAN', (0, 1), (-1, 1)), ('SPAN', (0, 6), (-1, 6)),
                           ('BACKGROUND', (0, 1), (-1, 1), colors.HexColor('#f3f3f3')),
                           ('BACKGROUND', (0, 6), (-1, 6), colors.HexColor('#f3f3f3'))]))
    s.append(t)
    s.append(Paragraph(
        "Dynamic power per block (W) from the hierarchical report. Static power: 0.128 W (Artix-7), 2.95 W (U250, a "
        "large data-centre device of which this design uses 4.5 %). The Keccak unit is the largest consumer: its "
        "1600-bit state and two rounds of θρπχι logic switch on every cycle of a permutation, and its datapath is wide. "
        "\"Whole loop\" covers four rounds of KeyGen, Encaps and Decaps (70,142 cycles).", S))

    s.append(Paragraph("4. Throughput, GOPS and energy (ML-KEM-768)", H2))
    s.append(Paragraph(
        "Operations counted: the modular additions, subtractions and multiplications of the polynomial arithmetic "
        "(NTT 2,688 = 896 butterflies × 3; INTT 2,944; one polynomial base multiplication 896; polynomial add or "
        "subtract 256). That is 26,496 / 33,920 / 48,384 operations for KeyGen / Encaps / Decaps at K = 3. Keccak, "
        "sampling and (de)compression are not counted, so the GOPS figures are a lower bound of the work done. "
        "GOPS = operations / time; GOPS/W uses total on-chip power.", B))
    rows = [["Device, clock", "Operation", "Time (µs)", "Ops/s", "GOPS", "Peak GOPS", "GOPS/W",
             "Energy total (µJ)", "Energy dynamic (µJ)", "Co-processor energy (µJ)"]]
    for lab, r in (("Artix-7, 25 MHz", a7), ("U250, 66.7 MHz", u)):
        for i, w in enumerate(W):
            x = r[w]
            rows.append([lab if i == 0 else "", w, f(x['us']), f(x['ops_per_s'], 0), '%.3f' % x['gops'],
                         '%.2f' % r['peak_gops'] if i == 0 else "", '%.3f' % x['gops_per_w'], f(x['uj_total']),
                         f(x['uj_dynamic']), f(x['uj_cop'])])
    s.append(tbl(rows, [26, 18, 16, 16, 14, 16, 16, 24, 24, 26]))
    s.append(Paragraph(
        "Encaps + Decaps pairs per second: %s (Artix-7) and %s (U250). The difference between achieved and peak GOPS is the "
        "time the lanes wait for Keccak, sampling, loads and stores and for CVA6: the poly unit is busy about 43 %% of "
        "the Encaps time (SAIF of the lane-issue signal)." % (f(a7['kem_pairs_per_s'], 0), f(u['kem_pairs_per_s'], 0)), S))

    s.append(Paragraph("5. Comparison with published designs", H2))
    # energy at K = 2 and 4 for this work: cycles of that K at the K = 3 power of the same window (estimate)
    pa7 = {w: hier['a7'][w][0] for w in W}

    def e_this(k):
        return ' / '.join(f(CYC[k][i] / 25e6 * pa7[w] * 1e6) for i, w in enumerate(W))

    def g_this(k, mhz=25.0):
        return ' / '.join('%.2f' % (OPS[k][i] / (CYC[k][i] / (mhz * 1e6)) / 1e9) for i in range(3))

    def gw(k, energies):
        return ' / '.join('%.1f' % (OPS[k][i] / (e * 1e-6) / 1e9) for i, e in enumerate(energies))

    vp512, vp1024 = (1.97, 4.12, 6.71), (4.69, 7.94, 11.63)
    sa512, sa1024 = (5.97, 9.37, 11.25), (12.27, 16.3, 19.76)
    m4512, m41024 = (447.06, 607.54, 626.65), (1089.61, 1317.89, 1346.18)
    t_vp512, t_vp1024 = (61.9, 153.0, 266.6), (132.3, 271.9, 454.9)
    t_sa512, t_sa1024 = (1035.0, 1829.1, 1976.5), (2063.2, 3103.7, 3346.9)

    def gt(k, times):
        return ' / '.join('%.2f' % (OPS[k][i] / (t * 1e-6) / 1e9) for i, t in enumerate(times))

    def e_this_gw(k):
        return ' / '.join('%.2f' % (OPS[k][i] / (CYC[k][i] / 25e6 * pa7[w]) / 1e9) for i, w in enumerate(W))

    rows = [["Design", "Platform", "Clock", "Power", "Level", "Cycles KeyGen / Encaps / Decaps",
             "Energy (µJ) K / E / D", "GOPS K / E / D", "GOPS/W K / E / D"]]
    rows += [
        ["This work (CVA6 + co-processor + BRAM)", "Artix-7 200T FPGA", "25 MHz", "0.37–0.38 W", "512",
         ' / '.join(f(c, 0) for c in CYC[2]), e_this(2) + " *", g_this(2), e_this_gw(2) + " *"],
        ["", "", "", "", "768", ' / '.join(f(c, 0) for c in CYC[3]), e_this(3), g_this(3), e_this_gw(3)],
        ["", "", "", "", "1024", ' / '.join(f(c, 0) for c in CYC[4]), e_this(4) + " *", g_this(4), e_this_gw(4) + " *"],
        ["This work", "Alveo U250 FPGA", "66.7 MHz", "3.44–3.48 W (2.95 static)", "768",
         ' / '.join(f(c, 0) for c in CYC[3]),
         ' / '.join(f(u[w]['uj_total']) for w in W), g_this(3, 66.667),
         ' / '.join('%.2f' % u[w]['gops_per_w'] for w in W)],
        ["VPQC, IEEE TCSI 2020 (SCR1 + vector unit)", "TSMC 28 nm ASIC", "300 MHz", "32.12 mW", "512",
         "18,556 / 45,886 / 79,989", ' / '.join(str(e) for e in vp512), gt(2, t_vp512), gw(2, vp512)],
        ["", "", "", "", "1024", "39,689 / 81,569 / 136,475", ' / '.join(str(e) for e in vp1024), gt(4, t_vp1024),
         gw(4, vp1024)],
        ["Sapphire (RISC-V + crypto core), as quoted by VPQC", "40 nm ASIC", "72 MHz", "8 mW", "512",
         "74,519 / 131,698 / 142,309", ' / '.join(str(e) for e in sa512), gt(2, t_sa512), gw(2, sa512)],
        ["", "", "", "", "1024", "148,547 / 223,469 / 240,977", ' / '.join(str(e) for e in sa1024), gt(4, t_sa1024),
         gw(4, sa1024)],
        ["Cortex-M4 software, as quoted by VPQC", "MCU", "–", "–", "512", "468,578 / 594,543 / 552,657",
         ' / '.join(str(e) for e in m4512), "–", gw(2, m4512)],
        ["", "", "", "", "1024", "1,435,115 / 1,621,450 / 1,542,876", ' / '.join(str(e) for e in m41024), "–",
         gw(4, m41024)],
        ["Xing & Li, TCHES 2021 (Kyber hardware, no CPU)", "Artix-7 FPGA", "≈161 MHz", "not reported", "768",
         "6,316 / 7,925 / 10,049", "–", gt(3, (39.2, 49.1, 62.3)), "–"],
        ["Ara + PQC unit (this project, main branch)", "simulation", "–", "–", "768", "30,630 / 30,856 / 41,250",
         "–", "–", "–"],
    ]
    t = tbl(rows, [42, 22, 15, 20, 12, 38, 32, 28, 28])
    t.setStyle(TableStyle([('SPAN', (0, 1), (0, 3)), ('SPAN', (1, 1), (1, 3)), ('SPAN', (2, 1), (2, 3)),
                           ('SPAN', (3, 1), (3, 3)),
                           ('SPAN', (0, 5), (0, 6)), ('SPAN', (1, 5), (1, 6)), ('SPAN', (2, 5), (2, 6)),
                           ('SPAN', (3, 5), (3, 6)),
                           ('SPAN', (0, 7), (0, 8)), ('SPAN', (1, 7), (1, 8)), ('SPAN', (2, 7), (2, 8)),
                           ('SPAN', (3, 7), (3, 8)),
                           ('SPAN', (0, 9), (0, 10)), ('SPAN', (1, 9), (1, 10)), ('SPAN', (2, 9), (2, 10)),
                           ('SPAN', (3, 9), (3, 10)),
                           ('BACKGROUND', (0, 1), (-1, 4), colors.HexColor('#eef4fb'))]))
    s.append(t)
    s.append(Paragraph(
        "Level: 512 / 768 / 1024 = ML-KEM (Kyber) security level, K = 2 / 3 / 4. GOPS and GOPS/W of the other designs "
        "are computed here from their published times and energies with the same operation count as this work, so all "
        "rows use one definition. Energies of other works from VPQC Table X; cycles and times from the papers "
        "(VPQC Tables VIII–X; Xing & Li Table 6, clock from their 6.2 ns critical path). "
        "* This work at levels 512 and 1024: measured cycles of the SoC at that level times the power measured at "
        "768 for the same window (an estimate; the activity per cycle is the same kind of work).", S))
    s.append(Paragraph(
        "Reading the table. Cycles: this work needs the fewest at every level (5.5 to 15 times fewer than VPQC). "
        "Energy: an FPGA spends much more energy per operation than an ASIC (programmable routing, LUTs instead of "
        "gates, and a static power that alone is 4 times VPQC's total power), so the 28 nm VPQC uses 11 to 25 times "
        "less energy per KEM operation and Sapphire 5 to 9 times less. Against software on a Cortex-M4 this design "
        "uses 7.5 to 13 times less energy. GOPS: at only 25 MHz the SoC exceeds VPQC's 300 MHz throughput for Encaps "
        "and Decaps and reaches about half of it for KeyGen; at 66.7 MHz it is ahead in all three.", B))

    if po:
        s.append(Paragraph("6. Power-optimised implementation (power_opt_design)", H2))
        s.append(tbl(po['rows'], po['widths']))
        s.append(Paragraph(po['note'], S))

    s.append(Paragraph("%d. Caveats" % (7 if po else 6), H2))
    for t in [
        "FPGA power is Vivado's estimate (confidence level from the report), here driven by simulated activity; it is not "
        "a measurement on a board. ASIC numbers of other works come from their own estimates or measurements.",
        "Activity is annotated on 12 % of the nets (all registers whose names survive synthesis); the logic between "
        "them gets propagated activity. Glitches are not modelled by SAIF annotation.",
        "Algorithm versions differ: VPQC and Sapphire implement Kyber round 2, Xing & Li round 3, this work FIPS 203 "
        "ML-KEM. This work's cycles and energy include the CVA6 host and the memory system; Xing & Li has no CPU.",
        "The U250 is a 16 nm data-centre card whose static power (2.95 W) dominates; its energy figures say little "
        "about the design and are given for completeness.",
    ]:
        s.append(Paragraph("• " + t, B))

    doc = SimpleDocTemplate(out, pagesize=(A4[1], A4[0]), leftMargin=12 * mm, rightMargin=12 * mm,
                            topMargin=11 * mm, bottomMargin=11 * mm,
                            title="ML-KEM SoC: power, energy and GOPS")
    doc.build(s)


if __name__ == '__main__':
    main()
