# Papers used in Table III (comparison with published designs)

The PDFs in this folder are local copies for reference; they are not committed to the repository
(`.gitignore`), because they are published, copyrighted papers.

| Table III entry | Paper | In this folder | Numbers taken from |
|---|---|---|---|
| VPQC | Xin et al., "VPQC: A Domain-Specific Vector Processor for Post-Quantum Cryptography Based on RISC-V Architecture", IEEE TCAS-I, 2020 | `VPQC_Xin_TCASI_2020.pdf` | the paper's results tables (cycles, 300 MHz, area) |
| Bisheh-Niasar et al. | Bisheh-Niasar, Azarderakhsh, Mozaffari-Kermani, "Instruction-Set Accelerated Implementation of CRYSTALS-Kyber", IEEE TCAS-I, vol. 68, 2021 | `BishehNiasar_Azarderakhsh_TCASI_2021_Kyber_ISA.pdf` | text of Section V: 148 / 209 / 286 µs for Kyber-512/768/1024 (Encaps + Decaps), level 1: 115 MHz, 18k LUT, 5k FF, 6 DSP, 15 BRAM |
| Xing & Li, Sapphire, Cortex-M4 | Xing and Li, TCHES 2021; Sapphire and Cortex-M4 numbers as quoted by VPQC | `Phase10_Implementation_vs_Papers_...pdf` (the earlier comparison that collected them) | Xing & Li paper not downloaded; numbers copied from that comparison |
| RISQrypt | ePrint 2026/312 | no (download blocked) | abstract only |
| OpenTitan OTBN | ePrint 2024/1192, "Towards ML-KEM & ML-DSA on OpenTitan" | no (download blocked) | abstract only |
| RISC-V GPGPU | arXiv 2609.22343, "Design-Space Exploration of Post-Quantum Cryptography Acceleration on an Open-Source RISC-V GPGPU" | no | abstract only (projection) |

The last three entries are marked ‡ in Table III: their result tables were not read. Put the PDFs in
this folder and check or replace those rows.
