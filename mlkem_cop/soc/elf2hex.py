#!/usr/bin/env python3
"""Memory image of a program for the ML-KEM SoC (mlkem_soc_bram InitFile).

Usage: elf2hex.py <program.elf> <out.hex> [mem_bytes]

Writes one 64-bit little-endian word per line in hex ($readmemh format), word 0
at 0x8000_0000, covering every loadable section (gaps zero). Fails if the image
plus the stack the start-up code places above _end (128 KiB, crt.S STKSHIFT)
does not fit in mem_bytes (default 256 KiB).
"""
import subprocess, sys, tempfile, os

BASE = 0x8000_0000
STACK = 1 << 17

def main():
    elf, out = sys.argv[1], sys.argv[2]
    mem_bytes = int(sys.argv[3], 0) if len(sys.argv) > 3 else 256 * 1024
    with tempfile.TemporaryDirectory() as d:
        b = os.path.join(d, "img.bin")
        subprocess.run(["riscv64-unknown-elf-objcopy", "-O", "binary", elf, b], check=True)
        img = open(b, "rb").read()
        nm = subprocess.run(["riscv64-unknown-elf-nm", elf], check=True,
                            capture_output=True, text=True).stdout
    end = next(int(l.split()[0], 16) for l in nm.splitlines() if l.split()[-1] == "_end")
    need = ((end + 63) & ~63) + STACK - BASE
    if need > mem_bytes or len(img) > mem_bytes:
        sys.exit(f"program needs {need} bytes, memory has {mem_bytes}")
    img += bytes(-len(img) % 8)
    with open(out, "w") as f:
        for i in range(0, len(img), 8):
            f.write(f"{int.from_bytes(img[i:i+8], 'little'):016x}\n")
    print(f"{out}: {len(img)//8} words, program + stack {need} of {mem_bytes} bytes")

if __name__ == "__main__":
    main()
