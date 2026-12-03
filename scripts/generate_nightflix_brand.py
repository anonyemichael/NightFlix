#!/usr/bin/env python3
"""Generate consistently sized NightFlix brand assets from the canonical SVG mark."""
from pathlib import Path
from PIL import Image
import cairosvg
import io

ROOT = Path(__file__).resolve().parents[1]
APP = ROOT / "OneDrive/Desktop/movie_bot/movie_app_android"
BRAND = APP / "assets/branding"
SVG = BRAND / "nightflix_mark.svg"
BRAND.mkdir(parents=True, exist_ok=True)

master = Image.open(io.BytesIO(cairosvg.svg2png(url=str(SVG), output_width=1024, output_height=1024))).convert("RGBA")

def save(path: Path, size: int):
    path.parent.mkdir(parents=True, exist_ok=True)
    master.resize((size, size), Image.Resampling.LANCZOS).save(path, "PNG", optimize=True)

# Flutter home header and animated splash both use this crisp square master.
save(BRAND / "app_icon.png", 512)
save(BRAND / "app_icon_round.png", 512)
save(BRAND / "splash_screen.png", 768)

# Native Android launcher density buckets (legacy and round launcher icons).
density_sizes = {"mdpi": 48, "hdpi": 72, "xhdpi": 96, "xxhdpi": 144, "xxxhdpi": 192}
res = APP / "android/app/src/main/res"
for density, size in density_sizes.items():
    save(res / f"mipmap-{density}/ic_launcher.png", size)
    save(res / f"mipmap-{density}/ic_launcher_round.png", size)

# PWA icon sizes. Keep the mark centered and identical across install surfaces.
web_icons = APP / "web/icons"
for name, size in (("Icon-192.png", 192), ("Icon-512.png", 512),
                   ("Icon-maskable-192.png", 192), ("Icon-maskable-512.png", 512)):
    save(web_icons / name, size)

print("Generated NightFlix brand assets: Flutter, Android launcher, and PWA icons.")
