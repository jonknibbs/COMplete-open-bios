#!/usr/bin/env python3
"""Draw the GitHub social preview, docs/images/social-preview.png (1280 x 640).

Usage, from the repo root:  python tools/social-preview.py [out.png]

Everything in it is the project's own: the text is set in the BIOS's 8 x 8 font
(assets/font8.txt), the colours are the screen palette, the title band follows the
start-up intro, and the screenshot is docs/images/menu.png. Needs Pillow.
Upload it under the repo's Settings > General > Social preview.
"""
import sys
from pathlib import Path
from PIL import Image, ImageDraw

REPO = Path(__file__).resolve().parent.parent
OUT = Path(sys.argv[1]) if len(sys.argv) > 1 else REPO / 'docs/images/social-preview.png'
LIGHT, MID, DARK, BLACK = (223, 255, 143), (111, 143, 79), (15, 79, 47), (0, 0, 0)

# font8.txt: `= C` (or `= 0xNN`) then 8 rows of `#`/`.`; `# ` comment lines only in the header.
glyphs, cur = {}, None
for line in (REPO / 'assets/font8.txt').read_text(encoding='utf-8').splitlines():
    if not line or (cur is None and line.startswith('# ')):
        continue
    if line.startswith('= '):
        k = line[2:]
        cur = chr(int(k, 16)) if k.startswith('0x') and len(k) > 1 else k
        glyphs[cur] = []
    elif cur is not None and len(glyphs[cur]) < 8:
        glyphs[cur].append(line)


def text(d, x, y, s, scale, col, adv=6):
    """Set s at (x, y), each font pixel a scale x scale block, adv font pixels per letter."""
    for ch in s:
        for r, row in enumerate(glyphs.get(ch, [])):
            for c, p in enumerate(row):
                if p == '#':
                    d.rectangle([x + c * scale, y + r * scale,
                                 x + (c + 1) * scale - 1, y + (r + 1) * scale - 1], fill=col)
        x += adv * scale


W, H = 1280, 640
im = Image.new('RGB', (W, H), LIGHT)
d = ImageDraw.Draw(im)

# Title band, in the style of the start-up intro
by, bh = 120, 140
d.rectangle([0, by - 12, W, by + bh + 11], fill=MID)
d.rectangle([0, by - 6, W, by + bh + 5], fill=DARK)
d.rectangle([0, by, W, by + bh - 1], fill=BLACK)
text(d, 60, by + 30, 'COMplete', 12, LIGHT)
text(d, 64, by + bh + 46, 'open BIOS', 8, BLACK)
for i, line in enumerate(['A clean-room, MIT-licensed', 'replacement BIOS for the',
                          'Tiger Game.com handheld.']):
    text(d, 64, by + bh + 150 + i * 40, line, 4, DARK)

# The menu screenshot (taken at 3x), back to 1x and up to an exact 2x, in a black frame
sw, sh = 400, 320
sx, sy = W - 70 - sw, (H - sh) // 2
shot = Image.open(REPO / 'docs/images/menu.png').convert('RGB')
shot = shot.resize((200, 160), Image.NEAREST).resize((sw, sh), Image.NEAREST)
d.rectangle([sx - 10, sy - 10, sx + sw + 9, sy + sh + 9], fill=BLACK)
im.paste(shot, (sx, sy))

im.save(OUT)
