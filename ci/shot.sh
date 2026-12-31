#!/bin/bash
# Builds the app for the iPhone simulator, sends it on a pretend ride through Munich at 8 m/s (about 29 km/h)
# and takes a picture of each page. Only for looking at; it never fails the build.
set -uo pipefail
mkdir -p results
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
  xcrun simctl location "$SIM" start --speed=8 48.137154,11.575490 48.160000,11.575490
  xcrun simctl launch "$SIM" "$ID" -page 0
  sleep 15
  xcrun simctl io "$SIM" screenshot results/page1.png
  xcrun simctl terminate "$SIM" "$ID"
  xcrun simctl launch "$SIM" "$ID" -page 1
  sleep 8
  xcrun simctl io "$SIM" screenshot results/page2.png
} > results/shot.txt 2>&1
exit 0
