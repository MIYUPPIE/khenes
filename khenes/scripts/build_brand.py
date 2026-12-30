#!/usr/bin/env python3
"""Regenerate every brand raster from assets/LOGO/khenes-mark.svg.

Needs google-chrome (SVG rasteriser) and Pillow. Run from anywhere:
    python3 scripts/build_brand.py
"""
import shutil
import subprocess
import tempfile
from pathlib import Path

from PIL import Image

ROOT = Path(__file__).resolve().parent.parent
SOURCE = ROOT / "assets/LOGO/khenes-mark.svg"
STATIC = ROOT / "priv/static"
DARK = (26, 26, 26, 255)  # manifest.webmanifest background_color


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


def main() -> None:
    source = SOURCE.read_text()
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        mark = rasterise(source.replace('width="1000" height="1000"', 'width="2000" height="2000"', 1), 2000, work)

        inner = source[source.index(">") + 1 : source.rindex("</svg>")]
        lockup = (
            '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 2000 2000" width="2000" height="2000">'
            f'<g transform="translate(600 480) scale(0.8)">{inner}</g>'
            '<g font-family="\'Open Sans\', \'Noto Sans\', sans-serif" text-anchor="middle">'
            '<text x="1010" y="1525" font-size="220" letter-spacing="20" fill="#aa0303">KHENES</text>'
            '<text x="1000" y="1615" font-size="74" fill="#ff1a1a">The gathering place...</text>'
            "</g></svg>"
        )
        rasterise(lockup, 2000, work).save(ROOT / "assets/LOGO/khenes.png", optimize=True)

        fit(mark, 867, 0.95).save(STATIC / "images/khenes-mark.png", optimize=True)
        icons = STATIC / "images/icons"
        fit(mark, 192, 0.92).save(icons / "icon-192.png", optimize=True)
        fit(mark, 512, 0.92).save(icons / "icon-512.png", optimize=True)
        # maskable: keep inside the central safe circle (80% of the width)
        fit(mark, 512, 0.56, DARK).save(icons / "icon-maskable-512.png", optimize=True)
        fit(mark, 180, 0.66, DARK).save(icons / "apple-touch-icon.png", optimize=True)
        fit(mark, 48, 0.98).save(STATIC / "favicon.ico", sizes=[(16, 16), (32, 32), (48, 48)])


if __name__ == "__main__":
    main()
