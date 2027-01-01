# Getaway

A speedometer for riding, with a PANIC button that starts the cycling route to the nearest starred place
(in the app itself; Google Maps is the fallback without a route).
Private app: built as an unsigned `.ipa` and installed with SideStore.

- `App/Logic.swift`: places, distances, reading Google Takeout and Google Maps links, the 0–25 km/h timer.
- `App/Route.swift`: a cycling route, the spot on it, the next turn, what the voice says, wrong turns.
- `App/Navigation.swift`: the navigation screen, the map and the voice. Routes come from FOSSGIS's free OpenStreetMap server.
- `App/Sensors.swift`: GPS (speed, trip, compass, altitude) and the motion sensor (cornering, lean).
- `App/App.swift`: the two pages, the PANIC lights, settings and the starred places list.
- `Tests/main.swift`: self-check of the logic. `swiftc App/Logic.swift App/Route.swift Tests/main.swift -o check && ./check`
- `project.yml`: recipe for the Xcode project (`xcodegen generate`).
- `.github/workflows/build.yml`: every push to `main` or `build-*` builds the app on a Mac and saves `Getaway.ipa`
  and the build messages on the branch `ci-results` (about 2 minutes); simulator pictures follow on `ci-pictures`.

Starred places: export "Maps (your places)" at takeout.google.com, unzip it in the Files app and pick
`Saved Places.json` on the app's second page. Later, add a place with Share → Copy link in Google Maps and open the app.

Sharing: the share button sends a link to `docs/index.html` (GitHub Pages, branch `main`, folder `/docs`), which opens
`getaway://go?…` on the friend's iPhone. The position is only in the part behind the `#`, which never reaches a server.
