#!/usr/bin/env python3
"""Build the photographic globe textures (satellite, night, relief).

Usage:
    python3 photo_globes.py <src_dir> <out_dir>

<src_dir> must contain (see README.md for the URLs):
    bmng.jpg                     NASA Blue Marble NG, July 2004, topo + bathy, 5400x2700
    blackmarble.jpg              NASA Black Marble 2016, 13500x6750
    hyp/HYP_50M_SR_W.tif         Natural Earth cross-blended hypsometric tints, 10800x5400

Writes globe-satellite.jpg, globe-night.jpg, globe-relief.jpg (4096x2048) to <out_dir>.
Needs Pillow + numpy and ImageMagick (`magick`) on PATH for the GeoTIFF.
"""
import os
import subprocess
import sys
import tempfile

import numpy as np
from PIL import Image, ImageEnhance

Image.MAX_IMAGE_PIXELS = None
W, H = 4096, 2048
QUALITY = 85


def save(img, out_dir, name):
    path = os.path.join(out_dir, name + ".jpg")
    img.convert("RGB").save(path, "JPEG", quality=QUALITY, optimize=True, progressive=False)
    print(f"{path}: {img.size[0]}x{img.size[1]}, {os.path.getsize(path) / 1e6:.2f} MB")


def satellite(src, out):
    img = Image.open(os.path.join(src, "bmng.jpg")).convert("RGB")
    img = img.resize((W, H), Image.LANCZOS)
    img = ImageEnhance.Color(img).enhance(1.18)
    img = ImageEnhance.Contrast(img).enhance(1.08)
    save(img, out, "globe-satellite")


def night(src, out):
    img = Image.open(os.path.join(src, "blackmarble.jpg")).convert("RGB")
    img = img.resize((W, H), Image.LANCZOS)
    a = np.asarray(img).astype(np.float32) / 255.0
    # Brighten the lights: gain + gamma lift on the bright end only.
    lum = a.mean(axis=2, keepdims=True)
    lights = np.clip(a * 1.25, 0, 1) ** 0.85
    t = np.clip((lum - 0.04) / 0.12, 0, 1)  # 0 in the dark ocean, 1 on lit land
    a = a * (1 - t) + lights * t
    # Keep the dark areas a very dark navy, never pure black, so the sphere reads.
    # The source ocean is about (5,5,15); push it towards (9,13,32) and fade the lift out on land.
    navy = np.array([4, 8, 17], np.float32) / 255.0
    lum = a.mean(axis=2, keepdims=True)
    a = a + navy * (1 - np.clip(lum / 0.25, 0, 1))
    save(Image.fromarray((np.clip(a, 0, 1) * 255 + 0.5).astype(np.uint8)), out, "globe-night")


def relief(src, out):
    tif = os.path.join(src, "hyp", "HYP_50M_SR_W.tif")
    with tempfile.TemporaryDirectory() as tmp:
        png = os.path.join(tmp, "hyp.png")
        subprocess.run(["magick", tif + "[0]", "-resize", f"{W}x{H}!", "-filter", "Lanczos",
                        "-colorspace", "sRGB", "-type", "TrueColor", png], check=True)
        img = Image.open(png).convert("RGB")
        img.load()
    img = ImageEnhance.Color(img).enhance(1.06)
    save(img, out, "globe-relief")


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    src, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    satellite(src, out)
    night(src, out)
    relief(src, out)
