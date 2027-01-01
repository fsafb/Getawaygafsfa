// Self-check for App/Logic.swift. Run: swiftc App/Logic.swift Tests/main.swift -o check && ./check
import Foundation

var failed = 0
func check(_ ok: Bool, _ what: String) { if !ok { failed += 1; print("FAILED: \(what)") } }
func near(_ a: Double?, _ b: Double) -> Bool { a.map { abs($0 - b) < 1e-6 } ?? false }

// Distances: Munich Marienplatz to Munich main station is about 1.3 km.
let d = metres(48.137154, 11.575490, 48.140229, 11.558339)
check(d > 1250 && d < 1350, "distance Marienplatz–Hauptbahnhof was \(d)")

// Directions from Marienplatz: straight north, east, south, west.
for (lat, lng, want) in [(48.2, 11.57549, 0.0), (48.137154, 11.7, 90), (48.0, 11.57549, 180), (48.137154, 11.4, 270)] {
    let got = bearing(48.137154, 11.57549, lat, lng)
    check(abs(got - want) < 0.2 || abs(got - want) > 359.8, "bearing towards \(want)° was \(got)")
}

let a = Place(name: "A", lat: 48.14, lng: 11.56), b = Place(name: "B", lat: 48.20, lng: 11.60)
check(nearest([b, a], lat: 48.137, lng: 11.575)?.place.name == "A", "nearest picks the closer place")
check(nearest([], lat: 0, lng: 0) == nil, "nearest of nothing is nothing")
check(merged([a], with: [Place(name: "A again", lat: 48.14003, lng: 11.56), b]).map(\.name) == ["A", "B"], "merging skips a place that is already there")

// Takeout: current format, older format, a 0,0 entry with a usable link, a 0,0 entry with only a place number.
let takeout = """
{"type":"FeatureCollection","features":[
 {"geometry":{"coordinates":[11.575490,48.137154],"type":"Point"},"properties":{"date":"2025-01-01T10:00:00Z","google_maps_url":"http://maps.google.com/?cid=1","location":{"address":"Marienplatz 1","country_code":"DE","name":"Rathaus"}},"type":"Feature"},
 {"geometry":{"coordinates":[0,0],"type":"Point"},"properties":{"Google Maps URL":"http://maps.google.com/?cid=2","Location":{"Address":"Bahnhofplatz","Business Name":"Hauptbahnhof","Geo Coordinates":{"Latitude":"48.1402290","Longitude":"11.5583390"}},"Title":"Hbf"},"type":"Feature"},
 {"geometry":{"coordinates":[0,0],"type":"Point"},"properties":{"google_maps_url":"http://maps.google.com/?q=48.150000,11.580000","location":{"name":""}},"type":"Feature"},
 {"geometry":{"coordinates":[0,0],"type":"Point"},"properties":{"google_maps_url":"http://maps.google.com/?cid=4","location":{"name":"Only a link"}},"type":"Feature"}
]}
"""
do {
    let t = try parseTakeout(Data(takeout.utf8))
    check(t.places.map(\.name) == ["Rathaus", "Hauptbahnhof", "Starred place"], "Takeout names were \(t.places.map(\.name))")
    check(near(t.places.first?.lat, 48.137154) && near(t.places.first?.lng, 11.575490), "Takeout reads longitude first")
    check(near(t.places.dropFirst().first?.lat, 48.140229), "older Takeout format with Geo Coordinates")
    check(near(t.places.last?.lat, 48.15), "position taken from the entry's link")
    check(t.links.count == 1 && t.links.first?.name == "Only a link", "entry without a position comes back as a link")
} catch { check(false, "Takeout threw \(error)") }
// Positions written as degrees, minutes, seconds.
let dms = degreesMinutesSeconds(in: "48°08'13.8\"N 11°34'31.8\"E")
check(near(dms?.lat, 48 + 8 / 60.0 + 13.8 / 3600) && near(dms?.lng, 11 + 34 / 60.0 + 31.8 / 3600), "degrees, minutes, seconds")
let south = degreesMinutesSeconds(in: "33° 51′ 24,5″ S, 151° 12′ 54″ E")
check(near(south?.lat, -(33 + 51 / 60.0 + 24.5 / 3600)) && near(south?.lng, 151 + 12 / 60.0 + 54 / 3600.0), "south, decimal comma, spaces")
check((degreesMinutesSeconds(in: "48°08'13.8\"N 11°34'31.8\"O")?.lng ?? 0) > 11.5, "German O for east")
check((degreesMinutesSeconds(in: "40°26'46\"N 79°58'56\"W")?.lng ?? 0) < -79.9, "west is negative")
check(degreesMinutesSeconds(in: "48°75'13.8\"N 11°34'31.8\"E") == nil, "75 minutes is not a position")
check(degreesMinutesSeconds(in: "48°08'13.8\"N") == nil && degreesMinutesSeconds(in: "Rathaus, Marienplatz 8") == nil, "half a position or none is refused")
let pin = "{\"features\":[{\"geometry\":{\"coordinates\":[0,0]},\"properties\":{\"google_maps_url\":\"http://maps.google.com/?cid=9\",\"location\":{\"name\":\"48°08'13.8\\\"N 11°34'31.8\\\"E\"}}}]}"
check(near((try? parseTakeout(Data(pin.utf8)))?.places.first?.lng, 11 + 34 / 60.0 + 31.8 / 3600), "Takeout pin named after its position")

check((try? parseTakeout(Data("{\"hello\":1}".utf8))) == nil, "a different JSON file is refused")
check((try? parseTakeout(Data("not json".utf8))) == nil, "a non-JSON file is refused")

// Links.
check(mapsLink(in: "Look https://maps.app.goo.gl/AbC123?g_st=ic") == "https://maps.app.goo.gl/AbC123?g_st=ic", "short link found in copied text")
check(mapsLink(in: "https://www.google.com/maps/place/X/@1.5,2.5,17z") != nil, "long link accepted")
check(mapsLink(in: "https://www.google.de/maps/place/X") != nil, "google.de accepted")
check(mapsLink(in: "https://x.com/user/status/1") == nil, "another site's link refused")
check(mapsLink(in: "https://evil.example/maps?u=maps.app.goo.gl") == nil, "look-alike link refused")
check(mapsLink(in: "just words") == nil, "plain text refused")

let long = "https://www.google.com/maps/place/Eiffel+Tower/@48.8583701,2.2922926,17z/data=!3m1!4b1!4m6!3m5!1s0x47e6:0x8ddc!8m2!3d48.8583701!4d2.2944813!16zL20"
check(near(coordinates(inLink: long)?.lng, 2.2944813), "the place's own position beats the map middle")
check(placeName(inLink: long) == "Eiffel Tower", "name from link was \(placeName(inLink: long) ?? "nil")")
let consent = "https://consent.google.com/m?continue=https%3A%2F%2Fwww.google.com%2Fmaps%2Fplace%2FCaf%25C3%25A9%2BX%2Fdata%3D%214m2%213m1%211s0x1%3A0x2%213d48.137154%214d11.57549&gl=DE"
check(near(coordinates(inLink: consent)?.lat, 48.137154), "position read through the EU consent page link")
check(coordinates(inLink: "https://www.google.com/maps/place/X/@48.1,11.5,17z/data=!4m2!3m1!1s0x1:0x2") == nil, "map middle isn't taken as exact")
check(near(coordinates(inLink: "https://www.google.com/maps/place/X/@48.1,11.5,17z", loose: true)?.lat, 48.1), "map middle used when asked")
check(near(coordinates(inLink: "https://www.google.com/maps/search/48.137154,+11.575490?entry=tts")?.lng, 11.57549), "dropped pin link")
check(near(coordinates(in: "<meta content=\"https://maps.google.com/maps/api/staticmap?center=48.137154%2C11.57549&amp;zoom=17\">")?.lat, 48.137154), "position from the page's preview picture")
check(coordinates(inLink: "https://www.google.com/maps?q=0.0,0.0") == nil && coordinates(inLink: "https://www.google.com/maps?q=148.5,11.5") == nil, "impossible positions refused")

// 0–25 timer: standing, then +5 km/h every second. Rolling starts between t=10 and t=11, 25 km/h is reached at t=15.
var s = Sprint()
s.feed(kmh: 30, at: 0); check(!s.running && s.result == nil, "no timing when the app opens mid-ride")
s.feed(kmh: 0, at: 10)
for (i, v) in [5.0, 10, 15, 20].enumerated() { s.feed(kmh: v, at: 11 + Double(i)) }
check(s.running, "timer runs while accelerating")
s.feed(kmh: 27.5, at: 15)       // crosses 25 two thirds of the way from t=14 to t=15
check(!s.running && near(s.result, 14 + 2.0 / 3 - 10.5), "0–25 result was \(s.result ?? -1)")
s.feed(kmh: 0, at: 20); s.feed(kmh: 10, at: 21); s.feed(kmh: 0, at: 22)
check(!s.running && near(s.result, 14 + 2.0 / 3 - 10.5), "stopping early keeps the last result")

print(failed == 0 ? "All checks passed" : "\(failed) checks failed")
exit(failed == 0 ? 0 : 1)
