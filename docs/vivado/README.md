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

These are post-synthesis results. The timing estimate becomes final only after place and route;
the routed screenshots (utilization, timing summary, device view) will be added when that run finishes.
