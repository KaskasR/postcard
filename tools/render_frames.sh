#!/bin/zsh
# Build the Mac Catalyst app and render sample reel frames + contact sheets.
# Usage: tools/render_frames.sh <outdir> [extra app args...]   e.g. -style night -video -dense
set -e
OUT=${1:?outdir}; shift
DD=${DD:-/private/tmp/claude-501/s/451632176825/scratchpad/dd-cat}
cd "$(dirname $0)/../App"
xcodebuild -project TravelWrapped.xcodeproj -scheme TravelWrapped -destination 'platform=macOS,variant=Mac Catalyst' \
  -derivedDataPath $DD CODE_SIGN_IDENTITY=- DEVELOPMENT_TEAM= CODE_SIGN_STYLE=Manual build > $OUT.build.log 2>&1 || { grep -E "error:" $OUT.build.log | sort -u; exit 1; }
rm -rf $OUT
APP=$DD/Build/Products/Debug-maccatalyst/TravelWrapped.app/Contents/MacOS/TravelWrapped
$APP -renderFrames $OUT "$@" > $OUT.run.log 2>&1 &
PID=$!
for i in $(seq 1 400); do sleep 1; kill -0 $PID 2>/dev/null || break; done
kill $PID 2>/dev/null || true
cat $OUT/log.txt
cd $OUT
FILES=(frame-*.jpg)
N=${#FILES[@]}
for ((s=0; s*15<N; s++)); do
  magick montage -label "" ${FILES[@]:$((s*15)):15} -tile 5x3 -geometry 270x480+4+4 -background "#000" sheet-$s.jpg 2>/dev/null || true
done
ls sheet-*.jpg
