# Drawing library for research-paper style block diagrams (reportlab).
# Coordinates in mm, origin at the top-left corner of the page.
import math
from reportlab.lib.units import mm
from reportlab.lib import colors
from reportlab.pdfbase import pdfmetrics
from reportlab.pdfbase.ttfonts import TTFont

FD = '/usr/share/fonts/truetype/liberation2/'
for name, f in [('Sans', 'LiberationSans-Regular.ttf'), ('SansB', 'LiberationSans-Bold.ttf'),
                ('SansI', 'LiberationSans-Italic.ttf'), ('Serif', 'LiberationSerif-Regular.ttf'),
                ('SerifI', 'LiberationSerif-Italic.ttf'), ('SerifB', 'LiberationSerif-Bold.ttf'),
                ('SerifBI', 'LiberationSerif-BoldItalic.ttf')]:
    pdfmetrics.registerFont(TTFont(name, FD + f))

INK = '#000000'
GREY = '#555555'
BUS = '#000000'
CTL = '#444444'
# light fills, one per unit kind
FILL = {
    'cpu': '#eef2f8', 'cop': '#f3f8ee', 'fe': '#e8eef8', 'q': '#eef4e4', 'ex': '#fbf3df',
    'lsu': '#fbe7da', 'kec': '#ece4f6', 'poly': '#e1eefa', 'mem': '#fdf6d3', 'axi': '#ececec',
    'arith': '#ffffff', 'reg': '#d9d9d9', 'net': '#f4f4f4', 'rom': '#fff7e6', 'soc': '#f6f6f6',
}


def col(h):
    return colors.HexColor(h) if isinstance(h, str) else h


class Fig:
    def __init__(self, c, pw, ph):
        self.c, self.pw, self.ph = c, pw, ph

    # ---------------------------------------------------------------- basics
    def P(self, x, y):
        return x * mm, self.ph - y * mm

    def text(self, x, y, s, size=7.5, font='Sans', align='c', color=INK, rot=0):
        c = self.c
        c.saveState()
        c.setFillColor(col(color))
        c.setFont(font, size)
        X, Y = self.P(x, y)
        if rot:
            c.translate(X, Y); c.rotate(rot); X, Y = 0, 0
        {'l': c.drawString, 'c': c.drawCentredString, 'r': c.drawRightString}[align](X, Y, s)
        c.restoreState()

    def rich(self, x, y, parts, size=7.5, align='c', color=INK):
        """parts: list of (text, font[, dy_mm, size_scale]) drawn in one line;
        dy shifts (subscript > 0 down, superscript < 0 up)."""
        c = self.c
        widths = []
        for p in parts:
            s, f = p[0], p[1]
            sc = p[3] if len(p) > 3 else 1.0
            widths.append(pdfmetrics.stringWidth(s, f, size * sc))
        tot = sum(widths) / mm
        x0 = {'l': x, 'c': x - tot / 2, 'r': x - tot}[align]
        for p, w in zip(parts, widths):
            s, f = p[0], p[1]
            dy = p[2] if len(p) > 2 else 0
            sc = p[3] if len(p) > 3 else 1.0
            self.text(x0, y + dy, s, size * sc, f, 'l', color)
            x0 += w / mm

    def lines(self, x, y, ls, size=7, lead=3.2, font='Sans', align='l', color=INK):
        for i, s in enumerate(ls):
            self.text(x, y + i * lead, s, size, font, align, color)

    def rect(self, x, y, w, h, fill='#ffffff', stroke=INK, lw=0.6, dash=None, r=0):
        c = self.c
        c.saveState()
        c.setLineWidth(lw)
        if stroke: c.setStrokeColor(col(stroke))
        if fill: c.setFillColor(col(fill))
        if dash: c.setDash(*dash)
        X, Y = self.P(x, y + h)
        if r: c.roundRect(X, Y, w * mm, h * mm, r * mm, stroke=1 if stroke else 0, fill=1 if fill else 0)
        else: c.rect(X, Y, w * mm, h * mm, stroke=1 if stroke else 0, fill=1 if fill else 0)
        c.restoreState()

    def poly(self, pts, fill='#ffffff', stroke=INK, lw=0.6, close=True, dash=None):
        c = self.c
        c.saveState()
        c.setLineWidth(lw); c.setStrokeColor(col(stroke))
        if fill: c.setFillColor(col(fill))
        if dash: c.setDash(*dash)
        p = c.beginPath()
        p.moveTo(*self.P(*pts[0]))
        for q in pts[1:]: p.lineTo(*self.P(*q))
        if close: p.close()
        c.drawPath(p, stroke=1, fill=1 if (fill and close) else 0)
        c.restoreState()

    def seg(self, x1, y1, x2, y2, lw=0.6, color=INK, dash=None):
        c = self.c
        c.saveState()
        c.setLineWidth(lw); c.setStrokeColor(col(color))
        if dash: c.setDash(*dash)
        c.line(*self.P(x1, y1), *self.P(x2, y2))
        c.restoreState()

    def head(self, x1, y1, x2, y2, color=INK, size=1.5):
        """Filled arrowhead at (x2, y2) pointing along (x1, y1) -> (x2, y2)."""
        a = math.atan2(y2 - y1, x2 - x1)
        b1 = (x2 - size * math.cos(a - 0.38), y2 - size * math.sin(a - 0.38))
        b2 = (x2 - size * math.cos(a + 0.38), y2 - size * math.sin(a + 0.38))
        self.poly([(x2, y2), b1, b2], fill=color, stroke=color, lw=0.3)

    def dot(self, x, y, r=0.55, color=INK):
        c = self.c
        c.saveState(); c.setFillColor(col(color))
        c.circle(*self.P(x, y), r * mm, stroke=0, fill=1)
        c.restoreState()

    # ---------------------------------------------------------------- wires
    def wire(self, pts, bits=None, at=None, color=None, lw=None, arrow=True, start_arrow=False,
             dash=None, label=None, lab_at=None, lab_side='a', lab_size=6.6, lab_font='Sans',
             tag_side='a'):
        """Orthogonal polyline. bits: bus width, drawn as a slash and a number on
        segment at=(index, fraction). label: text near segment lab_at."""
        bus = bits is not None and bits > 1
        color = color or (BUS if bus else CTL)
        lw = lw or (1.0 if bus else 0.55)
        for (x1, y1), (x2, y2) in zip(pts, pts[1:]):
            self.seg(x1, y1, x2, y2, lw, color, dash)
        if arrow:
            self.head(*pts[-2], *pts[-1], color, 1.7 if bus else 1.4)
        if start_arrow:
            self.head(*pts[1], *pts[0], color, 1.7 if bus else 1.4)
        if bits is not None:
            i, f = at if at else (len(pts) - 2, 0.5)
            (x1, y1), (x2, y2) = pts[i], pts[i + 1]
            x, y = x1 + (x2 - x1) * f, y1 + (y2 - y1) * f
            self.seg(x - 0.9, y + 0.9, x + 0.9, y - 0.9, 0.6, color)
            if abs(y2 - y1) < 1e-6:  # horizontal: number above or below
                self.text(x, y - 1.4 if tag_side == 'a' else y + 3.1, str(bits), 6.2, 'Sans', 'c', color)
            else:                    # vertical: number right or left
                self.text(x + 1.5 if tag_side == 'a' else x - 1.5, y + 1.0, str(bits), 6.2, 'Sans',
                          'l' if tag_side == 'a' else 'r', color)
        if label:
            i, f = lab_at if lab_at else (0, 0.5)
            (x1, y1), (x2, y2) = pts[i], pts[i + 1]
            x, y = x1 + (x2 - x1) * f, y1 + (y2 - y1) * f
            if abs(y2 - y1) < 1e-6:
                self.text(x, y - 1.4 if lab_side == 'a' else y + 3.0, label, lab_size, lab_font, 'c', color)
            else:
                self.text(x + 1.4 if lab_side == 'a' else x - 1.4, y + 1.0, label, lab_size, lab_font,
                          'l' if lab_side == 'a' else 'r', color)

    # ---------------------------------------------------------------- symbols
    def block(self, x, y, w, h, title=None, sub=None, fill='#ffffff', tsize=8, ssize=6.6,
              lw=0.7, r=0.8, dash=None, tfont='SansB', title_pos='c'):
        self.rect(x, y, w, h, fill, INK, lw, dash, r)
        if title is not None:
            subl = sub if isinstance(sub, list) else ([sub] if sub else [])
            if title_pos == 'c':
                ty = y + h / 2 + 1.0 - 1.6 * len(subl)
            else:
                ty = y + 4.2
            self.text(x + w / 2, ty, title, tsize, tfont)
            for i, s in enumerate(subl):
                self.text(x + w / 2, ty + 3.3 + 3.0 * i, s, ssize, 'Sans', 'c', GREY)

    def group(self, x, y, w, h, title, fill, tsize=8.5):
        """Dashed-outline grouping box with title at top-left."""
        self.rect(x, y, w, h, fill, GREY, 0.6, (2.5, 1.5), 1.5)
        self.text(x + 2, y + 4, title, tsize, 'SansB', 'l', '#333333')

    def mux(self, x, y, w, h, inputs=(), out_side='r', sel='b', sel_label=None, fill='#ffffff',
            in_labels=None):
        """Multiplexer trapezoid. out_side 'r': inputs on the left edge (full height),
        output at the right (shorter) edge. Returns input y positions and output point."""
        k = h * 0.2
        if out_side == 'r':
            pts = [(x, y), (x + w, y + k), (x + w, y + h - k), (x, y + h)]
        elif out_side == 'l':
            pts = [(x + w, y), (x, y + k), (x, y + h - k), (x + w, y + h)]
        elif out_side == 'b':
            k = w * 0.2
            pts = [(x, y), (x + w, y), (x + w - k, y + h), (x + k, y + h)]
        else:
            k = w * 0.2
            pts = [(x + k, y), (x + w - k, y), (x + w, y + h), (x, y + h)]
        self.poly(pts, fill=fill, lw=0.7)
        n = len(inputs)
        ys = [y + h * (i + 1) / (n + 1) for i in range(n)]
        if in_labels:
            for yy, lab in zip(ys, in_labels):
                if out_side == 'r': self.text(x + 1.0, yy + 0.9, lab, 5.4, 'Sans', 'l', GREY)
                elif out_side == 'l': self.text(x + w - 1.0, yy + 0.9, lab, 5.4, 'Sans', 'r', GREY)
        if sel_label:
            if sel == 'b':
                sx, sy = x + w / 2, y + h - (k / 2 if out_side in 'rl' else 0)
                self.text(sx, sy + 6.2, sel_label, 5.8, 'SansI', 'c', CTL)
            elif sel == 't':
                sx, sy = x + w / 2, y + (k / 2 if out_side in 'rl' else 0)
                self.text(sx, sy - 4.6, sel_label, 5.8, 'SansI', 'c', CTL)
        out = {'r': (x + w, y + h / 2), 'l': (x, y + h / 2), 'b': (x + w / 2, y + h), 't': (x + w / 2, y)}[out_side]
        return ys, out

    def sel_line(self, x, y_from, y_to, label=None):
        """Select (control) line, dashed, ending in an arrow at y_to."""
        self.wire([(x, y_from), (x, y_to)], dash=(1.2, 0.9), color=CTL)
        if label:
            self.text(x + 0.8, y_from - 0.6, label, 5.6, 'SansI', 'l', CTL)

    def op(self, x, y, kind, r=2.6, sub=None):
        """Arithmetic operator circle: '+', '-', 'x', 'xor', '+-'."""
        c = self.c
        c.saveState()
        c.setLineWidth(0.7); c.setStrokeColor(col(INK)); c.setFillColor(col('#ffffff'))
        c.circle(*self.P(x, y), r * mm, stroke=1, fill=1)
        c.restoreState()
        q = r * 0.55
        if kind in ('+', 'xor'):
            self.seg(x - q, y, x + q, y, 0.8); self.seg(x, y - q, x, y + q, 0.8)
            if kind == 'xor':
                self.seg(x - r, y, x + r, y, 0.7); self.seg(x, y - r, x, y + r, 0.7)
        elif kind == '-':
            self.seg(x - q, y, x + q, y, 0.8)
        elif kind == 'x':
            self.seg(x - q * 0.8, y - q * 0.8, x + q * 0.8, y + q * 0.8, 0.8)
            self.seg(x - q * 0.8, y + q * 0.8, x + q * 0.8, y - q * 0.8, 0.8)
        if sub:
            self.text(x + r * 0.95, y + r + 1.6, sub, 5.4, 'SerifI', 'l', GREY)

    def reg(self, x, y, h, w=2.2, label=None, fill='#d9d9d9'):
        """Register (or pipeline register when tall): bar with clock wedge at the bottom."""
        self.rect(x, y, w, h, fill, INK, 0.6)
        self.poly([(x + w * 0.15, y + h), (x + w / 2, y + h - 1.3), (x + w * 0.85, y + h)],
                  fill=None, close=False, lw=0.5)
        if label:
            self.text(x + w / 2, y - 1.2, label, 5.6, 'Sans', 'c', GREY)

    def sram(self, x, y, w, h, title, sub=None, ports_l=(), ports_r=(), fill=FILL['mem']):
        """Memory macro: box with a side band, title, port names on the edges."""
        self.rect(x, y, w, h, fill, INK, 0.8)
        self.rect(x, y, w, 2.2, '#e6d88f', INK, 0.5)
        subl = sub if isinstance(sub, list) else ([sub] if sub else [])
        ty = y + h / 2 + 1.2 - 1.5 * len(subl)
        self.text(x + w / 2, ty, title, 7.6, 'SansB')
        for i, s in enumerate(subl):
            self.text(x + w / 2, ty + 3.2 + 3.0 * i, s, 6.2, 'Sans', 'c', GREY)
        for (yy, s) in ports_l: self.text(x + 1.0, yy + 0.8, s, 5.4, 'Sans', 'l', GREY)
        for (yy, s) in ports_r: self.text(x + w - 1.0, yy + 0.8, s, 5.4, 'Sans', 'r', GREY)

    def rom(self, x, y, w, h, title, sub=None):
        self.block(x, y, w, h, title, sub, fill=FILL['rom'], tsize=7, ssize=6, r=0)
        self.seg(x + w - 2.2, y, x + w, y + 2.2, 0.5)   # folded-corner mark of a ROM

    def fifo(self, x, y, w, h, n=8, title=None, sub=None, vertical=False, fill=FILL['q']):
        self.rect(x, y, w, h, fill, INK, 0.7)
        if vertical:
            for i in range(1, n):
                self.seg(x, y + h * i / n, x + w, y + h * i / n, 0.4, GREY)
        else:
            for i in range(1, n):
                self.seg(x + w * i / n, y, x + w * i / n, y + h, 0.4, GREY)
        if title: self.text(x + w / 2, y - 1.4, title, 7, 'SansB')
        if sub: self.text(x + w / 2, y + h + 3.0, sub, 6, 'Sans', 'c', GREY)

    def xbar(self, x, y, w, h, title=None, sub=None, n=5):
        """Interconnect network (gather/scatter, crossbar): box with crossing lines."""
        self.rect(x, y, w, h, FILL['net'], INK, 0.7)
        for i in range(n):
            y1 = y + h * (i + 0.5) / n
            for j in range(n):
                y2 = y + h * (j + 0.5) / n
                if abs(i - j) <= 2:
                    self.seg(x + 1.2, y1, x + w - 1.2, y2, 0.25, '#9a9a9a')
        if title:
            self.rect(x + 0.8, y + h / 2 - 3.6, w - 1.6, 6.8 if sub else 4.2, '#ffffff', None, 0)
            self.text(x + w / 2, y + h / 2 - 0.4, title, 6.8, 'SansB')
            if sub: self.text(x + w / 2, y + h / 2 + 2.6, sub, 5.6, 'Sans', 'c', GREY)

    def delay(self, x, y, w, h, n, label=None):
        """Delay line / shift register of n registers."""
        self.rect(x, y, w, h, '#ffffff', INK, 0.7)
        for i in range(1, n):
            self.seg(x + w * i / n, y, x + w * i / n, y + h, 0.4)
        for i in range(n):
            cx = x + w * (i + 0.5) / n
            self.poly([(cx - 0.6, y + h), (cx, y + h - 0.9), (cx + 0.6, y + h)], fill=None, close=False, lw=0.4)
        if label: self.text(x + w / 2, y - 1.3, label, 6.2, 'SerifI')

    def stage_bar(self, x, y0, y1, label=None, w=1.6):
        """Pipeline register across the datapath."""
        self.rect(x, y0, w, y1 - y0, FILL['reg'], INK, 0.5)
        if label:
            self.text(x + w / 2, y0 - 1.4, label, 5.8, 'Sans', 'c', GREY)

    def caption(self, n, text, y=None, width=250):
        """'Fig. n.' caption, centred under the figure, wrapped to width mm."""
        y = y or (self.ph / mm - 14)
        words = ("Fig. %d.  " % n + text).split(' ')
        lines, cur = [], ''
        for w in words:
            t = (cur + ' ' + w).strip()
            if pdfmetrics.stringWidth(t, 'Serif', 9.5) / mm > width:
                lines.append(cur); cur = w
            else:
                cur = t
        lines.append(cur)
        x0 = (self.pw / mm - width) / 2
        for i, s in enumerate(lines):
            if i == 0:
                head = "Fig. %d." % n
                self.text(x0, y + i * 4.2, head, 9.5, 'SerifB', 'l')
                hw = pdfmetrics.stringWidth(head + '  ', 'SerifB', 9.5) / mm
                self.text(x0 + hw, y + i * 4.2, s[len(head):].lstrip(), 9.5, 'Serif', 'l')
            else:
                self.text(x0, y + i * 4.2, s, 9.5, 'Serif', 'l')

    def footer(self, s):
        self.text(self.pw / mm - 10, self.ph / mm - 5, s, 6.5, 'Sans', 'r', '#888888')


# ---------------------------------------------------------------- VPQC-style helpers
GBLK = '#e4e4e4'      # grey block fill (as in VPQC's figures)
GDARK = '#cfcfcf'


def gblock(f, x, y, w, h, title, sub=None, fill=GBLK, tsize=7.6, ssize=6.0, r=1.2, lw=0.8, title_pos='c'):
    """Grey block with a bold title (and grey sub-lines)."""
    f.block(x, y, w, h, title, sub, fill=fill, tsize=tsize, ssize=ssize, r=r, lw=lw, title_pos=title_pos)


def stack(f, x, y, w, h, k=3, d=1.8, fill=GBLK, r=1.0):
    """k copies of a block, offset up-right, like VPQC's lane arrays; returns
    the front block."""
    for i in range(k - 1, 0, -1):
        f.rect(x + d * i, y - d * i, w, h, fill, INK, 0.6, None, r)
    f.rect(x, y, w, h, fill, INK, 0.8, None, r)


def zoom(f, a, b):
    """Dashed zoom lines between two boxes a, b = (x, y, w, h): top and bottom corners."""
    ax, ay, aw, ah = a
    bx, by, bw, bh = b
    f.seg(ax + aw, ay, bx, by, 0.5, GREY, (2, 1.5))
    f.seg(ax + aw, ay + ah, bx, by + bh, 0.5, GREY, (2, 1.5))


def container(f, x, y, w, h, title=None, r=4, lw=1.0, dash=None):
    f.rect(x, y, w, h, '#ffffff', INK, lw, dash, r)
    if title:
        f.text(x + w / 2, y + 5, title, 9, 'SansB')


def legend(f, x, y, items, w=46):
    """items: list of (kind, text); kind in 'bus', 'ctl', 'mux', 'op+', 'reg'."""
    h = 4.2 * len(items) + 6
    f.rect(x, y, w, h, '#ffffff', INK, 0.6, None, 1.5)
    f.text(x + 2, y + 4, "Legend", 7, 'SansB', 'l')
    for i, (k, t) in enumerate(items):
        yy = y + 8 + 4.2 * i
        if k == 'bus': f.wire([(x + 2, yy), (x + 11, yy)], bits=96, at=(0, 0.45))
        elif k == 'ctl': f.wire([(x + 2, yy), (x + 11, yy)], dash=(1.2, 0.9))
        elif k == 'sig': f.wire([(x + 2, yy), (x + 11, yy)])
        elif k == 'mux': f.mux(x + 4.5, yy - 2, 3.2, 4)
        elif k == 'reg': f.reg(x + 5.5, yy - 2, 4, 1.8)
        elif k == 'ops':
            f.op(x + 3.5, yy, '+', r=1.5); f.op(x + 7.2, yy, '-', r=1.5); f.op(x + 10.9, yy, 'x', r=1.5)
        elif k.startswith('op'): f.op(x + 6.5, yy, k[2:], r=1.6)
        f.text(x + 13.5, yy + 1, t, 6.2, 'Sans', 'l')
