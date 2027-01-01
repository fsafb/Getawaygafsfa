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
  xcrun simctl launch "$SIM" "$ID" -page 0
  sleep 12
  xcrun simctl io "$SIM" screenshot results/page1.png
  xcrun simctl terminate "$SIM" "$ID"
  xcrun simctl launch "$SIM" "$ID" -page 0 -limit 15       # same ride, colour change set to 15 km/h
  sleep 10
  xcrun simctl io "$SIM" screenshot results/page1-fast.png
  xcrun simctl terminate "$SIM" "$ID"
  xcrun simctl launch "$SIM" "$ID" -page 0 -demoAccel 2.5  # the speeding-up look
  sleep 10
  xcrun simctl io "$SIM" screenshot results/page1-accel.png
  xcrun simctl terminate "$SIM" "$ID"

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
  xcrun simctl io "$SIM" recordVideo --codec=h264 --force film.mov &
  FILM=$!
  sleep 4       # it takes a moment until it really films
  xcrun simctl launch "$SIM" "$ID" -page 0 -demoPanic 1
  for i in 1 2 3 4 5 6 7 8 9; do sleep 5; xcrun simctl io "$SIM" screenshot results/nav$i.png; done
  kill -INT $FILM; wait $FILM
  ls -l film.mov
  # GitHub refuses files over 100 MB, and this Mac has no working video converter of its own.
  python3 -m venv ff && ff/bin/pip install -q imageio-ffmpeg
  "$(ff/bin/python -c 'import imageio_ffmpeg as f; print(f.get_ffmpeg_exe())')" -v error -y -i film.mov -vf scale=-2:1100,fps=30 -pix_fmt yuv420p -crf 26 results/nav.mp4
  find results -size +40M -delete
} > results/shot.txt 2>&1
exit 0
