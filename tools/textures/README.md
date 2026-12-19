# Globe textures

Builds the six equirectangular globe textures used by `GlobeStyle` (`globe-satellite`,
`globe-relief`, `globe-night`, `globe-pastel`, `globe-plum`, `globe-dots`; 4096x2048 JPEG,
quality 85, lon -180 at x=0, lat +90 at y=0) plus a 512x256 `<name>-thumb` image set for each,
and writes them into the asset catalog. Sources and attribution: `App/TravelWrapped/CREDITS.md`.

## Regenerate

Needs ImageMagick (`magick`), `curl`, `unzip`, and a Python 3 with Pillow + numpy.

```sh
python3 -m venv /tmp/globe-venv && /tmp/globe-venv/bin/pip install pillow numpy
sh tools/textures/fetch_sources.sh /tmp/globe-src          # ~140 MB download, a fresh folder
sh tools/textures/build_all.sh /tmp/globe-src App/TravelWrapped/Assets.xcassets /tmp/globe-venv/bin/python
```

`build_all.sh` overwrites the `globe-*.imageset` folders (image + `Contents.json`) and prints the
size of every file. A full run takes about 30 s.

## Files

- `fetch_sources.sh <src_dir>`: downloads NASA Blue Marble NG (July 2004, topo + bathy,
  5400x2700), NASA Black Marble 2016 (13500x6750), Natural Earth `HYP_50M_SR_W` and
  `GRAY_50M_SR_OB` (GeoTIFF, 10800x5400) and the Natural Earth 50m countries GeoJSON.
- `photo_globes.py <src_dir> <out_dir>`: satellite (Lanczos downscale, saturation x1.18,
  contrast x1.08), night (lights brightened with a gain/gamma, dark areas lifted to navy about
  `#090C1F`), relief (TIF converted with `magick`, saturation x1.06).
- `vector_globes.py <src_dir> <out_dir>`: rasterises the countries at 2x (8192x4096) with PIL
  and box-downsamples. Rings are unwrapped in longitude and redrawn shifted by +-360 degrees when
  they spill over the edge, so nothing streaks across the antimeridian; holes are cleared per
  country and countries are drawn largest first so enclaves survive. Antarctica's ring runs
  along -89.999 and fills as one shape.
  - pastel: sky-blue ocean deepening toward the poles, six pastels assigned by greedy graph
    colouring of the pixel adjacency (0 neighbour clashes), white 2px borders between
    countries, `#6FB3DF` coastline band and halo, soft inner shadow, white Antarctica,
    light paper grain.
  - plum: `#1E1522` ocean with `#2A1F30` graticule every 15 degrees, land ramp
    `#8E6FA8` to `#B79AD0` driven by Gray Earth relief plus a 35% relief multiply,
    `#D6BFF0` coastline.
  - dots: `#1B1320` ocean, `#120C15` land, `#C9A8FF` dots at 85% alpha every 0.6 degrees of
    latitude; each row has `round(360 cos(lat) / 0.6)` dots and each dot is stretched by
    `1/cos(lat)` so it is round and evenly spaced on the sphere. The picker thumbnail
    (`globe-dots-thumb`) is drawn separately as a flat 2.4 degree grid because the full
    texture moires when shrunk.
- `build_all.sh <src_dir> <xcassets_dir> [python]`: runs both scripts, makes the thumbnails
  (Lanczos resize, except the dedicated dots thumbnail) and writes the image sets.
