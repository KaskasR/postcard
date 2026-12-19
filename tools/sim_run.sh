#!/bin/zsh
# Build for the iOS simulator, install and launch with the given app arguments.
# Usage: tools/sim_run.sh [-demo] [-tab explore] [-reel] ...
UDID=${UDID:-110C5AF1-5884-48AE-9188-28F1814CEB8F}
DD=${DD:-/private/tmp/claude-501/s/625873365763/scratchpad/dd-sim}
cd "$(dirname $0)/../App"
xcodebuild -project TravelWrapped.xcodeproj -scheme TravelWrapped -destination "platform=iOS Simulator,id=$UDID" \
  -derivedDataPath $DD build > $DD.log 2>&1 || { grep -E "error:" $DD.log | sort -u; exit 1; }
grep -E "warning:.*TravelWrapped/" $DD.log | sort -u | head -5
xcrun simctl terminate $UDID dev.example.travelwrapped 2>/dev/null
xcrun simctl install $UDID $DD/Build/Products/Debug-iphonesimulator/TravelWrapped.app
xcrun simctl launch $UDID dev.example.travelwrapped "$@"
