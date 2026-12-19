#!/bin/sh
# Download the public-domain source rasters/vectors into <src_dir> (a fresh, empty folder).
# Usage: sh fetch_sources.sh <src_dir>
set -eu
SRC=${1:?usage: fetch_sources.sh <src_dir>}
mkdir -p "$SRC"
cd "$SRC"
curl -fsSL -o bmng.jpg "https://assets.science.nasa.gov/content/dam/science/esd/eo/images/bmng/bmng-topography-bathymetry/july/world.topo.bathy.200407.3x5400x2700.jpg"
curl -fsSL -o blackmarble.jpg "https://assets.science.nasa.gov/content/dam/science/esd/eo/images/imagerecords/144000/144898/BlackMarble_2016_3km.jpg"
curl -fsSL -o hyp.zip "https://naciscdn.org/naturalearth/50m/raster/HYP_50M_SR_W.zip"
curl -fsSL -o gray.zip "https://naciscdn.org/naturalearth/50m/raster/GRAY_50M_SR_OB.zip"
curl -fsSL -o countries.geojson "https://raw.githubusercontent.com/nvkelso/natural-earth-vector/master/geojson/ne_50m_admin_0_countries.geojson"
mkdir -p hyp gray
unzip -oq hyp.zip -d hyp
unzip -oq gray.zip -d gray
ls -la "$SRC"
