"""Build App/TravelWrapped/Resources/cities.json from GeoNames cities15000.txt.

Usage: python3 -I tools/make_cities.py <path/to/cities15000.txt> <out.json>
Data: GeoNames (https://www.geonames.org), CC BY 4.0.
Keeps real cities (no city sections like Tokyo's wards) with population >= 300,000.
"""
import json, sys

src, out = sys.argv[1], sys.argv[2]
keep = {"PPL", "PPLA", "PPLA2", "PPLA3", "PPLC", "PPLG"}
rows = []
with open(src, encoding="utf-8") as f:
    for line in f:
        c = line.rstrip("\n").split("\t")
        if len(c) < 15 or c[7] not in keep:
            continue
        pop = int(c[14] or 0)
        if pop < 300_000:
            continue
        rows.append([c[1], round(float(c[4]), 4), round(float(c[5]), 4), pop, c[8]])
rows.sort(key=lambda r: -r[3])
with open(out, "w", encoding="utf-8") as f:
    json.dump(rows, f, ensure_ascii=False, separators=(",", ":"))
print(len(rows), "cities")
