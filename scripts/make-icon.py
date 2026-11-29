"""Draws the Duo app icon: two overlapping circles, one accent, one ink, on warm paper.
Usage: python scripts/make-icon.py   (needs Pillow)  → Duo/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png
"""
import os
from PIL import Image, ImageChops, ImageDraw

SIZE, SS = 1024, 4                      # final size, supersampling factor
S = SIZE * SS
PAPER, ACCENT, INK, BLEND = (247, 241, 234), (221, 106, 70), (43, 39, 36), (128, 52, 30)
R = int(0.232 * S)                      # circle radius
CY = S // 2
LEFT, RIGHT = int(0.385 * S), int(0.615 * S)


def circle_mask(cx):
    m = Image.new("L", (S, S), 0)
    ImageDraw.Draw(m).ellipse((cx - R, CY - R, cx + R, CY + R), fill=255)
    return m


left, right = circle_mask(LEFT), circle_mask(RIGHT)
both = ImageChops.multiply(left, right)  # the lens where the two overlap

img = Image.new("RGB", (S, S), PAPER)
img.paste(Image.new("RGB", (S, S), ACCENT), mask=left)
img.paste(Image.new("RGB", (S, S), INK), mask=right)
img.paste(Image.new("RGB", (S, S), BLEND), mask=both)
img = img.resize((SIZE, SIZE), Image.LANCZOS)

out = os.path.join(os.path.dirname(__file__), "..", "Duo", "Resources", "Assets.xcassets", "AppIcon.appiconset", "AppIcon.png")
img.save(os.path.normpath(out), "PNG", optimize=True)
print("wrote", os.path.normpath(out), img.size, img.mode)
