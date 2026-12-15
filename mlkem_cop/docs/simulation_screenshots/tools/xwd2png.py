# Convert an X window dump (ZPixmap, 24/32 bpp, as written by xwd) to PNG.
import struct, sys
from PIL import Image
d = open(sys.argv[1], 'rb').read()
h = struct.unpack('>25I', d[:100])
hsize, w, ht, order, bpl, ncolors = h[0], h[4], h[5], h[7], h[12], h[19]
off = hsize + ncolors * 12
raw = d[off:off + bpl * ht]
mode = 'BGRX' if order == 0 else 'XRGB'
img = Image.frombuffer('RGBX', (w, ht), raw, 'raw', mode, bpl, 1).convert('RGB')
if len(sys.argv) > 3:
    x0, y0, x1, y1 = map(int, sys.argv[3].split(','))
    img = img.crop((x0, y0, x1, y1))
img.save(sys.argv[2])
