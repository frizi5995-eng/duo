"""Draws the Duo app icon: two overlapping circles, one accent, one ink, on warm paper — plus the dark and tinted
variants that iOS 18+ shows when the home screen is set to Dark or Tinted.
Usage: python scripts/make-icon.py   (needs Pillow)
    → Duo/Resources/Assets.xcassets/AppIcon.appiconset/AppIcon.png, AppIcon-Dark.png, AppIcon-Tinted.png
"""
import os
from PIL import Image, ImageChops, ImageDraw

SIZE, SS = 1024, 4                      # final size, supersampling factor
S = SIZE * SS
R = int(0.232 * S)                      # circle radius
CY = S // 2
LEFT, RIGHT = int(0.385 * S), int(0.615 * S)

# (background or None for transparent, left circle, right circle, overlap)
VARIANTS = {
    # Light: warm paper, accent and ink.
    "AppIcon.png": ((247, 241, 234), (221, 106, 70), (43, 39, 36), (128, 52, 30)),
    # Dark: no background (iOS puts its own dark backdrop behind it, as Apple asks for dark icons); the ink circle
    # turns into warm paper so it stays visible, the accent is a little lighter, the overlap glows softly.
    "AppIcon-Dark.png": (None, (232, 124, 88), (236, 228, 218), (246, 178, 146)),
    # Tinted: grey levels on transparent; iOS colours them with the user's tint.
    "AppIcon-Tinted.png": (None, (255, 255, 255), (150, 150, 150), (205, 205, 205)),
}


def circle_mask(cx):
    m = Image.new("L", (S, S), 0)
    ImageDraw.Draw(m).ellipse((cx - R, CY - R, cx + R, CY + R), fill=255)
    return m


left, right = circle_mask(LEFT), circle_mask(RIGHT)
both = ImageChops.multiply(left, right)  # the lens where the two overlap

folder = os.path.normpath(os.path.join(os.path.dirname(__file__), "..", "Duo", "Resources", "Assets.xcassets", "AppIcon.appiconset"))
for name, (paper, accent, ink, blend) in VARIANTS.items():
    if paper is None:
        img = Image.new("RGBA", (S, S), (0, 0, 0, 0))
        fill = lambda c: Image.new("RGBA", (S, S), c + (255,))
    else:
        img = Image.new("RGB", (S, S), paper)
        fill = lambda c: Image.new("RGB", (S, S), c)
    img.paste(fill(accent), mask=left)
    img.paste(fill(ink), mask=right)
    img.paste(fill(blend), mask=both)
    img = img.resize((SIZE, SIZE), Image.LANCZOS)
    out = os.path.join(folder, name)
    img.save(out, "PNG", optimize=True)
    print("wrote", out, img.size, img.mode)
