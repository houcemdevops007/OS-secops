#!/usr/bin/env python3
"""Régénère le fond d'écran avec le nom de ta distrib.
Usage : python3 tools/make-wallpaper.py "MonOS" "build · ship · secure"
Prérequis : pip install pillow (+ police DejaVu)"""
import math, sys
from PIL import Image, ImageDraw, ImageFont, ImageFilter

name = sys.argv[1] if len(sys.argv) > 1 else "DevSecOS"
tagline = sys.argv[2] if len(sys.argv) > 2 else "build  ·  ship  ·  secure"
out = "profiles/desktop/includes.chroot/usr/share/backgrounds/devsecos/wallpaper.png"
W, H = 2560, 1440
img = Image.new("RGB", (W, H)); px = img.load()
for y in range(H):
    for x in range(W):
        t = x / W * 0.6 + y / H * 0.4
        px[x, y] = (int(8 + 6 * t), int(14 + 16 * t), int(24 + 24 * t))
d = ImageDraw.Draw(img, "RGBA")
for x in range(0, W, 64): d.line([(x, 0), (x, H)], fill=(80, 160, 200, 14))
for y in range(0, H, 64): d.line([(0, y), (W, y)], fill=(80, 160, 200, 14))
cx, cy, s = W // 2, H // 2 - 60, 170
glow = Image.new("RGBA", (W, H), (0, 0, 0, 0))
ImageDraw.Draw(glow).ellipse([cx - 420, cy - 420, cx + 420, cy + 420], fill=(0, 200, 170, 40))
glow = glow.filter(ImageFilter.GaussianBlur(160)); img.paste(glow, (0, 0), glow)
d = ImageDraw.Draw(img, "RGBA")
d.polygon([(cx, cy - s), (cx + s * .85, cy - s * .62), (cx + s * .78, cy + s * .25), (cx, cy + s * 1.05),
           (cx - s * .78, cy + s * .25), (cx - s * .85, cy - s * .62)], outline=(0, 220, 180, 255), width=10)
for i in range(400):
    t = i / 400 * 2 * math.pi; k = 1 + math.sin(t) ** 2
    x, y = cx + 95 * math.cos(t) / k, cy + 95 * math.sin(t) * math.cos(t) / k
    d.ellipse([x - 6, y - 6, x + 6, y + 6], fill=(230, 240, 245, 255))
d.ellipse([cx - 14, cy - 14, cx + 14, cy + 14], fill=(0, 220, 180, 255))
fb = ImageFont.truetype("DejaVuSans-Bold.ttf", 120); fm = ImageFont.truetype("DejaVuSansMono.ttf", 40)
for txt, font, y, fill in [(name, fb, cy + s * 1.05 + 60, (235, 242, 247, 255)),
                           (tagline, fm, cy + s * 1.05 + 210, (0, 220, 180, 230))]:
    d.text((cx - d.textlength(txt, font=font) / 2, y), txt, font=font, fill=fill)
img.save(out, optimize=True); print("✅", out)
