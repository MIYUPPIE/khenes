#!/usr/bin/env python3
"""Regenerate every brand raster from assets/LOGO/khenes-mark.svg.

Needs google-chrome (SVG rasteriser) and Pillow. Run from anywhere:
    python3 scripts/build_brand.py
"""
import base64
import shutil
import subprocess
import tempfile
from pathlib import Path

from PIL import Image, ImageDraw

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "assets/LOGO/khenes-mark.svg"
STATIC = ROOT / "priv/static"
FONT = STATIC / "fonts/newsreader-latin-wght-normal.woff2"
RED = (155, 15, 15, 255)  # --color-primary (light) and manifest theme_color
PAPER, INK = "#fbfaf8", "#171412"


def rasterise(svg: str, size: int, work: Path) -> Image.Image:
    page, shot = work / "page.svg", work / "shot.png"
    page.write_text(svg)
    chrome = shutil.which("google-chrome") or shutil.which("chromium")
    if not chrome:
        raise SystemExit("google-chrome or chromium is required")
    subprocess.run(
        [chrome, "--headless=new", "--disable-gpu", "--hide-scrollbars",
         "--force-device-scale-factor=1", "--default-background-color=00000000",
         f"--window-size={size},{size}", f"--screenshot={shot}", page.as_uri()],
        check=True, capture_output=True,
    )
    return Image.open(shot).convert("RGBA")


def fit(mark: Image.Image, size: int, fill: float, background=(0, 0, 0, 0)) -> Image.Image:
    """Centre the trimmed mark on a square canvas, its longest side = fill * size."""
    mark = mark.crop(mark.getbbox())
    scale = size * fill / max(mark.size)
    mark = mark.resize((round(mark.width * scale), round(mark.height * scale)), Image.LANCZOS)
    canvas = Image.new("RGBA", (size, size), background)
    canvas.alpha_composite(mark, ((size - mark.width) // 2, (size - mark.height) // 2))
    return canvas


def tile(mark: Image.Image, size: int, fill: float, rounded: bool) -> Image.Image:
    """White mark on a flat red square (rounded where the OS will not mask it)."""
    white = Image.new("RGBA", mark.size, (255, 255, 255, 255))
    white.putalpha(mark.getchannel("A"))
    square = fit(white, size, fill, RED)
    if rounded:
        big = Image.new("L", (size * 4, size * 4), 0)
        ImageDraw.Draw(big).rounded_rectangle((0, 0, size * 4 - 1, size * 4 - 1), radius=size * 0.8, fill=255)
        square.putalpha(big.resize((size, size), Image.LANCZOS))
    return square


def main() -> None:
    source = SOURCE.read_text()
    inner = source[source.index(">") + 1 : source.rindex("</svg>")]
    font = base64.b64encode(FONT.read_bytes()).decode()
    lockup = (
        '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2000 2000" width="2000" height="2000">'
        f"<style>@font-face{{font-family:N;font-weight:200 800;src:url(data:font/woff2;base64,{font})}}"
        "text{font-family:N;text-anchor:middle}</style>"
        f'<rect width="2000" height="2000" fill="{PAPER}"/>'
        f'<g transform="translate(645 330) scale(0.7)">{inner}</g>'
        f'<text x="1000" y="1450" font-size="330" font-weight="600" fill="{INK}">Khenes</text>'
        f'<text x="1000" y="1600" font-size="96" font-style="italic" fill="{INK}">The gathering place</text>'
        "</svg>"
    )
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        mark = rasterise(source.replace('width="1000" height="1000"', 'width="2000" height="2000"', 1), 2000, work)
        rasterise(lockup, 2000, work).save(ROOT / "assets/LOGO/khenes.png", optimize=True)

    icons = STATIC / "images/icons"
    tile(mark, 192, 0.62, True).save(icons / "icon-192.png", optimize=True)
    tile(mark, 512, 0.62, True).save(icons / "icon-512.png", optimize=True)
    # maskable and apple: the OS rounds these, and may crop to the central 80%
    tile(mark, 512, 0.52, False).save(icons / "icon-maskable-512.png", optimize=True)
    tile(mark, 180, 0.60, False).save(icons / "apple-touch-icon.png", optimize=True)
    tile(mark, 48, 0.70, True).save(STATIC / "favicon.ico", sizes=[(16, 16), (32, 32), (48, 48)])


if __name__ == "__main__":
    main()
