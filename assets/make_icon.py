#!/usr/bin/env python3
"""Генерирует assets/icon.png (256×256, в README показывается 128×128): тёмный «сквиркл»
в духе иконок macOS, внутри — стойка из трёх серверов с индикаторами и щит с галочкой.
Рисуется в 4× и уменьшается — так края сглажены.

  uv run --with pillow assets/make_icon.py [OUT]
"""
from PIL import Image, ImageDraw, ImageFilter
import math, sys

OUT = sys.argv[1] if len(sys.argv) > 1 else "assets/icon.png"
SIZE, K = 256, 4
S = SIZE * K


def squircle(cx, cy, r, n=5.0, steps=720):
    pts = []
    for i in range(steps):
        t = 2 * math.pi * i / steps
        c, s = math.cos(t), math.sin(t)
        pts.append((cx + r * math.copysign(abs(c) ** (2 / n), c),
                    cy + r * math.copysign(abs(s) ** (2 / n), s)))
    return pts


im = Image.new("RGBA", (S, S), (0, 0, 0, 0))
R = S * 0.40
cx = cy = S / 2

# мягкая тень под плиткой
shadow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(shadow).polygon(squircle(cx, cy + S * 0.02, R), fill=(0, 0, 0, 110))
im = Image.alpha_composite(im, shadow.filter(ImageFilter.GaussianBlur(S * 0.025)))

# плитка с вертикальным градиентом
grad = Image.new("RGBA", (S, S))
gd = ImageDraw.Draw(grad)
top, bot = (52, 56, 68), (18, 20, 26)
for y in range(S):
    t = y / S
    gd.line([(0, y), (S, y)], fill=tuple(int(top[i] + (bot[i] - top[i]) * t) for i in range(3)) + (255,))
mask = Image.new("L", (S, S), 0)
ImageDraw.Draw(mask).polygon(squircle(cx, cy, R), fill=255)
im.paste(grad, (0, 0), mask)

d = ImageDraw.Draw(im)
# стойка: три сервера
unit_w, unit_h, gap = S * 0.46, S * 0.105, S * 0.035
x0 = cx - unit_w / 2 - S * 0.05
y0 = cy - (3 * unit_h + 2 * gap) / 2 - S * 0.04
leds = [(74, 222, 128), (74, 222, 128), (233, 84, 32)]   # зелёный, зелёный, оранжевый Ubuntu
for i, led in enumerate(leds):
    y = y0 + i * (unit_h + gap)
    d.rounded_rectangle([x0, y, x0 + unit_w, y + unit_h], radius=unit_h * 0.32, fill=(64, 69, 84))
    # прорези
    for j in range(3):
        sx = x0 + unit_w * 0.12 + j * unit_w * 0.11
        d.rounded_rectangle([sx, y + unit_h * 0.36, sx + unit_w * 0.06, y + unit_h * 0.64],
                            radius=unit_h * 0.1, fill=(40, 43, 54))
    # индикатор
    lr = unit_h * 0.17
    lx, ly = x0 + unit_w * 0.60, y + unit_h / 2
    d.ellipse([lx - lr, ly - lr, lx + lr, ly + lr], fill=led)

# щит с галочкой в правом нижнем углу стойки
sw, sh = S * 0.24, S * 0.28
sx, sy = cx + S * 0.07, cy + S * 0.04
shield = [(sx, sy), (sx + sw / 2, sy - sh * 0.08), (sx + sw, sy)]
for k in range(41):  # нижняя часть щита — дуга к острию
    t = k / 40
    shield.append((sx + sw - sw / 2 * t ** 1.4, sy + sh * 0.45 + (sh * 0.55) * math.sin(t * math.pi / 2)))
for k in range(41):
    t = 1 - k / 40
    shield.append((sx + sw / 2 * t ** 1.4, sy + sh * 0.45 + (sh * 0.55) * math.sin(t * math.pi / 2)))
# обводка цветом плитки, чтобы щит отделялся от стойки
outline = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(outline).polygon(shield, fill=(26, 28, 36, 255))
outline = outline.filter(ImageFilter.MaxFilter(int(S * 0.035) | 1))
im = Image.alpha_composite(im, outline)
d = ImageDraw.Draw(im)
d.polygon(shield, fill=(96, 165, 250))
ck = [(sx + sw * 0.27, sy + sh * 0.40), (sx + sw * 0.45, sy + sh * 0.58), (sx + sw * 0.75, sy + sh * 0.22)]
d.line(ck, fill=(255, 255, 255), width=int(S * 0.028), joint="curve")
for p in (ck[0], ck[-1]):
    r = S * 0.014
    d.ellipse([p[0] - r, p[1] - r, p[0] + r, p[1] + r], fill=(255, 255, 255))

im.resize((SIZE, SIZE), Image.LANCZOS).save(OUT, optimize=True)
print(OUT, f"{SIZE}x{SIZE}")
