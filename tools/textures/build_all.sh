#!/bin/sh
# Build all six globe textures (+ 512x256 thumbnails) and install them as image sets.
# Usage: sh build_all.sh <src_dir> <Assets.xcassets dir> [python]
#   python defaults to `python3`; it needs Pillow and numpy.
set -eu
SRC=${1:?usage: build_all.sh <src_dir> <xcassets_dir> [python]}
ASSETS=${2:?usage: build_all.sh <src_dir> <xcassets_dir> [python]}
PY=${3:-python3}
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=$(mktemp -d)
"$PY" -I "$HERE/photo_globes.py" "$SRC" "$OUT"
"$PY" -I "$HERE/vector_globes.py" "$SRC" "$OUT"
for name in satellite relief night pastel plum dots; do
  n="globe-$name"
  set_dir="$ASSETS/$n.imageset"
  thumb_dir="$ASSETS/$n-thumb.imageset"
  mkdir -p "$set_dir" "$thumb_dir"
  cp "$OUT/$n.jpg" "$set_dir/$n.jpg"
  if [ -f "$OUT/$n-thumb.jpg" ]; then   # dedicated thumbnail (globe-dots)
    cp "$OUT/$n-thumb.jpg" "$thumb_dir/$n-thumb.jpg"
  else
    magick "$OUT/$n.jpg" -filter Lanczos -resize 512x256! -quality 85 -strip "$thumb_dir/$n-thumb.jpg"
  fi
  for pair in "$set_dir:$n" "$thumb_dir:$n-thumb"; do
    d=${pair%%:*}; f=${pair#*:}
    cat > "$d/Contents.json" <<JSON
{
  "images" : [
    { "filename" : "$f.jpg", "idiom" : "universal" }
  ],
  "info" : { "author" : "xcode", "version" : 1 }
}
JSON
  done
done
rm -rf "$OUT"
for f in "$ASSETS"/globe-*.imageset/*.jpg; do magick identify -format "%f %wx%h %b\n" "$f"; done
