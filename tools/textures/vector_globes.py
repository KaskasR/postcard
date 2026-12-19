#!/usr/bin/env python3
"""Build the illustrated globe textures (pastel, plum, dots) from Natural Earth vectors.

Usage:
    python3 vector_globes.py <src_dir> <out_dir>

<src_dir> must contain (see README.md for the URLs):
    countries.geojson            Natural Earth 50m admin 0 countries (GeoJSON)
    gray/GRAY_50M_SR_OB.tif      Natural Earth Gray Earth shaded relief, 10800x5400

Writes globe-pastel.jpg, globe-plum.jpg, globe-dots.jpg (4096x2048, equirectangular:
lon -180 at x=0, lat +90 at y=0) and globe-dots-thumb.jpg (512x256) to <out_dir>. Needs Pillow + numpy, and ImageMagick
(`magick`) on PATH to read the GeoTIFF.

Polygons are rasterised with PIL at 2x and box-downsampled for anti-aliasing. Rings are
unwrapped in longitude and also drawn shifted by +-360 degrees when they spill over the
edge, so polygons that cross the antimeridian never streak across the map. Holes are
cleared after the exterior of their own country is drawn; countries are drawn largest
first so an enclave (Lesotho, San Marino, ...) is painted after the hole that contains it.
"""
import json
import os
import subprocess
import sys
import tempfile

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

Image.MAX_IMAGE_PIXELS = None
W, H = 4096, 2048
SS = 2
WS, HS = W * SS, H * SS
QUALITY = 85


def hex_rgb(h):
    h = h.lstrip("#")
    return np.array([int(h[i:i + 2], 16) for i in (0, 2, 4)], np.float32)


def save(arr, out_dir, name, downsample=True):
    img = Image.fromarray(np.clip(arr + 0.5, 0, 255).astype(np.uint8), "RGB")
    if downsample and img.size != (W, H):
        img = img.reduce(SS)
    path = os.path.join(out_dir, name + ".jpg")
    img.save(path, "JPEG", quality=QUALITY, optimize=True)
    print(f"{path}: {img.size[0]}x{img.size[1]}, {os.path.getsize(path) / 1e6:.2f} MB")


# ---------------------------------------------------------------- geometry

def project_ring(ring):
    """Unwrap longitudes and project to supersampled pixel coordinates."""
    pts = []
    prev = None
    off = 0.0
    for lon, lat in ring:
        if prev is not None:
            d = lon - prev
            if d > 180:
                off -= 360
            elif d < -180:
                off += 360
        prev = lon
        x = (lon + off + 180.0) / 360.0 * WS
        y = (90.0 - lat) / 180.0 * HS
        pts.append((x, y))
    return pts


def shifted_copies(pts):
    xs = [p[0] for p in pts]
    shifts = [0.0]
    if min(xs) < 0:
        shifts.append(WS)
    if max(xs) > WS:
        shifts.append(-WS)
    return [[(x + s, y) for x, y in pts] for s in shifts]


def ring_area(pts):
    a = 0.0
    for (x0, y0), (x1, y1) in zip(pts, pts[1:] + pts[:1]):
        a += x0 * y1 - x1 * y0
    return abs(a) / 2


def load_countries(path):
    data = json.load(open(path))
    countries = []
    for f in data["features"]:
        g = f["geometry"]
        if g is None:
            continue
        polys = [g["coordinates"]] if g["type"] == "Polygon" else g["coordinates"]
        exteriors, holes = [], []
        for poly in polys:
            exteriors.append(project_ring(poly[0]))
            holes.extend(project_ring(r) for r in poly[1:])
        area = sum(ring_area(r) for r in exteriors)
        countries.append({"name": f["properties"].get("NAME", "?"), "ext": exteriors,
                          "holes": holes, "area": area})
    countries.sort(key=lambda c: -c["area"])
    return countries


def rasterise_labels(countries):
    """int32 label image at SS resolution: 0 = ocean, i+1 = countries[i]."""
    img = Image.new("I", (WS, HS), 0)
    d = ImageDraw.Draw(img)
    for i, c in enumerate(countries):
        for ring in c["ext"]:
            for pts in shifted_copies(ring):
                if len(pts) >= 3:
                    d.polygon(pts, fill=i + 1)
        for ring in c["holes"]:
            for pts in shifted_copies(ring):
                if len(pts) >= 3:
                    d.polygon(pts, fill=0)
    return np.asarray(img, dtype=np.int32)


def blur(mask01, radius):
    """Gaussian blur of a float [0,1] mask, returns float [0,1]."""
    img = Image.fromarray((mask01 * 255).astype(np.uint8), "L")
    img = img.filter(ImageFilter.GaussianBlur(radius))
    return np.asarray(img, np.float32) / 255.0


def lat_grid():
    lat = 90.0 - (np.arange(HS, dtype=np.float32) + 0.5) / HS * 180.0
    return lat[:, None]


def mix(a, b, t):
    return a + (b - a) * t


def load_gray_relief(src):
    tif = os.path.join(src, "gray", "GRAY_50M_SR_OB.tif")
    with tempfile.TemporaryDirectory() as tmp:
        png = os.path.join(tmp, "gray.png")
        subprocess.run(["magick", tif + "[0]", "-filter", "Lanczos", "-resize", f"{WS}x{HS}!",
                        "-colorspace", "Gray", png], check=True)
        g = np.asarray(Image.open(png).convert("L"), np.float32) / 255.0
    return g


# ---------------------------------------------------------------- pastel

PASTELS = ["#FFCBA4",  # peach
           "#B8E6CF",  # mint
           "#FFEB9C",  # butter yellow
           "#D5C3F0",  # lilac
           "#FFB5BF",  # coral pink
           "#C5D9AE"]  # sage


def colour_graph(labels, countries, ncolours, skip):
    n = len(countries)
    adj = [set() for _ in range(n + 1)]
    for a, b in ((labels, np.roll(labels, -1, axis=1)), (labels[:-1], labels[1:])):
        m = (a != b) & (a > 0) & (b > 0)
        pairs = np.unique(np.stack([a[m], b[m]], 1), axis=0)
        for x, y in pairs:
            adj[x].add(y)
            adj[y].add(x)
    order = sorted(range(1, n + 1), key=lambda i: (-len(adj[i]), -countries[i - 1]["area"]))
    colour = {}
    usage = [0] * ncolours
    for i in order:
        if i in skip:
            continue
        used = {colour[j] for j in adj[i] if j in colour}
        free = [c for c in range(ncolours) if c not in used] or list(range(ncolours))
        c = min(free, key=lambda c: (usage[c], c))
        colour[i] = c
        usage[c] += 1
    clashes = sum(1 for i in colour for j in adj[i] if j in colour and colour[j] == colour[i]) // 2
    print(f"  colouring: {len(colour)} countries, {clashes} neighbour clashes, usage {usage}")
    return colour


def pastel(labels, countries, out):
    land = labels > 0
    lat = lat_grid()
    t = (np.abs(lat) / 90.0) ** 1.6
    ocean = mix(hex_rgb("#9FD3F2"), hex_rgb("#7DBDE6"), t[..., None])
    img = np.broadcast_to(ocean, (HS, WS, 3)).copy()

    landf = land.astype(np.float32)
    # Coastline: a crisp deeper-blue band plus a soft halo, on the ocean side.
    near = blur(landf, 1.6 * SS)
    halo = blur(landf, 8.0 * SS)
    band = np.clip(near * 5.0, 0, 1)
    sea_tint = np.clip(halo * 1.5, 0, 1) * 0.30
    coast = hex_rgb("#6FB3DF")
    img = mix(img, coast, np.maximum(band, sea_tint)[..., None])

    antarctica = {i + 1 for i, c in enumerate(countries) if c["name"] == "Antarctica"}
    colour = colour_graph(labels, countries, len(PASTELS), antarctica)
    lut = np.zeros((len(countries) + 1, 3), np.float32)
    pal = [hex_rgb(h) for h in PASTELS]
    for i, c in colour.items():
        lut[i] = pal[c]
    for i in antarctica:
        lut[i] = hex_rgb("#F3F6FA")
    fill = lut[labels]
    # Soft inner shadow along the coast so land looks slightly raised.
    inner = 1.0 - blur(landf, 4.0 * SS)
    fill = fill * (1.0 - 0.18 * np.clip(inner * 2.0, 0, 1))[..., None]
    img = np.where(land[..., None], fill, img)

    # Thin white borders between countries (about 2px at 4096 wide).
    # Only land/land edges: coastlines keep the blue outline.
    right = np.roll(labels, -1, axis=1)
    e = (labels != right) & (labels > 0) & (right > 0)
    e[:-1] |= (labels[:-1] != labels[1:]) & (labels[:-1] > 0) & (labels[1:] > 0)
    e = e | np.roll(e, 1, axis=1)
    e[1:] |= e[:-1]
    eb = np.clip(blur(e.astype(np.float32), 0.8 * SS) * 2.2, 0, 1) * land
    img = mix(img, np.float32(255), (eb * 0.95)[..., None])

    # Paper grain (at output resolution, applied after downsampling).
    small = Image.fromarray(np.clip(img + 0.5, 0, 255).astype(np.uint8)).reduce(SS)
    arr = np.asarray(small, np.float32)
    rng = np.random.default_rng(7)
    grain = rng.normal(0, 2.2, (H, W, 1)).astype(np.float32)
    save(arr + grain, out, "globe-pastel", downsample=False)


# ---------------------------------------------------------------- plum

def graticule_mask(step=15, width_px=1.4):
    m = np.zeros((HS, WS), np.float32)
    hw = width_px * SS / 2
    xs = np.arange(WS, dtype=np.float32) + 0.5
    ys = np.arange(HS, dtype=np.float32) + 0.5
    for lon in range(-180, 181, step):
        x = (lon + 180) / 360 * WS
        col = np.clip(hw + 0.5 - np.abs(xs - x), 0, 1)
        m = np.maximum(m, col[None, :])
    for lat in range(-90 + step, 90, step):
        y = (90 - lat) / 180 * HS
        row = np.clip(hw + 0.5 - np.abs(ys - y), 0, 1)
        m = np.maximum(m, row[:, None])
    return m


def plum(labels, gray, out):
    land = labels > 0
    landf = land.astype(np.float32)
    img = np.empty((HS, WS, 3), np.float32)
    img[:] = hex_rgb("#1E1522")
    img = mix(img, hex_rgb("#2A1F30"), graticule_mask()[..., None])

    # Land: lilac-mauve ramp driven by the shaded relief, then a low-opacity multiply.
    vals = gray[land]
    flat = float(np.median(vals))
    t = np.clip(0.30 + (gray - flat) * 3.0, 0, 1)
    lat = lat_grid()
    t = np.clip(t + (np.abs(lat) / 90.0) ** 2 * 0.35, 0, 1)  # a touch lighter towards the poles
    base = mix(hex_rgb("#8E6FA8"), hex_rgb("#B79AD0"), t[..., None])
    mult = (1.0 - 0.35) + 0.35 * np.clip(gray / max(flat, 1e-3), 0, 1.25)
    landcol = base * mult[..., None]
    img = np.where(land[..., None], landcol, img)

    # Thin lighter coastline on the land side (about 1.5px at 4096 wide).
    inner = 1.0 - blur(landf, 1.2 * SS)
    coast = np.clip(inner * 4.0, 0, 1) * landf
    img = mix(img, hex_rgb("#D6BFF0"), (coast * 0.9)[..., None])
    save(img, out, "globe-plum")


# ---------------------------------------------------------------- dots

def dots(labels, out, name="globe-dots", size=(W, H), ss=SS, spacing=0.6, radius_frac=0.35,
         alpha=0.85, flat=False):
    """Lilac dots on land. `labels` is the SS-resolution label image; it is only sampled.

    flat=False (the globe texture): dots per row shrink with cos(lat) and each dot is
    stretched by 1/cos(lat) so the grid looks even and the dots round on the sphere.
    flat=True (the flat picker thumbnail): a plain regular lat/lon grid of round dots.
    """
    w, h = size
    ws, hs = w * ss, h * ss
    land_full = labels > 0
    # Land mask at this render size (nearest sample of the label image).
    yi = ((np.arange(hs) + 0.5) / hs * HS).astype(int)
    xi = ((np.arange(ws) + 0.5) / ws * WS).astype(int)
    land = land_full[yi][:, xi]
    img = np.where(land[..., None], hex_rgb("#120C15"), hex_rgb("#1B1320")).astype(np.float32)

    layer = Image.new("L", (ws, hs), 0)
    d = ImageDraw.Draw(layer)
    r_deg = spacing * radius_frac
    ry = r_deg / 180.0 * hs
    rows = int(round(180 / spacing))
    count = 0
    for i in range(rows):
        lat = 90.0 - spacing * (i + 0.5)
        c = np.cos(np.radians(lat))
        if flat:
            n = int(round(360.0 / spacing))
            rx = ry * ws / 360.0 / (hs / 180.0)
        else:
            n = max(1, int(round(360.0 * c / spacing)))
            # Longitude radius grows by 1/cos(lat) so the dot is round on the sphere.
            rx = min(r_deg / max(c, 1e-6), 0.45 * 360.0 / n) / 360.0 * ws
        y = (90.0 - lat) / 180.0 * hs
        for j in range(n):
            lon = -180.0 + (j + 0.5) * 360.0 / n
            x = (lon + 180.0) / 360.0 * ws
            if not land_full[min(HS - 1, int(y / hs * HS)), min(WS - 1, int(x / ws * WS))]:
                continue
            count += 1
            for s in (0.0, ws, -ws):
                if x + s + rx < 0 or x + s - rx > ws:
                    continue
                d.ellipse([x + s - rx, y - ry, x + s + rx, y + ry], fill=255)
    print(f"  {name}: {count} land dots")
    a = np.asarray(layer, np.float32)[..., None] / 255.0 * alpha
    img = mix(img, hex_rgb("#C9A8FF"), a)
    small = Image.fromarray(np.clip(img + 0.5, 0, 255).astype(np.uint8)).reduce(ss)
    save(np.asarray(small, np.float32), out, name, downsample=False)


if __name__ == "__main__":
    if len(sys.argv) != 3:
        sys.exit(__doc__)
    src, out = sys.argv[1], sys.argv[2]
    os.makedirs(out, exist_ok=True)
    countries = load_countries(os.path.join(src, "countries.geojson"))
    labels = rasterise_labels(countries)
    print(f"rasterised {len(countries)} countries, land {np.mean(labels > 0) * 100:.1f}% of pixels")
    pastel(labels, countries, out)
    plum(labels, load_gray_relief(src), out)
    dots(labels, out)
    # The full texture moires when shrunk, so the picker thumbnail gets its own coarser grid.
    dots(labels, out, name="globe-dots-thumb", size=(512, 256), ss=4, spacing=2.4,
         radius_frac=0.32, flat=True)
