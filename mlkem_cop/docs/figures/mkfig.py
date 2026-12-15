# Research-paper style figures of the ML-KEM co-processor (A4 landscape, one per page).
import sys
from reportlab.pdfgen import canvas
from reportlab.lib.pagesizes import A4, landscape
from figlib import Fig
from fig_lane import fig_lane
from fig_system import fig_system
from fig_mul import fig_mul
from fig_ntt import fig_ntt
from fig_keccak import fig_keccak
from fig_lsu import fig_lsu

FIGS = [fig_system, fig_lane, fig_mul, fig_ntt, fig_keccak, fig_lsu]
out = sys.argv[1]
PW, PH = landscape(A4)
c = canvas.Canvas(out, pagesize=(PW, PH))
c.setTitle("ML-KEM co-processor for CVA6: architecture figures")
for i, fn in enumerate(FIGS, 1):
    f = Fig(c, PW, PH)
    fn(f, i)
    c.showPage()
c.save()
