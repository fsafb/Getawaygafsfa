// Self-check for App/Logic.swift and App/Route.swift.
// Run from the project folder: swiftc App/Logic.swift App/Route.swift Tests/main.swift -o check && ./check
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

// Sharing: what one phone sends, the page passes on and the other phone reads.
let text = shareText(lat: 48.137154, lng: 11.57549, name: " Max & Jö, 2 ", time: 1_767_000_000.7)
check(text.contains("https://fsafb.github.io/Getawaygafsfa/#48.13715,11.57549,Max%20%26%20J%C3%B6%2C%202,1767000000\n"), "share link was \(text)")
check(mapsLink(in: text) == "https://www.google.com/maps?q=48.13715,11.57549", "Google Maps link for friends without the app")
let got = buddy(from: URL(string: "getaway://go?lat=48.13715&lng=11.57549&name=Max%20%26%20J%C3%B6&t=1767000000")!)
check(got?.place.name == "Max & Jö" && near(got?.place.lat, 48.13715) && got?.sent == 1_767_000_000, "buddy read from the link")
check(buddy(from: URL(string: "getaway://go?lat=48.1&lng=11.5&name=&t=0")!)?.place.name == "your buddy", "no name, no time")
for bad in ["getaway://go", "getaway://go?lat=abc&lng=11", "getaway://go?lat=99&lng=11", "getaway://go?lat=nan&lng=11", "https://x.de/go?lat=48&lng=11"] {
    check(buddy(from: URL(string: bad)!) == nil, "refused: \(bad)")
}

// Rain: quarters ending at 900, 1800, … seconds; it is 300 now.
let ends = (1...8).map { Double($0) * 900 }
check(rainText(ends: ends, amounts: [0, 0, 0, 0, 0, 0, 0, 0], now: 300) == nil, "dry")
check(rainText(ends: ends, amounts: [0, 0, 0.4, 1, 0, 0, 0, 0], now: 300) == "Rain in about 25 min", "rain starting at 1800")
check(rainText(ends: ends, amounts: [0.5, 0.2, 0, 0, 0, 0, 0, 0], now: 300) == "Rain, dry in about 25 min", "raining now")
check(rainText(ends: ends, amounts: [1, 1, 1, 1, 1, 1, 1, 1], now: 300) == "Rain for the next hour", "no end in sight")
check(rainText(ends: ends, amounts: [0, 0, 0, 0, 0, 0, 2, 2], now: 300) == nil, "rain in 85 minutes isn't worth a warning yet")
check(rainText(ends: ends, amounts: [9, 0, 0, 0, 0, 0, 0, 0], now: 950) == nil, "past rain is forgotten")
check(rainText(ends: [], amounts: [], now: 0) == nil, "no forecast, no warning")
check(sunsetText(sunset: 5000, now: 5000 - 20 * 60) == "Sunset in 20 min", "sunset in 20 minutes")
check(sunsetText(sunset: 5000, now: 4990) == "Sunset in 1 min", "never 0 minutes")
do {
    var lean = Lean()
    lean.feed(kmh: 3, at: 0); check(!lean.leaned, "walking pace doesn't lean the map")
    lean.feed(kmh: 8, at: 1); check(lean.leaned, "riding leans it")
    lean.feed(kmh: 0, at: 2); lean.feed(kmh: 0, at: 5); check(lean.leaned, "a short stop keeps it leaned")
    lean.feed(kmh: 0, at: 6); check(!lean.leaned, "four seconds of standing lay it flat")
    lean.feed(kmh: 9, at: 7); lean.feed(kmh: 0, at: 8); lean.feed(kmh: 4, at: 10); lean.feed(kmh: 0, at: 13); check(lean.leaned, "rolling in between starts the four seconds again")
}
check(sunsetText(sunset: 5000, now: 5000 - 31 * 60) == nil && sunsetText(sunset: 5000, now: 5001) == nil && sunsetText(sunset: nil, now: 0) == nil, "no sunset note earlier, after dark or without a forecast")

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

// Navigation, with a real answer from the route server (Marienplatz to Englischer Garten).
let answer = FileManager.default.contents(atPath: "Tests/route.json") ?? Data()
if let route = try? Route(valhalla: answer) {
    check(route.points.count == 204, "route has \(route.points.count) points")
    check(abs(route.length - 3157) < 30, "route length was \(route.length), the server says 3157")
    check(metres(route.points[203].lat, route.points[203].lng, 48.152, 11.592) < 30, "route ends at the star")
    check(route.turns.count == 15 && route.turns.last?.isGoal == true, "\(route.turns.count) turns, setting off and carrying on left out")
    check(route.turns[0].symbol == "arrow.turn.up.right" && route.turns[1].symbol == "arrow.turn.up.left", "turn arrows")

    // Ride the whole route at 7 m/s with one reading a second.
    var guide = Guide(route: route), said: [String] = [], back = false, last = -1.0, end = guide.update(lat: route.points[0].lat, lng: route.points[0].lng, accuracy: 5, speed: 7)
    for d in stride(from: 0.0, through: route.length, by: 7) {
        let p = route.point(at: d)
        end = guide.update(lat: p.lat + 0.00004, lng: p.lng, accuracy: 5, speed: 7)      // always about 4 m beside it
        if let say = end.say { said.append(say) }
        if guide.along < last - 12 { back = true }
        last = guide.along
        check(!end.lost, "never lost on the route, was at \(d)")
    }
    check(!back, "never jumps back")
    check(end.arrived && said.last == "You have arrived.", "arrives, last words were \(said.last ?? "none")")
    for _ in 0..<5 { end = guide.update(lat: 48.16, lng: 11.6, accuracy: 5, speed: 7) }
    check(end.arrived && !end.lost && end.say == nil, "riding on after arriving doesn't start it all over again")
    check(route.turns.last?.shownText(goal: "Max") == "Max is on the right" && route.turns[1].shownText(goal: "Max") == "Turn left onto Dienerstraße", "words in the blue box")
    check(said.contains("In 200 meters, turn left onto Brienner Straße.") && said.contains("Turn left onto Brienner Straße."), "a turn is said ahead and at the turn: \(said)")
    check(said.contains("In 150 meters, your destination will be on the right."), "the star is announced")
    check(Set(said.filter { $0.contains("Freiherr") }).count == said.filter { $0.contains("Freiherr") }.count, "nothing is said twice")
    check(route.turns.dropLast().allSatisfy { said.contains($0.now) }, "every turn is said at the turn")

    // A wrong turn: one bad reading is ignored, three in a row count. Coming back is fine again.
    var off = Guide(route: route)
    let away = (lat: route.points[0].lat - 0.001, lng: route.points[0].lng)     // 110 m south of the start
    check(!off.update(lat: away.lat, lng: away.lng, accuracy: 5, speed: 7).lost, "one reading off the route isn't lost")
    _ = off.update(lat: away.lat, lng: away.lng, accuracy: 5, speed: 7)
    let third = off.update(lat: away.lat, lng: away.lng, accuracy: 5, speed: 7)
    check(third.lost && third.say == nil && third.lat == away.lat, "lost after three, map stays on the rider, voice is quiet")
    check(!off.update(lat: route.points[3].lat, lng: route.points[3].lng, accuracy: 5, speed: 7).lost, "back on the route")
    let north = Guide(route: route).route.point(at: -5)
    check(north.lat == route.points[0].lat && route.point(at: 1e6).lat == route.points[203].lat, "spots before the start and after the end stay on the route")
} else { check(false, "the route server's answer could not be read") }
check((try? Route(valhalla: Data("{\"error_code\":442,\"error\":\"No path could be found for input\"}".utf8))) == nil, "an error answer is refused")
check(decodePolyline("_p~iF~ps|U_ulLnnqC").map(\.lat).first.map { abs($0 - 3.85) < 1e-9 } ?? false, "polyline decoding")
check(shown(113) == "110 m" && shown(23) == "25 m" && shown(1394) == "1390 m", "distances in metres")

// Quick speed, on a made-up ride: the phone sits crooked in its mount, the sensor is a little off and noisy, and the
// GPS tells the speed one second late. Two rounds of speeding up, holding, braking; the second is measured.
do {
    func speedAt(_ t: Double) -> Double {       // m/s
        let u = t.truncatingRemainder(dividingBy: 30)
        switch u {
        case ..<3: return 0
        case ..<7: return (u - 3) * 2
        case ..<12: return 8
        case ..<14: return 8 - (u - 12) * 3
        case ..<18: return 2 + (u - 14) * 1.5
        case ..<23: return 8
        case ..<26: return 8 - (u - 23) * 8 / 3
        default: return 0
        }
    }
    let down: QuickSpeed.Vector = (0, -0.5, -0.866)
    let ahead: QuickSpeed.Vector = (0.6, 0.6928, -0.4)          // level (at right angles to "down") and of length 1
    var quick = QuickSpeed(), seed = 7.0, gpsOff = 0.0, quickOff = 0.0, count = 0.0
    func noise() -> Double { seed = (seed * 9301 + 49297).truncatingRemainder(dividingBy: 233280); return seed / 233280 - 0.5 }
    let step = 1.0 / 30
    for i in 0..<(90 * 30) {
        let t = Double(i) * step
        let a = (speedAt(t + step) - speedAt(t)) / step / 9.81
        quick.feel((a * ahead.x + 0.004 + noise() * 0.02, a * ahead.y + noise() * 0.02, a * ahead.z - 0.003 + noise() * 0.02), down: down, turn: 0, step: step)
        if i % 30 == 29 { quick.fix(speed: speedAt(t - 1), at: t) }
        if t > 60 { gpsOff += abs(speedAt(t - 1 - (t - t.rounded(.down))) - speedAt(t)); quickOff += abs(quick.shown - speedAt(t)); count += 1 }
    }
    check(quick.trust > 0.6, "quick speed: the sensor earns trust on a steady mount (\(quick.trust))")
    check(quickOff < gpsOff * 0.5, "quick speed: less than half as far off as the late GPS (\(quickOff / count) against \(gpsOff / count) m/s)")
    check(quick.shown == 0, "quick speed: standing shows 0")

    // The phone waved about in the hand: pushes in ever new directions that have nothing to do with the GPS speed.
    var hand = QuickSpeed(), worst = 0.0
    for i in 0..<(60 * 30) {
        let t = Double(i) * step
        let wave = sin(t * 3) * 0.3
        hand.feel((wave * cos(t * 0.7), wave * sin(t * 0.7), noise() * 0.1), down: (0, 0, -1), turn: 1.2, step: step)
        if i % 30 == 29 { hand.fix(speed: 1 + Double(i / 30 % 4) * 0.5, at: t) }
        if t > 5 { worst = max(worst, abs(hand.shown - (1 + Double(max(0, i - 29) / 30 % 4) * 0.5))) }
    }
    check(hand.trust < 0.2 && worst < 1.2, "quick speed: in the hand it stays with the GPS (trust \(hand.trust), worst \(worst) m/s)")
}

print(failed == 0 ? "All checks passed" : "\(failed) checks failed")
exit(failed == 0 ? 0 : 1)
