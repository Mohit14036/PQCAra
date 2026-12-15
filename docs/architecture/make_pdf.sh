#!/bin/bash
# Combine every figure and table SVG (in order) into MLKEM_Ara_Architecture.pdf.
cd "$(dirname "$0")"; T=$(mktemp -d); L=""
for f in fig1_overview fig2_system fig3_lane fig4_pqc_unit fig5_mlkem fig6_keccak fig7_samplers fig8_ntt fig9_basemul fig10_control table1_isa table2_ops table3_compare; do
  w=$(grep -o 'width="[0-9]*"' $f.svg | head -1 | tr -dc 0-9); h=$(grep -o 'height="[0-9]*"' $f.svg | head -1 | tr -dc 0-9)
  echo "<html><head><style>@page{size:${w}px ${h}px;margin:0}body{margin:0}img{display:block;width:${w}px;height:${h}px}</style></head><body><img src=\"file://$PWD/$f.svg\"></body></html>" > $T/$f.html
  google-chrome --headless --disable-gpu --no-pdf-header-footer --print-to-pdf=$T/$f.pdf file://$T/$f.html >/dev/null 2>&1; L="$L $T/$f.pdf"
done
pdfunite $L MLKEM_Ara_Architecture.pdf; rm -rf $T
