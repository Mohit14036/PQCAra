#!/usr/bin/env python3
"""Make the NTT input and expected output for the Vivado demo testbench.

The expected output is computed with a Python copy of the Kyber reference
ntt() (ref/ntt.c), using the zetas table read from ntt_fwd.v, so the demo
compares the hardware against the reference algorithm.
Writes ntt_in.mem and ntt_expected.mem: 256 lines, one 16-bit hex value each.
"""
import os, re

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.join(HERE, "..", "..", "..", "src", "pqc", "ntt_fwd.v")
Q, QINV = 3329, -3327

def s16(x):
    x &= 0xFFFF
    return x - 0x10000 if x & 0x8000 else x

def montgomery_reduce(a):          # ref/reduce.c
    t = s16(a * QINV)
    return s16((a - t * Q) >> 16)

def fqmul(a, b):
    return montgomery_reduce(a * b)

zetas = [0] * 128
for k, v in re.findall(r"zetas\[(\d+)\]\s*=\s*(-?\d+)", open(SRC).read()):
    zetas[int(k)] = int(v)

def ntt(r):                         # ref/ntt.c, unchanged loop structure
    r = list(r); k = 1; length = 128
    while length >= 2:
        start = 0
        while start < 256:
            zeta = zetas[k]; k += 1
            for j in range(start, start + length):
                t = fqmul(zeta, r[j + length])
                r[j + length] = s16(r[j] - t)
                r[j] = s16(r[j] + t)
            start = j + length + 1
        length >>= 1
    return r

inp = [(7 * i + 1) % Q for i in range(256)]   # demo input polynomial
out = ntt(inp)
for name, vals in (("ntt_in.mem", inp), ("ntt_expected.mem", out)):
    with open(os.path.join(HERE, name), "w") as f:
        f.write("\n".join(f"{v & 0xFFFF:04x}" for v in vals) + "\n")
print("input  r[0..7] =", inp[:8])
print("output r[0..7] =", out[:8])
