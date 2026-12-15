#!/usr/bin/env python3
"""Convert a RISC-V ELF program into an L2 memory image for the Vivado testbench.

Usage: elf2mem.py <program.elf> <out.mem> [word_bytes=8] [base=0x80000000]

Every loadable segment (PT_LOAD) is written as 64-bit words, one per line:
    <word index, hex> <word value, hex>
where word index = (address - base) / word_bytes. tb_ara_vivado.sv reads this
file and writes each word into the L2 memory before the processor starts, which
replaces the C ELF loader used by the QuestaSim / Verilator testbenches.
"""
import struct
import sys


def main():
    elf, out = sys.argv[1], sys.argv[2]
    wb = int(sys.argv[3]) if len(sys.argv) > 3 else 8
    base = int(sys.argv[4], 0) if len(sys.argv) > 4 else 0x80000000
    data = open(elf, "rb").read()
    if data[:4] != b"\x7fELF" or data[4] != 2:
        sys.exit("not a 64-bit ELF file")
    e_phoff, = struct.unpack_from("<Q", data, 0x20)
    e_phentsize, e_phnum = struct.unpack_from("<HH", data, 0x36)
    words = {}
    for i in range(e_phnum):
        p_type, _flags, p_offset, _vaddr, p_paddr, p_filesz, p_memsz, _align = \
            struct.unpack_from("<IIQQQQQQ", data, e_phoff + i * e_phentsize)
        if p_type != 1 or p_memsz == 0:          # PT_LOAD only
            continue
        seg = data[p_offset:p_offset + p_filesz] + bytes(p_memsz - p_filesz)
        for k in range(len(seg)):
            a = p_paddr + k - base
            w, b = divmod(a, wb)
            words[w] = words.get(w, 0) | (seg[k] << (8 * b))
    with open(out, "w") as f:
        for w in sorted(words):
            f.write(f"{w:x} {words[w]:0{2 * wb}x}\n")
    print(f"{out}: {len(words)} words of {wb} bytes")


if __name__ == "__main__":
    main()
