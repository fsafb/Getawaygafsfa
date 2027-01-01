# Getaway

A speedometer for riding, with a PANIC button that opens the Google Maps cycling route to the nearest starred place.
Private app: built as an unsigned `.ipa` and installed with SideStore.

- `App/Logic.swift`: places, distances, reading Google Takeout and Google Maps links, the 0–25 km/h timer.
- `App/Sensors.swift`: GPS (speed, trip, compass, altitude) and the motion sensor (cornering, lean).
- `App/App.swift`: the two pages, the PANIC lights, settings and the starred places list.
- `Tests/main.swift`: self-check of the logic. `swiftc App/Logic.swift Tests/main.swift -o check && ./check`
- `project.yml`: recipe for the Xcode project (`xcodegen generate`).
- `.github/workflows/build.yml`: every push to `main` or `build-*` builds the app on a Mac and saves `Getaway.ipa`
  and the build messages on the branch `ci-results` (about 2 minutes); simulator pictures follow on `ci-pictures`.

Starred places: export "Maps (your places)" at takeout.google.com, unzip it in the Files app and pick
`Saved Places.json` on the app's second page. Later, add a place with Share → Copy link in Google Maps and open the app.
