#!/bin/bash
# Builds the app for the iPhone simulator, sends it on a pretend ride through Munich at 6.5 m/s (about 23 km/h)
# and takes a picture of each page. Only for looking at; it never fails the build.
set -uo pipefail
mkdir -p results
brew list xcodegen > /dev/null 2>&1 || brew install xcodegen
xcodegen generate > /dev/null
xcodebuild -project Getaway.xcodeproj -scheme Getaway -configuration Debug -sdk iphonesimulator \
  -destination 'generic/platform=iOS Simulator' -derivedDataPath dd ARCHS=arm64 build > sim-build.log 2>&1 \
  || { grep -E "error|BUILD FAILED" sim-build.log | sort -u | head -50 | tee results/sim-build.txt; exit 0; }

APP=dd/Build/Products/Debug-iphonesimulator/Getaway.app
ID=app.getaway.Getaway
SIM=$(xcrun simctl list devices available -j | python3 -c '
import json, sys
phones = [d["udid"] for group in json.load(sys.stdin)["devices"].values() for d in group if d["name"].startswith("iPhone")]
print(phones[0] if phones else "")')
[ -n "$SIM" ] || { echo "no iPhone simulator on this Mac" | tee results/shot.txt; exit 0; }
{
  xcrun simctl boot "$SIM"
  xcrun simctl bootstatus "$SIM" -b
  xcrun simctl install "$SIM" "$APP"
  xcrun simctl privacy "$SIM" grant location "$ID"
  xcrun simctl location "$SIM" start --speed=6.5 48.137154,11.575490 48.160000,11.575490
  xcrun simctl launch "$SIM" "$ID" -page 1
  sleep 30      # the very first launch after the simulator boots can take a while
  xcrun simctl io "$SIM" screenshot results/page2.png
  xcrun simctl terminate "$SIM" "$ID"
  # One starred place, so the first page shows a distance.
  DATA=$(xcrun simctl get_app_container "$SIM" "$ID" data)
  echo '[{"id":"6F1B0B7E-0000-4000-8000-000000000001","name":"Englischer Garten","lat":48.152,"lng":11.592}]' > "$DATA/Documents/places.json"
  # PANIC and the navigation, riding along the real route.
  curl -s -A "Getaway/0.1 (private iPhone app, test ride)" -H "Content-Type: application/json" https://valhalla1.openstreetmap.de/route \
    -d '{"locations":[{"lat":48.137154,"lon":11.57549},{"lat":48.152,"lon":11.592}],"costing":"bicycle"}' > ride.json
  python3 - > ride.txt <<'PY'
import json
text, out, sums, axis, value, shift = json.load(open("ride.json"))["trip"]["legs"][0]["shape"], [], [0, 0], 0, 0, 0
for c in text.encode():
    c -= 63; value |= (c & 31) << shift; shift += 5
    if c < 32:
        sums[axis] += ~(value >> 1) if value & 1 else value >> 1
        if axis: out.append("%.6f,%.6f" % (sums[0] / 1e6, sums[1] / 1e6))
        axis, value, shift = 1 - axis, 0, 0
print(" ".join(out))
PY
  xcrun simctl location "$SIM" start --speed=6.5 $(cat ride.txt)
  # Each look, always on the same ride. "parked" is a saved parking spot, written the way iOS passes data along.
  PARKED="<$(printf '{"id":"6F1B0B7E-0000-4000-8000-000000000002","name":"your parked ride","lat":48.1385,"lng":11.5745}' | xxd -p | tr -d '\n')>"
  look() {      # name of the picture, seconds to wait, launch options
    name=$1; wait=$2; shift 2
    xcrun simctl launch "$SIM" "$ID" "$@"
    sleep "$wait"
    xcrun simctl io "$SIM" screenshot "results/$name.png"
    xcrun simctl terminate "$SIM" "$ID"
  }
  look page1 10 -page 0
  look page1-parked 10 -page 0 -parked "$PARKED" -demoRain "Rain in about 20 min"
  look page1-sun 10 -page 0 -sun 1
  look colour-purple 7 -page 0 -dialColour purple
  look colour-green 7 -page 0 -dialColour green
  look colour-red 7 -page 0 -dialColour red
  look colour-pink 7 -page 0 -dialColour pink
  look colour-rainbow 7 -page 0 -dialColour rainbow
  look page1-wide 12 -page 0 -demoWide 1 -parked "$PARKED" -demoRain "Rain in about 20 min"
  look nav 18 -page 0 -demoPanic 1
  look nav-sun 18 -page 0 -demoPanic 1 -sun 1
  look nav-wide 20 -page 0 -demoPanic 1 -demoWide 1 -demoRain "Rain in about 20 min"
  look nav-wide-sun 20 -page 0 -demoPanic 1 -demoWide 1 -sun 1
} > results/shot.txt 2>&1
exit 0
