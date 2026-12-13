#!/usr/bin/env python3
"""Whole-unit ECP5 synthesis of vfu_pqc, split so it fits in laptop memory.

Synthesizing the whole unit in one Yosys run needs about 21 GB. This driver
elaborates the design once, then synthesizes each direct sub-block of
vfu_pqc (with everything below it) in its own Yosys process, plus vfu_pqc's
own logic with those sub-blocks treated as empty boxes. The hierarchy is
kept (-noflatten) in both flows, so adding up the parts gives the same cell
counts as one whole-unit run.

Usage: synth_vfu_pqc_split.py <out_dir> [-DDEFINE=VAL ...]
Outputs: <out_dir>/parts/*.stat (one per part), <out_dir>/summary.txt
"""
import os, re, subprocess, sys
from pathlib import Path

out = Path(sys.argv[1]).resolve(); defines = sys.argv[2:]
pqc = Path(__file__).resolve().parent
ara = pqc.parents[2]; inc = ara / "hardware/include"; deps = ara / "hardware/deps"
yosys = os.environ.get("YOSYS", "yosys")
(out / "parts").mkdir(parents=True, exist_ok=True)

srcs = [pqc/"stub_riscv_axi_pkg.sv", pqc/"stub_cva6_config_pkg.sv",
        deps/"fpnew/src/fpnew_pkg.sv", deps/"common_cells/src/cf_math_pkg.sv",
        inc/"rvv_pkg.sv", inc/"ara_pkg.sv",
        *sorted((ara/"hardware/src/pqc").glob("*.v")),
        ara/"hardware/src/lane/vfu_pqc.sv", pqc/"pqc_synth_top.sv"]
read = (f"read_slang --keep-hierarchy -I {inc} -I {deps}/common_cells/include "
        + " ".join(defines) + " --top pqc_synth_top " + " ".join(map(str, srcs)))

def run(script, log):
    subprocess.run([yosys, "-m", "slang", "-l", str(log), "-p", script],
                   check=True, stdout=subprocess.DEVNULL)

# 1. Elaborate once. Module names contain [ ] . $ which Yosys selections
#    cannot express, so every module is renamed to a plain name first.
elab_log = out / "elab.log"
run(read + "; hierarchy -top pqc_synth_top; ls", elab_log)
mods = re.findall(r"^  (\S+)$", elab_log.read_text().split("modules:")[1], re.M)
names = {m: f"m{i}" for i, m in enumerate(mods)}
vfu = next(m for m in mods if m.startswith("vfu_pqc$"))
# Direct children of vfu_pqc: their instance path is vfu's path plus one level.
vpath = vfu.split("$", 1)[1]
def path(m): return m.split("$", 1)[1]
children = [m for m in mods if m != vfu and "$" in m and path(m).startswith(vpath + ".")
            and not any(path(m).startswith(path(o) + ".") for o in mods
                        if o not in (m, vfu) and "$" in o and path(o).startswith(vpath + "."))]
with open(out / "names.txt", "w") as f:
    for m in mods: f.write(f"{names[m]} {m}\n")
ren = "; ".join(f"rename \\{m} {names[m]}" for m in mods)
# rename does not update the instances that point at a module; chtype does.
ren += "; " + "; ".join(f"chtype -map \\{m} {names[m]}" for m in mods)
il = out / "elab.il"
run(read + f"; hierarchy -top pqc_synth_top; {ren}; write_rtlil {il}", out / "rename.log")

# 2. One Yosys process per part, one at a time.
parts = [(path(c).rsplit(".", 1)[-1] + "_" + names[c], names[c], None) for c in children]
parts.append(("vfu_pqc_own_logic", names[vfu], [names[c] for c in children]))
for label, top, boxes in parts:
    st = out / "parts" / f"{label}.stat"
    if st.exists(): continue
    bb = f"blackbox {' '.join(boxes)}; " if boxes else ""
    print("synth", label, flush=True)
    run(f"read_rtlil {il}; hierarchy -top {top}; {bb}"
        f"synth_ecp5 -noflatten -top {top}; tee -o {st} stat -top {top}",
        out / "parts" / f"{label}.log")

# 3. Add up the totals of every part.
cells = ["LUT4", "CCU2C", "TRELLIS_FF", "MULT18X18D", "L6MUX21", "PFUMX", "DP16KD", "TRELLIS_DPR16X4"]
tot = {c: 0 for c in cells}; rows = []
for label, _, _ in parts:
    txt = (out / "parts" / f"{label}.stat").read_text()
    # stat -top prints the hierarchy total last; take the last count of each cell.
    v = {c: int((re.findall(rf"^\s+(\d+)\s+(?:\S+\s+)?{c}$", txt, re.M) or
                 re.findall(rf"^\s+{c}\s+(\d+)", txt, re.M) or ["0"])[-1]) for c in cells}
    rows.append((label, v)); [tot.__setitem__(c, tot[c] + v[c]) for c in cells]
with open(out / "summary.txt", "w") as f:
    f.write(f"{'part':40s} {'LUT-eq':>9s} " + " ".join(f"{c:>10s}" for c in cells) + "\n")
    for label, v in rows + [("TOTAL", tot)]:
        f.write(f"{label:40s} {v['LUT4'] + 2*v['CCU2C']:9d} "
                + " ".join(f"{v[c]:10d}" for c in cells) + "\n")
print((out / "summary.txt").read_text())
