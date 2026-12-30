"""Draws the addon's textures into Art/. Needs Pillow. Run from the addon folder."""
import math, sys
from PIL import Image, ImageDraw, ImageFilter

OUT = sys.argv[1] if len(sys.argv) > 1 else "Art"
EXT = sys.argv[2] if len(sys.argv) > 2 else "tga"
S = 8  # supersampling
BRONZE, GOLD, PALE = (112, 80, 40), (205, 160, 84), (246, 216, 150)

def save(img, name):
    img.save(f"{OUT}/{name}.{EXT}")

def mask(size, draw):
    m = Image.new("L", (size * S, size * S), 0)
    draw(ImageDraw.Draw(m))
    return m.resize((size, size), Image.LANCZOS)

def glyph(name, size, draw):
    """White shape; the addon tints it."""
    m = mask(size, draw)
    img = Image.new("RGBA", (size, size), (255, 255, 255, 0))
    img.putalpha(m)
    save(img, name)

def line(d, pts, w):
    pts = [(x * S, y * S) for x, y in pts]
    d.line(pts, fill=255, width=int(w * S), joint="curve")
    r = w * S / 2
    for x, y in (pts[0], pts[-1]):
        d.ellipse((x - r, y - r, x + r, y + r), fill=255)

# Window frame: 8px shadow, then a bevelled bronze line that turns gold in the
# corners. Nine-sliced with 22px margins.
N, PAD = 64, 8
shadow = Image.new("L", (N, N), 0)
ImageDraw.Draw(shadow).rectangle((PAD, PAD, N - PAD - 1, N - PAD - 1), fill=210)
frame = Image.new("RGBA", (N, N), (0, 0, 0, 0))
frame.putalpha(shadow.filter(ImageFilter.GaussianBlur(3.2)))
px = frame.load()
for y in range(PAD, N - PAD):
    for x in range(PAD, N - PAD):
        dx, dy = min(x - PAD, N - PAD - 1 - x), min(y - PAD, N - PAD - 1 - y)
        edge = min(dx, dy)
        if edge in (0, 3):
            px[x, y] = (6, 4, 2, 255)
        elif edge in (1, 2):
            # Gold in the corner, fading to bronze before the slice margin. The
            # outer pixel is lit, the inner one shaded.
            t = max(0.0, 1 - max(0, max(dx, dy) - 3) / 9)
            corner, side = (PALE, BRONZE) if edge == 1 else (GOLD, (64, 45, 23))
            px[x, y] = (*(int(b * (1 - t) + g * t) for b, g in zip(side, corner)), 255)
        else:
            px[x, y] = (15, 12, 9, 240)
save(frame, "frame")

# Rank badge: dark disc with a gold rim.
B = 32
disc = Image.new("RGBA", (B * S, B * S), (0, 0, 0, 0))
d = ImageDraw.Draw(disc)
d.ellipse((1 * S, 1 * S, 31 * S, 31 * S), fill=(0, 0, 0, 255))
d.ellipse((3 * S, 3 * S, 29 * S, 29 * S), fill=(*GOLD, 255))
d.ellipse((6 * S, 6 * S, 26 * S, 26 * S), fill=(34, 24, 13, 255))
save(disc.resize((B, B), Image.LANCZOS), "badge")

glyph("close", 32, lambda d: (line(d, [(9, 9), (23, 23)], 3), line(d, [(23, 9), (9, 23)], 3)))
glyph("minimize", 32, lambda d: line(d, [(8, 16), (24, 16)], 3))
glyph("expand", 32, lambda d: (line(d, [(8, 16), (24, 16)], 3), line(d, [(16, 8), (16, 24)], 3)))
glyph("chevron", 32, lambda d: line(d, [(9, 12.5), (16, 19.5), (23, 12.5)], 3))
glyph("chevron-right", 32, lambda d: line(d, [(12.5, 9), (19.5, 16), (12.5, 23)], 3))
glyph("grip", 32, lambda d: [line(d, [(26, 26 - k), (26 - k, 26)], 2) for k in (6, 12, 18)])

def person(d):
    d.ellipse((10.5 * S, 5 * S, 21.5 * S, 16 * S), fill=255)
    d.pieslice((6 * S, 18 * S, 26 * S, 38 * S), 180, 360, fill=255)
glyph("person", 32, person)

def gear(d):
    c = 16 * S
    for i in range(8):
        a = i * math.pi / 4
        line(d, [(16, 16), (16 + 10 * math.cos(a), 16 + 10 * math.sin(a))], 4.2)
    d.ellipse((c - 8 * S, c - 8 * S, c + 8 * S, c + 8 * S), fill=255)
    d.ellipse((c - 3.6 * S, c - 3.6 * S, c + 3.6 * S, c + 3.6 * S), fill=0)
glyph("gear", 32, gear)

# Addon list icon: a gold drop falling into a tray.
L = 64
logo = Image.new("RGBA", (L * S, L * S), (0, 0, 0, 0))
d = ImageDraw.Draw(logo)
d.rounded_rectangle((1 * S, 1 * S, 63 * S, 63 * S), 9 * S, fill=(6, 4, 2, 255))
d.rounded_rectangle((3 * S, 3 * S, 61 * S, 61 * S), 7 * S, fill=(*BRONZE, 255))
d.rounded_rectangle((6 * S, 6 * S, 58 * S, 58 * S), 5 * S, fill=(24, 18, 12, 255))
shape = Image.new("L", logo.size, 0)
s = ImageDraw.Draw(shape)
s.polygon([(32 * S, 11 * S), (45 * S, 27 * S), (32 * S, 43 * S), (19 * S, 27 * S)], fill=255)
s.line([(15 * S, 40 * S), (15 * S, 51 * S), (49 * S, 51 * S), (49 * S, 40 * S)], fill=255, width=4 * S, joint="curve")
grad = Image.new("RGBA", logo.size)
g = ImageDraw.Draw(grad)
for y in range(L * S):
    t = y / (L * S)
    g.line([(0, y), (L * S, y)], fill=(*(int(a * (1 - t) + b * t) for a, b in zip(PALE, (150, 104, 48))), 255))
logo.paste(grad, (0, 0), shape)
d = ImageDraw.Draw(logo)
d.polygon([(32 * S, 11 * S), (32 * S, 43 * S), (19 * S, 27 * S)], fill=(255, 236, 184, 255))
d.polygon([(32 * S, 27 * S), (32 * S, 43 * S), (19 * S, 27 * S)], fill=(214, 170, 92, 255))
save(logo.resize((L, L), Image.LANCZOS), "logo")
if EXT == "png":
    save(logo, "logo-large")  # 512px, for the CurseForge page
