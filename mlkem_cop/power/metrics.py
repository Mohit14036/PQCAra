#!/usr/bin/env python3
"""Throughput, GOPS and energy of ML-KEM-768 on the SoC from cycles and Vivado power.

Usage: metrics.py <results.json>
results.json: {"cycles": {"keygen": c, "encaps": c, "decaps": c},
               "runs": {"<name>": {"mhz": f, "power": {"keygen": [total, dynamic, cop], ...}}}}
cop is the co-processor's dynamic power from the hierarchical report.

Operation count (modular arithmetic on Z_q, the work the poly unit does; Keccak,
sampling and (de)compression are not counted):
  NTT 896 butterflies x 3 ops (mul, add, sub)          = 2688
  INTT 896 x 3 + 256 scaling multiplications           = 2944
  basemul (one polynomial product, 128 pairs x 7 ops)  = 896
  accumulate / add / sub of two polynomials            = 256
K = 3: KeyGen 26,496; Encaps 33,920; Decaps 48,384 ops.
Peak: 8 lanes x 3 ops per cycle = 24 ops per cycle.
"""
import json
import sys

NTT, INTT, BM, ADD = 2688, 2944, 896, 256


def ops(k):
    keygen = 2 * k * NTT + k * k * BM + k * (k - 1) * ADD + k * ADD
    enc = k * NTT + k * k * BM + k * (k - 1) * ADD + k * BM + (k - 1) * ADD + (k + 1) * INTT + (k + 2) * ADD
    dec = k * NTT + k * BM + (k - 1) * ADD + INTT + ADD + enc
    return {'keygen': keygen, 'encaps': enc, 'decaps': dec}


def main():
    d = json.load(open(sys.argv[1]))
    cyc = d['cycles']
    op = ops(3)
    out = {}
    for name, r in d['runs'].items():
        f = r['mhz'] * 1e6
        row = {}
        for w in ('keygen', 'encaps', 'decaps'):
            t = cyc[w] / f
            tot, dyn, cop = r['power'][w]
            row[w] = {
                'us': t * 1e6,
                'ops_per_s': 1 / t,
                'gops': op[w] / t / 1e9,
                'gops_per_w': op[w] / t / 1e9 / tot,
                'uj_total': tot * t * 1e6,
                'uj_dynamic': dyn * t * 1e6,
                'uj_cop': cop * t * 1e6,
            }
        row['peak_gops'] = 24 * f / 1e9
        kem = sum(cyc[w] for w in ('encaps', 'decaps')) / f
        row['kem_pairs_per_s'] = 1 / kem
        out[name] = row
    out['ops'] = op
    json.dump(out, sys.stdout, indent=1)


if __name__ == '__main__':
    main()
