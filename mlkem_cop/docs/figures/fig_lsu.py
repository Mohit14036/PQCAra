# Fig.: LSU pipelines (mlkem_cop_lsu.sv) and the instruction / descriptor encoding (mlkem_cop_pkg.sv).
from figlib import GREY, CTL, INK, FILL, gblock, stack
from fig_mul import table


def field_row(f, x, y, fields, scale, h=7, top=True):
    """fields: list of (name, msb, lsb, fill). Draws a register-format bar, msb on the left."""
    cx = x
    for name, msb, lsb, fill in fields:
        w = (msb - lsb + 1) * scale
        f.rect(cx, y, w, h, fill, INK, 0.6)
        f.text(cx + w / 2, y + h / 2 + 1.1, name, 6.0 if w > 8 else 5.2, 'SansB' if fill != '#ffffff' else 'Sans')
        if top and msb - lsb >= 2:
            f.text(cx + 0.6, y - 1.0, str(msb), 4.8, 'Sans', 'l', GREY)
            if msb != lsb: f.text(cx + w - 0.6, y - 1.0, str(lsb), 4.8, 'Sans', 'r', GREY)
        cx += w


def fig_lsu(f, n):
    # ---------------------------------------------------------------- (a) PLOAD
    f.text(14, 20, "(a)", 9, 'SerifB', 'l')
    f.text(24, 20, "PLOAD: ByteDecode_d and Decompress_d, one row per cycle", 7.2, 'SansB', 'l', '#333333')
    y = 30
    f.text(14, y + 12.4, "AXI R", 6.2, 'Sans', 'l', GREY)
    f.wire([(14, y + 7), (32, y + 7)], bits=64, at=(0, 0.6))
    f.rect(32, y, 9, 14, '#d9d9d9', INK, 0.6)
    f.text(36.5, y - 1.4, "bit buffer", 5.6, 'SansB', 'c')
    f.text(36.5, y + 18, "192 b", 5.2, 'Sans', 'c', GREY)
    f.wire([(41, y + 7), (50, y + 7)], bits=None)
    f.text(45.5, y + 4.6, "8d", 5.6, 'SerifI', 'c')
    stack(f, 50, y, 32, 14, k=3, d=1.4)
    f.text(66, y + 5.8, "unpack  ×8", 6.4, 'SansB')
    f.text(66, y + 10.0, "d-bit fields", 5.2, 'Sans', 'c', GREY)
    f.wire([(82, y + 7), (88, y + 7)], bits=None)
    f.stage_bar(88, y - 2, y + 16, "e")
    f.wire([(89.6, y + 7), (96, y + 7)], bits=None)
    stack(f, 96, y, 46, 14, k=3, d=1.4)
    f.text(119, y + 5.8, "Decompress_d  ×8", 6.4, 'SansB')
    f.text(119, y + 10.0, "(y·q + 2^(d−1)) >> d", 5.6, 'SerifI', 'c', GREY)
    f.wire([(142, y + 7), (148, y + 7)], bits=None)
    f.stage_bar(148, y - 2, y + 16, "w")
    f.wire([(149.6, y + 7), (168, y + 7)], bits=96, at=(0, 0.5))
    f.text(169, y + 8, "row → poly memory", 6.0, 'Sans', 'l', GREY)
    f.text(169, y + 11.4, "(side port, 8 × 12 b)", 5.4, 'Sans', 'l', GREY)

    # ---------------------------------------------------------------- (b) PSTORE
    f.text(14, 62, "(b)", 9, 'SerifB', 'l')
    f.text(24, 62, "PSTORE: Compress_d and ByteEncode_d, three-stage pipeline", 7.2, 'SansB', 'l', '#333333')
    y = 72
    f.text(14, y + 12.4, "row", 6.2, 'Sans', 'l', GREY)
    f.wire([(14, y + 7), (26, y + 7)], bits=96, at=(0, 0.6))
    f.stage_bar(26, y - 2, y + 16, "1")
    f.wire([(27.6, y + 7), (34, y + 7)], bits=None)
    stack(f, 34, y, 30, 14, k=3, d=1.4)
    f.text(49, y + 5.8, "n = (x << d) + q/2", 6.0, 'SerifI')
    f.text(49, y + 10.0, "×8", 5.4, 'Sans', 'c', GREY)
    f.wire([(64, y + 7), (70, y + 7)], bits=None)
    f.stage_bar(70, y - 2, y + 16, "2")
    f.wire([(71.6, y + 7), (78, y + 7)], bits=None)
    stack(f, 78, y, 36, 14, k=3, d=1.4)
    f.text(96, y + 5.8, "n · 2 580 335 >> 33", 6.0, 'SerifI')
    f.text(96, y + 10.0, "= n div q (exact), ×8", 5.4, 'Sans', 'c', GREY)
    f.wire([(114, y + 7), (120, y + 7)], bits=None)
    f.stage_bar(120, y - 2, y + 16, "3, 4")
    f.wire([(121.6, y + 7), (128, y + 7)], bits=None)
    stack(f, 128, y, 26, 14, k=3, d=1.4)
    f.text(141, y + 5.8, "mod 2^d, pack", 6.0, 'SansB')
    f.text(141, y + 10.0, "8 × d bits", 5.4, 'Sans', 'c', GREY)
    f.wire([(154, y + 7), (162, y + 7)], bits=None)
    f.text(158, y + 4.6, "8d", 5.6, 'SerifI', 'c')
    f.rect(162, y, 9, 14, '#d9d9d9', INK, 0.6)
    f.text(166.5, y - 1.4, "bit buffer", 5.6, 'SansB', 'c')
    f.text(166.5, y + 18, "192 b", 5.2, 'Sans', 'c', GREY)
    f.wire([(171, y + 7), (186, y + 7)], bits=64, at=(0, 0.5))
    f.text(187, y + 8, "AXI W", 6.2, 'Sans', 'l', GREY)
    f.lines(14, 100, ["d = 1..12 (cmp = 0: plain ByteEncode/Decode_12; ML-KEM-768 uses d = 1, 4, 10, 12).",
                      "AXI: INCR bursts of up to 16 × 64-bit beats, never across 4 KiB. The 64-bit channel limits",
                      "d ≥ 8; below that the poly memory (one row per cycle, 32 rows) is the limit."],
            5.9, 3.1, 'Sans', 'l', GREY)
    # throughput table
    table(f, 200, 26, [("d", 10), ("bytes", 14), ("beats", 13), ("bound", 22)], [
        ["1", "32", "4", "rows (32)"],
        ["4", "128", "16", "rows (32)"],
        ["10", "320", "40", "AXI (40)"],
        ["12", "384", "48", "AXI (48)"],
    ], size=6.0, rh=4.8)
    f.text(229.5, 52.6, "cycles per polynomial ≈ max(beats, 32)", 5.4, 'Sans', 'c', GREY)

    # ---------------------------------------------------------------- (c) instruction format
    f.text(14, 118, "(c)", 9, 'SerifB', 'l')
    f.text(24, 118, "Instruction word (R-type, custom-0) and descriptor in rs2", 7.2, 'SansB', 'l', '#333333')
    field_row(f, 24, 126, [("funct7 = op", 31, 25, '#e4e4e4'), ("rs2", 24, 20, '#ffffff'),
                           ("rs1", 19, 15, '#ffffff'), ("000", 14, 12, '#ffffff'), ("rd", 11, 7, '#ffffff'),
                           ("0001011", 6, 0, '#e4e4e4')], scale=3.6)
    f.text(24 + 32 * 3.6 + 3, 131, "32-bit instruction", 5.8, 'Sans', 'l', GREY)
    f.text(24, 139.6, "rs1: memory address (64 b) or a data value;  rd: status for PSYNC / PSTAT / PRDC", 5.8,
           'Sans', 'l', GREY)
    field_row(f, 24, 148, [("len", 63, 40, '#f2f2f2'), ("n1", 39, 32, '#ffffff'), ("n0", 31, 24, '#ffffff'),
                           ("–", 23, 21, '#f2f2f2'), ("C", 20, 20, '#ffffff'), ("A", 19, 19, '#ffffff'),
                           ("d", 18, 15, '#ffffff'), ("sb", 14, 10, '#e4e4e4'), ("sa", 9, 5, '#e4e4e4'),
                           ("dst", 4, 0, '#e4e4e4')], scale=1.95)
    f.text(24 + 64 * 1.95 + 3, 153, "rs2 descriptor", 5.8, 'Sans', 'l', GREY)
    f.lines(24, 162, ["len: Keccak byte count;  n0, n1: nonce / matrix indices / η / Keccak mode;",
                      "d: bit width of pack/compress;  A = acc (bit 19): accumulate;  C = cmp (bit 20): (de)compress;",
                      "dst, sa, sb: polynomial slots 0..31."], 5.8, 3.0, 'Sans', 'l', GREY)

    # ---------------------------------------------------------------- (d) operations
    f.text(170, 118, "(d)", 9, 'SerifB', 'l')
    f.text(180, 118, "Operations (funct7) and the unit that runs them", 7.2, 'SansB', 'l', '#333333')
    rows = [["0x00", "PSYNC", "front end", "wait, rd ← status"], ["0x01", "PSTAT", "front end", "rd ← counter"],
            ["0x02", "PLOAD", "LSU", "dst ← Decode(mem)"], ["0x03", "PSTORE", "LSU", "mem ← Encode(sa)"],
            ["0x04–06", "KINIT/ABSORB/SQZ", "Keccak", "hash, XOF"],
            ["0x07", "GENA", "Keccak", "dst ← SampleNTT"], ["0x08", "NOISE", "Keccak", "dst ← CBD_η"],
            ["0x09/0A", "NTT / INTT", "poly", "dst in place"], ["0x0B", "BASEMUL", "poly", "dst (+)= sa · sb"],
            ["0x0C/0D", "PADD / PSUB", "poly", "dst ← sa ± sb"], ["0x0E", "PZERO", "executor", "dst ← 0"],
            ["0x10/11", "PWRC / PRDC", "executor", "debug access"]]
    table(f, 172, 123, [("funct7", 16), ("op", 30), ("unit", 18), ("effect", 40)], rows, size=5.8, rh=4.4)

    f.caption(n, "Load/store unit and programming interface. (a), (b) PLOAD and PSTORE move one row of eight "
                 "coefficients per cycle between the 64-bit AXI stream and the poly memory, with the FIPS 203 "
                 "encoding, decoding and (de)compression done in eight lanes. (c) Every co-processor "
                 "instruction is an R-type custom-0 word; rs2 carries a packed descriptor. (d) Operation codes.",
              y=187)
