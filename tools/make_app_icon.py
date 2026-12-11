#!/usr/bin/env python3
"""Draws the placeholder app icon (storm cloud + lightning bolt).

Usage: python3 tools/make_app_icon.py App/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png   (needs Pillow)
"""
import sys
from PIL import Image, ImageDraw, ImageFilter
S = 1024
img = Image.new("RGB", (S, S))
px = img.load()
top, bottom = (24, 20, 58), (91, 63, 214)
for y in range(S):
    t = y / (S - 1)
    c = tuple(int(top[i] + (bottom[i] - top[i]) * t) for i in range(3))
    for x in range(S):
        px[x, y] = c
d = ImageDraw.Draw(img, "RGBA")
# Storm cloud: overlapping circles near the top.
cloud = Image.new("RGBA", (S, S), (0, 0, 0, 0))
cd = ImageDraw.Draw(cloud)
for (cx, cy, r) in [(340, 390, 140), (520, 320, 190), (700, 400, 130)]:
    cd.ellipse((cx - r, cy - r, cx + r, cy + r), fill=(205, 210, 235, 255))
cd.rounded_rectangle((200, 380, 830, 520), radius=70, fill=(205, 210, 235, 255))
cloud = cloud.filter(ImageFilter.GaussianBlur(2))
img.paste(cloud, (0, 0), cloud)
# Lightning bolt.
bolt = [(560, 470), (400, 720), (505, 720), (440, 930), (660, 640), (550, 640), (640, 470)]
glow = Image.new("RGBA", (S, S), (0, 0, 0, 0))
ImageDraw.Draw(glow).polygon(bolt, fill=(255, 214, 10, 200))
glow = glow.filter(ImageFilter.GaussianBlur(28))
img.paste(glow, (0, 0), glow)
d = ImageDraw.Draw(img)
d.polygon(bolt, fill=(255, 214, 10))
img.save(sys.argv[1], "PNG")
