#!/usr/bin/env python3
"""Utilisation of the co-processor units in a window, from its SAIF file.

Usage: saif_util.py <window.saif[.gz]>... [--csv]

A SAIF file gives, for every net, the time it spent at 1 (T1) and its number
of transitions (TC) over the window (DURATION). For the 1-bit control signals
below, T1 / DURATION is the fraction of cycles they were high:

  poly fire     the eight butterfly lanes start a step this cycle
  poly run_q    a poly-unit operation is in progress
  p_busy_q      poly side of the dual-issue executor busy
  m_busy_q      memory side busy (LSU or Keccak operation in progress)
  core busy_o   Keccak-f[1600] core permuting (2 rounds per cycle, so one
                permutation = 12 busy cycles)
  lsu busy_o    PLOAD / PSTORE in progress
"""
import gzip, re, sys

# Verilator writes generate blocks as separate SAIF scopes.
COP = "mlkem_soc_top/i_ariane/gen_cvxif/gen_COPRO_MLKEM/i_mlkem_cop"
SIGNALS = [
    ("lane_issue", COP + "/i_poly", "fire"),
    ("poly_run", COP + "/i_poly", "run_q"),
    ("poly_side", COP, "p_busy_q"),
    ("mem_side", COP, "m_busy_q"),
    ("keccak_core", COP + "/i_keccak/i_core", "busy_o"),
    ("lsu", COP + "/i_lsu", "busy_o"),
]


def parse(path):
    """Return DURATION, TIMESCALE text and {(scope, net): (T1, TC)} for the nets wanted."""
    wanted = {(s, n) for _, s, n in SIGNALS}
    scopes = {s for s, _ in wanted}
    op = gzip.open if path.endswith(".gz") else open
    stack, found, dur, ts = [], {}, None, None
    with op(path, "rt") as f:
        for line in f:
            m = re.match(r"\s*\(INSTANCE (\S+)", line)
            if m:
                stack.append(m.group(1))
                continue
            if line.startswith("(DURATION"):
                dur = int(line.split()[1].rstrip(")"))
                continue
            if line.startswith("(TIMESCALE"):
                ts = line.split()[1].rstrip(")")
                continue
            s = line.strip()
            if s == ")" and stack:
                # closes either a NET block or an INSTANCE; NET blocks are
                # opened by "(NET" which we do not push, so track them apart.
                if getattr(parse, "in_net", False):
                    parse.in_net = False
                else:
                    stack.pop()
                continue
            if s == "(NET":
                parse.in_net = True
                continue
            scope = "/".join(stack[1:])  # drop TOP
            if scope in scopes:
                m = re.match(r"\((\S+) \(T0 (\d+)\) \(T1 (\d+)\).*\(TC (\d+)\)", s)
                if m and (scope, m.group(1)) in wanted:
                    found[(scope, m.group(1))] = (int(m.group(3)), int(m.group(4)))
    return dur, ts, found


def util(path):
    dur, ts, found = parse(path)
    out = {}
    for key, scope, net in SIGNALS:
        t1, _tc = found.get((scope, net), (None, None))
        out[key] = None if t1 is None else t1 / dur
    return dur, ts, out


def main():
    paths = [a for a in sys.argv[1:] if not a.startswith("--")]
    csv = "--csv" in sys.argv
    keys = [k for k, _, _ in SIGNALS]
    if csv:
        print("file,duration," + ",".join(keys))
    for p in paths:
        dur, ts, u = util(p)
        if csv:
            print(f"{p},{dur}," + ",".join("" if u[k] is None else f"{u[k]:.4f}" for k in keys))
        else:
            print(p, f"DURATION {dur} {ts}")
            for k in keys:
                print(f"  {k:12s} {'missing' if u[k] is None else f'{100 * u[k]:5.1f} %'}")


if __name__ == "__main__":
    main()
