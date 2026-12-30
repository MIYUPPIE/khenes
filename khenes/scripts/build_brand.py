#!/usr/bin/env python3
"""Makes every icon from the original logo in assets/LOGO. Needs Pillow.

    python3 scripts/build_brand.py

The logo is red on white wherever a tile is needed, and on nothing at all in a
browser tab. priv/static/images/logo.svg is the same drawing traced as curves;
the pages use that one (logo/1 in core_components.ex).
"""
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
ORIGINAL = ROOT / "assets/LOGO/Asset 1Khenes.png"
STATIC = ROOT / "priv/static"
MARK = (0, 0, 4290, 4993)  # the two figures, without the name beside them
RED = (237, 31, 36)
CLEAR, WHITE = (255, 255, 255, 0), (255, 255, 255, 255)


def mark() -> Image.Image:
    """The figures as a mask. The original is 67 million pixels, so it is cut and
    shrunk while still one byte each."""
    Image.MAX_IMAGE_PIXELS = None
    original = Image.open(ORIGINAL)
    palette = original.getpalette("RGB")
    alpha = list(original.info["transparency"]) + [255] * 256
    red = [alpha[i] if palette[3 * i : 3 * i + 3] and palette[3 * i] > 118 else 0 for i in range(256)]
    figures = original.crop(MARK).point(red, "L")
    # the name's K starts where the second figure's foot ends, but higher up
    ImageDraw.Draw(figures).rectangle((3800, 1200, MARK[2], 3300), fill=0)
    return figures.reduce(2)


def icon(figures: Image.Image, size: int, fill: float, tile=CLEAR, rounded=False, ink_color=RED) -> Image.Image:
    """The figures centred on a square, their height = fill * size."""
    height = round(size * fill)
    small = figures.resize((round(figures.width * height / figures.height), height), Image.LANCZOS)
    square = Image.new("RGBA", (size, size), tile)
    ink = Image.new("RGBA", small.size, ink_color + (255,))
    ink.putalpha(small)
    square.alpha_composite(ink, ((size - small.width) // 2, (size - small.height) // 2))
    if rounded:
        corner = Image.new("L", (size * 4, size * 4), 0)
        ImageDraw.Draw(corner).rounded_rectangle((0, 0, size * 4 - 1, size * 4 - 1), radius=size * 0.8, fill=255)
        square.putalpha(corner.resize((size, size), Image.LANCZOS))
    return square


def main() -> None:
    figures = mark()
    icons = STATIC / "images/icons"
    icon(figures, 192, 0.68, WHITE, rounded=True).save(icons / "icon-192.png", optimize=True)
    icon(figures, 512, 0.68, WHITE, rounded=True).save(icons / "icon-512.png", optimize=True)
    # maskable and apple: the system rounds these, and may crop to the central 80%
    icon(figures, 512, 0.54, WHITE).save(icons / "icon-maskable-512.png", optimize=True)
    icon(figures, 180, 0.62, WHITE).save(icons / "apple-touch-icon.png", optimize=True)
    icon(figures, 64, 1.0).save(icons / "tab.png", optimize=True)
    # Android draws the small mark of a notification from its outline alone
    icon(figures, 96, 0.9, ink_color=(255, 255, 255)).save(icons / "badge.png", optimize=True)
    icon(figures, 48, 1.0).save(STATIC / "favicon.ico", sizes=[(16, 16), (32, 32), (48, 48)])


if __name__ == "__main__":
    main()
