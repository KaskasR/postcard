#!/usr/bin/env python3
"""Build App/TravelWrapped/Resources/borders.json from Natural Earth 50m admin-0 countries.

Usage: python3 -I tools/make_borders.py <countries.geojson> <out.json>
(get the GeoJSON with tools/textures/fetch_sources.sh)

Output: {"FR": [[lon, lat, lon, lat, ...], ...], ...}: outer rings only, simplified
(Douglas-Peucker, ~0.03 deg), rounded to 0.01 deg, tiny islands dropped. Used to trace a
country's border the first time a video enters it. Natural Earth is public domain.
"""
import json
import math
import sys


def perp(p, a, b):
    (x, y), (x1, y1), (x2, y2) = p, a, b
    dx, dy = x2 - x1, y2 - y1
    if dx == 0 and dy == 0:
        return math.hypot(x - x1, y - y1)
    t = max(0, min(1, ((x - x1) * dx + (y - y1) * dy) / (dx * dx + dy * dy)))
    return math.hypot(x - (x1 + t * dx), y - (y1 + t * dy))


def simplify(pts, tol):
    if len(pts) < 3:
        return pts
    keep = [False] * len(pts)
    keep[0] = keep[-1] = True
    stack = [(0, len(pts) - 1)]
    while stack:
        i, j = stack.pop()
        best, k = 0, -1
        for m in range(i + 1, j):
            d = perp(pts[m], pts[i], pts[j])
            if d > best:
                best, k = d, m
        if best > tol and k > 0:
            keep[k] = True
            stack += [(i, k), (k, j)]
    return [p for p, f in zip(pts, keep) if f]


def perimeter(r):
    return sum(math.hypot(r[i][0] - r[i - 1][0], r[i][1] - r[i - 1][1]) for i in range(1, len(r)))


def main(src, out):
    data = json.load(open(src))
    result = {}
    for f in data["features"]:
        p = f["properties"]
        cc = p.get("ISO_A2_EH") or p.get("ISO_A2")
        if not cc or cc == "-99" or len(cc) != 2:
            continue
        g = f["geometry"]
        polys = g["coordinates"] if g["type"] == "MultiPolygon" else [g["coordinates"]]
        rings = [poly[0] for poly in polys]
        biggest = max(perimeter(r) for r in rings)
        kept = []
        for r in sorted(rings, key=perimeter, reverse=True):
            if perimeter(r) < max(0.06 * biggest, 1.2) and kept:
                continue
            s = simplify(r, 0.03)
            if len(s) >= 4:
                kept.append([round(v, 2) for pt in s for v in pt])
            if len(kept) >= 12:
                break
        if kept:
            result.setdefault(cc, []).extend(kept)
    json.dump(result, open(out, "w"), separators=(",", ":"))
    print(len(result), "countries")


if __name__ == "__main__":
    main(sys.argv[1], sys.argv[2])
