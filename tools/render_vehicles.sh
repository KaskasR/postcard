#!/bin/zsh
# Build the Mac Catalyst app and render the vehicle sets to <outdir>/sheet-<set>.png
# (4 transports x 2 views: top row = 3/4 hero view, bottom row = the reel's top-down view).
# Usage: tools/render_vehicles.sh <outdir> [set]      DD=<derived data dir> to override
set -e
OUT=${1:?outdir}; SET=${2:-}
DD=${DD:-/private/tmp/claude-501/s/451632176825/scratchpad/dd-cat}
cd "$(dirname $0)/../App"
xcodebuild -project TravelWrapped.xcodeproj -scheme TravelWrapped -destination 'platform=macOS,variant=Mac Catalyst' \
  -derivedDataPath $DD CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual CODE_SIGNING_ALLOWED=NO build > $OUT.build.log 2>&1 || { grep -E "error:" $OUT.build.log | sort -u; exit 1; }
rm -rf $OUT; mkdir -p $OUT
APP=$DD/Build/Products/Debug-maccatalyst/TravelWrapped.app/Contents/MacOS/TravelWrapped
ARGS=(-renderFrames $OUT -vehicles); [[ -n $SET ]] && ARGS+=(-set $SET)
$APP $ARGS > $OUT.run.log 2>&1 &
PID=$!
for i in $(seq 1 120); do sleep 1; kill -0 $PID 2>/dev/null || break; done
kill $PID 2>/dev/null || true
cd $OUT
for s in classic toy paper retro; do
  ls veh-$s-*.png >/dev/null 2>&1 || continue
  magick montage -label "" veh-$s-{flight,drive,train,boat}-hero.png veh-$s-{flight,drive,train,boat}-reel.png -tile 4x2 -geometry 360x360+2+2 -background "#000" sheet-$s.png 2>/dev/null || true
done
ls sheet-*.png
