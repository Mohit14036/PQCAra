#!/usr/bin/env python3
"""Inputs and expected outputs for the PQC-unit demo (tb_vfu_pqc_demo.sv).

The demo runs the first steps of ML-KEM-768 KeyGen through the PQC unit:
    1. VPQC_SHA3_512_33   (rho, sigma) = G(d || 3)
    2. VPQC_SHAKE128_XOF  840 bytes = SHAKE128(rho || 0 || 0)        (matrix entry A[0][0])
    3. VPQC_REJ           A[0][0] = rejection sampling of those 840 bytes
    4. VPQC_SHAKE256_PRF  128 bytes = SHAKE256(sigma || 0)            (noise seed)
    5. VPQC_CBD2          s[0] = CBD_2(128 bytes)
    6. VPQC_NTT           s_hat[0] = NTT(s[0])
Each step's input is the previous step's expected output, as in the real program.
Expected values: hashlib for SHA3/SHAKE, and Python copies of the Kyber reference
rej_uniform(), cbd2() and ntt() (ref/indcpa.c, ref/cbd.c, ref/ntt.c).

Writes, per step k (1..6): step<k>_in.mem and step<k>_exp.mem, one 64-bit word
(16 hex digits) per line, in the PQC unit's packing (byte 0 / coefficient 0 in
the low bits of word 0), plus d.txt with the KeyGen seed used.
"""
import hashlib
import os
import re

HERE = os.path.dirname(os.path.abspath(__file__))
Q, QINV = 3329, -3327


# ---------------------------------------------------------------- packing
def bytes_to_words(b, nwords):
    b = bytes(b) + bytes(8 * nwords - len(b))
    return [int.from_bytes(b[8 * i:8 * i + 8], "little") for i in range(nwords)]


def coeffs_to_words(c):
    out = []
    for i in range(0, len(c), 4):
        w = 0
        for k in range(4):
            w |= (c[i + k] & 0xFFFF) << (16 * k)
        out.append(w)
    return out


def write(name, words):
    with open(os.path.join(HERE, name), "w") as f:
        f.write("\n".join(f"{w:016x}" for w in words) + "\n")


# ---------------------------------------------------------------- reference algorithms
def s16(x):
    x &= 0xFFFF
    return x - 0x10000 if x & 0x8000 else x


def fqmul(a, b):
    p = a * b
    t = s16(p * QINV)
    return s16((p - t * Q) >> 16)


ZETAS = [0] * 128
_src = open(os.path.join(HERE, "..", "..", "..", "src", "pqc", "ntt_fwd.v")).read()
for k, v in re.findall(r"zetas\[(\d+)\]\s*=\s*(-?\d+)", _src):
    ZETAS[int(k)] = int(v)


def ntt(r):
    r = list(r); k = 1; length = 128
    while length >= 2:
        start = 0
        while start < 256:
            zeta = ZETAS[k]; k += 1
            for j in range(start, start + length):
                t = fqmul(zeta, r[j + length])
                r[j + length] = s16(r[j] - t)
                r[j] = s16(r[j] + t)
            start += 2 * length
        length >>= 1
    return r


def rej_uniform(buf, n=256):
    r, pos = [], 0
    while len(r) < n and pos + 3 <= len(buf):
        v0 = (buf[pos] | (buf[pos + 1] << 8)) & 0xFFF
        v1 = ((buf[pos + 1] >> 4) | (buf[pos + 2] << 4)) & 0xFFF
        pos += 3
        if v0 < Q:
            r.append(v0)
        if len(r) < n and v1 < Q:
            r.append(v1)
    return r


def cbd2(buf):
    r = []
    for i in range(32):
        t = int.from_bytes(buf[4 * i:4 * i + 4], "little")
        d = (t & 0x55555555) + ((t >> 1) & 0x55555555)
        for j in range(8):
            a = (d >> (4 * j)) & 3
            b = (d >> (4 * j + 2)) & 3
            r.append(a - b)
    return r


# ---------------------------------------------------------------- the demo chain
d = bytes(range(32))                                   # KeyGen seed d = 00 01 02 ... 1f
g_in = d + bytes([3])                                  # d || K (K = 3 for ML-KEM-768)
g_out = hashlib.sha3_512(g_in).digest()
rho, sigma = g_out[:32], g_out[32:]

xof_in = rho + bytes([0, 0])
xof_out = hashlib.shake_128(xof_in).digest(840)

a00 = rej_uniform(xof_out)
assert len(a00) == 256, "rejection sampling needs a second squeeze for this seed"
ctr = len(a00)

prf_in = sigma + bytes([0])
prf_out = hashlib.shake_256(prf_in).digest(128)

s0 = cbd2(prf_out)
s0_hat = ntt(s0)

steps = [
    (g_in, 5, bytes_to_words(g_out, 8)),
    (xof_in, 5, bytes_to_words(xof_out, 105)),
    (xof_out, 105, coeffs_to_words(a00) + [ctr]),
    (prf_in, 5, bytes_to_words(prf_out, 16)),
    (prf_out, 16, coeffs_to_words(s0)),
    (None, 64, coeffs_to_words(s0_hat)),
]
for k, (inp, nin, exp) in enumerate(steps, 1):
    in_words = coeffs_to_words(s0) if inp is None else bytes_to_words(inp, nin)
    write(f"step{k}_in.mem", in_words)
    write(f"step{k}_exp.mem", exp)

with open(os.path.join(HERE, "d.txt"), "w") as f:
    f.write(d.hex() + "\n")
print("d       =", d.hex())
print("rho     =", rho.hex())
print("sigma   =", sigma.hex())
print("A[0][0] =", a00[:8], "...")
print("s[0]    =", s0[:8], "...")
print("s_hat[0]=", s0_hat[:8], "...")
