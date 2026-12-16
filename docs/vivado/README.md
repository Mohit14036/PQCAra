# Vivado results: whole Ara system with the PQC unit

Design: `ara_soc` (CVA6 + Ara, 2 lanes, VLEN = 16384, PQC-only build, `config/pqc_min.mk`),
Vivado 2022.2, part `xcu250-figd2104-2-e` (Alveo U250), out of context, 10 ns clock constraint.

| Screenshot | Shows |
|---|---|
| `ara_synth_1_design.png` | synthesized checkpoint opened in the Vivado GUI (netlist and device) |
| `ara_synth_2_timing_summary.png` | design timing summary after synthesis: WNS −2.613 ns at 10 ns (estimate before placement, ≈ 79 MHz) |
| `ara_synth_3_utilization.png` | utilization by hierarchy: 624,361 LUTs (36 %), 411,803 registers, 156 BRAM tiles, 576 DSPs |

Synthesis utilization of the main blocks:

| Block | LUTs |
|---|---|
| whole SoC (`ara_soc`) | 624,361 |
| Ara (`i_ara`) | 588,594 |
| lane 0 / lane 1 | 289,893 / 289,001 |
| PQC unit in lane 0 (`i_vfu_pqc`) | 280,749 |

## After place and route

The routed checkpoint (`opt_design`, `place_design`, `phys_opt_design`, `route_design`, 10 ns constraint)
does **not** meet timing: worst setup slack −15.698 ns, so the estimated clock is
1000 / (10 + 15.698) = **38.9 MHz**. Hold slack is met (+0.019 ns).

| Screenshot | Shows |
|---|---|
| `ara_routed_1_device_placement.png` | routed design in the Vivado device view: the logic spreads over all four SLRs of the U250 |
| `ara_routed_2_timing_summary.png` | design timing summary: WNS −15.698 ns, 181,074 failing setup endpoints, hold met |
| `ara_routed_3_utilization.png` | routed utilization by hierarchy: 622,357 LUTs (36 %), 413,339 registers, 156 BRAM tiles, 576 DSPs |

The worst path (25.7 ns, of which 22.5 ns is wire delay, 14 logic levels) starts in the polyvec
base-multiply block of lane 0's PQC unit (`u_pvc`, serial group, output memory `out_mem_reg`). A single PQC
unit placed and routed alone reaches 64.9 MHz, so the lower whole-system clock comes from placement
across SLRs, not from the arithmetic itself. The "Loading device…" dialog in the screenshots is Vivado
still reading the device database; the reports behind it are complete.
