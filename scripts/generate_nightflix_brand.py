#!/usr/bin/env python3
"""Generate NightFlix launcher assets from the transparent SVG master mark."""
from pathlib import Path
from PIL import Image
import cairosvg
import io

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "OneDrive/Desktop/movie_bot/movie_app_android"
BRAND = APP / "assets/branding"
SVG = BRAND / "nightflix_mark.svg"
BRAND.mkdir(parents=True, exist_ok=True)

mark = Image.open(io.BytesIO(
    cairosvg.svg2png(url=str(SVG), output_width=1024, output_height=1024)
)).convert("RGBA")

def render_icon(size: int) -> Image.Image:
    canvas = Image.new("RGBA", (1024, 1024), (9, 10, 16, 255))
    mark_size = 700
    scaled = mark.resize((mark_size, mark_size), Image.Resampling.LANCZOS)
    canvas.alpha_composite(scaled, ((1024 - mark_size) // 2, (1024 - mark_size) // 2))
    return canvas.resize((size, size), Image.Resampling.LANCZOS)

def save(path: Path, size: int):
    path.parent.mkdir(parents=True, exist_ok=True)
    render_icon(size).save(path, "PNG", optimize=True)

# Flutter and Android launcher assets use a consistent dark tile behind the transparent mark.
save(APP / "android/app/src/main/res/drawable/launch_image.png", 768)
save(APP / "android/app/src/main/res/drawable-v21/launch_image.png", 768)
save(APP / "web/favicon.png", 64)\n# In-app BrandMark reads this asset; keep it in sync with launcher and splash art.\nsave(BRAND / "app_icon.png", 512)

density_sizes = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
res = APP / "android/app/src/main/res"
for density, size in density_sizes.items():
    save(res / f"mipmap-{density}/ic_launcher.png", size)
    save(res / f"mipmap-{density}/ic_launcher_round.png", size)

web_icons = APP / "web/icons"
for name, size in (("Icon-192.png", 192), ("Icon-512.png", 512),
                   ("Icon-maskable-192.png", 192), ("Icon-maskable-512.png", 512)):
    save(web_icons / name, size)

print("Generated NightFlix brand assets: Flutter, Android launcher, and PWA icons.")
