// Everything that needs no iPhone: places, distances, reading Google's files and links, the 0–25 timer.
// Kept free of Apple-only frameworks so Tests/main.swift can check it on any computer.
import Foundation

struct Place: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var lat: Double
    var lng: Double
}

/// Straight-line metres between two points on the globe.
func metres(_ lat1: Double, _ lng1: Double, _ lat2: Double, _ lng2: Double) -> Double {
    let rad = Double.pi / 180
    let a = pow(sin((lat2 - lat1) * rad / 2), 2) + cos(lat1 * rad) * cos(lat2 * rad) * pow(sin((lng2 - lng1) * rad / 2), 2)
    return 2 * 6_371_000 * asin(min(1, sqrt(a)))
}

/// Compass direction in degrees (0 = north, 90 = east) from the first point towards the second.
func bearing(_ lat1: Double, _ lng1: Double, _ lat2: Double, _ lng2: Double) -> Double {
    let rad = Double.pi / 180, turn = (lng2 - lng1) * rad
    let east = sin(turn) * cos(lat2 * rad)
    let north = cos(lat1 * rad) * sin(lat2 * rad) - sin(lat1 * rad) * cos(lat2 * rad) * cos(turn)
    return (atan2(east, north) / rad + 360).truncatingRemainder(dividingBy: 360)
}

func nearest(_ places: [Place], lat: Double, lng: Double) -> (place: Place, metres: Double)? {
    places.map { (place: $0, metres: metres(lat, lng, $0.lat, $0.lng)) }.min { $0.metres < $1.metres }
}

/// The old list plus every new place that isn't already in it (closer than 15 m counts as the same place).
func merged(_ old: [Place], with new: [Place]) -> [Place] {
    var all = old
    for p in new where !all.contains(where: { metres($0.lat, $0.lng, p.lat, p.lng) < 15 }) { all.append(p) }
    return all
}

// MARK: Google Takeout

struct NotSavedPlaces: Error {}

/// Reads "Saved Places.json" from Google Takeout (both the current and the older field names).
/// Entries Google exported without a position come back as links to look up.
func parseTakeout(_ data: Data) throws -> (places: [Place], links: [(name: String, url: String)]) {
    guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
          let features = root["features"] as? [[String: Any]] else { throw NotSavedPlaces() }
    var places: [Place] = [], links: [(name: String, url: String)] = []
    for feature in features {
        let props = feature["properties"] as? [String: Any] ?? [:]
        let loc = (props["location"] ?? props["Location"]) as? [String: Any] ?? [:]
        let texts = [loc["name"], loc["Business Name"], props["Title"], loc["address"], loc["Address"]]
        let name = texts.compactMap { $0 as? String }.first { !$0.isEmpty } ?? "Starred place"
        let url = (props["google_maps_url"] ?? props["Google Maps URL"]) as? String

        // GeoJSON order is longitude, latitude. Google writes 0, 0 when it doesn't know the position.
        let pair = (feature["geometry"] as? [String: Any])?["coordinates"] as? [Any] ?? []
        var lng = pair.count == 2 ? number(pair[0]) : nil, lat = pair.count == 2 ? number(pair[1]) : nil
        if !valid(lat, lng), let geo = loc["Geo Coordinates"] as? [String: Any] {
            lat = number(geo["Latitude"]); lng = number(geo["Longitude"])
        }
        if !valid(lat, lng), let url, let found = coordinates(inLink: url) { lat = found.lat; lng = found.lng }
        // A dropped pin is often just named after its own position, e.g. 48°08'13.8"N 11°34'31.8"E.
        if !valid(lat, lng), let found = degreesMinutesSeconds(in: texts.compactMap { $0 as? String }.joined(separator: " ")) {
            lat = found.lat; lng = found.lng
        }

        if valid(lat, lng), let lat, let lng { places.append(Place(name: name, lat: lat, lng: lng)) }
        else if let url { links.append((name, url)) }
    }
    return (places, links)
}

private func number(_ value: Any?) -> Double? {
    (value as? NSNumber)?.doubleValue ?? (value as? String).flatMap(Double.init)
}

private func valid(_ lat: Double?, _ lng: Double?) -> Bool {
    guard let lat, let lng else { return false }
    return abs(lat) <= 90 && abs(lng) <= 180 && (lat != 0 || lng != 0)
}

/// A position written as degrees, minutes, seconds with compass letters: 48°08'13.8"N 11°34'31.8"E.
/// Also takes a decimal comma and the German O for east.
func degreesMinutesSeconds(in text: String) -> (lat: Double, lng: Double)? {
    let pattern = #"(\d{1,3})\s*[°º]\s*(\d{1,2})\s*['′’]\s*(\d{1,2}(?:[.,]\d+)?)\s*(?:["″”]|'')?\s*([NSEWO])"#
    guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
    let ns = text as NSString
    var lat: Double?, lng: Double?
    for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
        let part = (1...4).map { ns.substring(with: m.range(at: $0)) }
        guard let d = Double(part[0]), let min = Double(part[1]), min < 60,
              let sec = Double(part[2].replacingOccurrences(of: ",", with: ".")), sec < 60 else { continue }
        let value = (d + min / 60 + sec / 3600) * ("SW".contains(part[3]) ? -1 : 1)
        if "NS".contains(part[3]) { lat = lat ?? value } else { lng = lng ?? value }
    }
    return valid(lat, lng) ? lat.flatMap { a in lng.map { (a, $0) } } : nil
}

// MARK: Google Maps links

/// The first Google Maps link in a piece of copied text.
func mapsLink(in text: String) -> String? {
    for word in text.split(whereSeparator: { $0 == " " || $0 == "\n" }) {
        guard let parts = URLComponents(string: String(word)), let host = parts.host?.lowercased(),
              parts.scheme == "https" || parts.scheme == "http" else { continue }
        let google = host == "google.com" || host.hasPrefix("www.google.") || host.hasPrefix("maps.google.")
        if host == "maps.app.goo.gl" || (host == "goo.gl" && parts.path.hasPrefix("/maps"))
            || (google && (parts.path.hasPrefix("/maps") || host.hasPrefix("maps."))) { return String(word) }
    }
    return nil
}

private let num = #"(-?\d{1,3}\.\d+)"#
// The place itself, most trustworthy first. "%2C" is a comma that is still web-encoded (inside page text).
private let exactPatterns = [
    "!3d\(num)!4d\(num)",
    #"[?&](?:q|ll|query|destination|daddr|center)=\#(num)(?:,|%2C)\+?\#(num)"#,
    #"/maps/search/\#(num),\+?\#(num)"#,
]
// Only the middle of the map that was on screen, which can sit a little beside the place.
private let loosePattern = "@\(num),\(num)"

/// A position written into a Google Maps page's text.
func coordinates(in text: String, loose: Bool = false) -> (lat: Double, lng: Double)? {
    let ns = text as NSString
    for pattern in loose ? [loosePattern] : exactPatterns {
        guard let re = try? NSRegularExpression(pattern: pattern) else { continue }
        for m in re.matches(in: text, range: NSRange(location: 0, length: ns.length)) {
            let lat = Double(ns.substring(with: m.range(at: 1))), lng = Double(ns.substring(with: m.range(at: 2)))
            if valid(lat, lng), let lat, let lng { return (lat, lng) }
        }
    }
    return nil
}

/// A position written into a Google Maps link. Google's cookie-consent page (shown in the EU) wraps the real link
/// web-encoded inside its own, so the link is decoded first.
func coordinates(inLink link: String, loose: Bool = false) -> (lat: Double, lng: Double)? {
    coordinates(in: link.removingPercentEncoding ?? link, loose: loose)
}

/// The place's name, if the link carries one (…/maps/place/Name/…).
func placeName(inLink link: String) -> String? {
    let plain = link.removingPercentEncoding ?? link
    guard let start = plain.range(of: "/maps/place/")?.upperBound else { return nil }
    let name = plain[start...].prefix { !"/@?&".contains($0) }.replacingOccurrences(of: "+", with: " ")
    return name.isEmpty ? nil : (name.removingPercentEncoding ?? name)
}

// MARK: Sharing where you are

/// The message for a friend: a link that opens Getaway and leads here, and a Google Maps link for everyone else.
/// Everything behind the # stays on the phones; browsers don't send it to the page's server.
func shareText(lat: Double, lng: Double, name: String, time: Double) -> String {
    let spot = String(format: "%.5f,%.5f", lat, lng)
    let safe = name.trimmingCharacters(in: .whitespaces).addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
    return "I'm here! Ride to me with Getaway: https://fsafb.github.io/Getawaygafsfa/#\(spot),\(safe),\(Int(time))\n"
        + "Or with Google Maps: https://www.google.com/maps?q=\(spot)"
}

/// Reads the link the share page opens the app with: getaway://go?lat=…&lng=…&name=…&t=…
func buddy(from url: URL) -> (place: Place, sent: Double?)? {
    guard url.scheme?.lowercased() == "getaway", let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else { return nil }
    func value(_ key: String) -> String? { items.first { $0.name == key }?.value }
    guard let lat = value("lat").flatMap(Double.init), let lng = value("lng").flatMap(Double.init), valid(lat, lng) else { return nil }
    let name = String((value("name") ?? "").trimmingCharacters(in: .whitespacesAndNewlines).prefix(30))
    let sent = value("t").flatMap(Double.init).flatMap { $0 > 0 ? $0 : nil }
    return (Place(name: name.isEmpty ? "your buddy" : name, lat: lat, lng: lng), sent)
}

// MARK: Rain

/// "Sunset in 20 min" during the last half hour of daylight, so the lights go on in time; nil at any other time.
func sunsetText(sunset: Double?, now: Double) -> String? {
    guard let sunset, sunset > now, sunset - now <= 1800 else { return nil }
    return "Sunset in \(max(1, Int(((sunset - now) / 60).rounded()))) min"
}

/// Says when it rains within the next hour, or nil if it stays dry. Each amount (mm) belongs to the quarter of an hour
/// that ends at the time next to it.
func rainText(ends: [Double], amounts: [Double], now: Double) -> String? {
    let quarters = zip(ends, amounts).filter { $0.0 > now && $0.0 - 900 < now + 3600 }
    guard let wet = quarters.first(where: { $0.1 >= 0.1 }) else { return nil }
    func about(_ time: Double) -> Int { max(5, Int(((time - now) / 300).rounded()) * 5) }
    if wet.0 - 900 > now { return "Rain in about \(about(wet.0 - 900)) min" }
    guard let dry = quarters.first(where: { $0.0 > wet.0 && $0.1 < 0.1 }) else { return "Rain for the next hour" }
    return "Rain, dry in about \(about(dry.0 - 900)) min"
}

// MARK: Quicker speed

/// GPS tells the speed once a second and about a second late. In between, the phone's motion sensor feels speeding up
/// and braking at once. This joins the two: the sensor carries the speed forward, every GPS reading pulls it back to
/// the truth. Which way "forward" is in the phone's mount is learned from the GPS itself, and for as long as the two
/// don't agree (phone in the hand, loose mount) the plain GPS speed is shown.
struct QuickSpeed {
    typealias Vector = (x: Double, y: Double, z: Double)
    private(set) var trust = 0.0                // 0…1: how well the sensor has matched the GPS lately
    private var forward: Vector = (0, 0, 0)     // in the phone's own axes; learned
    private var speed = 0.0                     // m/s, carried forward by the sensor
    private var atLastFix = 0.0                 // what `speed` was at the GPS reading before: what the late GPS is compared with
    private var drift = 0.0                     // m/s², a sensor that always reads a little high or low
    private var gps = 0.0, gpsBefore = 0.0      // m/s, the last two GPS readings
    private var gpsTime: Double?
    private var push: Vector = (0, 0, 0), pushBefore: Vector = (0, 0, 0)    // level acceleration summed between GPS readings, m/s
    private var felt = 0.0, feltBefore = 0.0    // the speed change the sensor saw between GPS readings, m/s
    private var turned = 0.0, turnedBefore = 0.0    // how much the phone turned meanwhile, radians
    private var still = 0                       // GPS readings in a row that said "standing"

    /// The speed to show, m/s.
    var shown: Double { max(0, gps + trust * (speed - gps)) }

    /// One reading of the motion sensor, in the phone's own axes: acceleration without gravity (in g), the direction
    /// of gravity, how fast the phone turns about it (radians a second), and the seconds since the reading before.
    mutating func feel(_ a: Vector, down g: Vector, turn: Double, step: Double) {
        let fall = a.x * g.x + a.y * g.y + a.z * g.z        // bumps go up and down; only the level part is the ride
        let level: Vector = ((a.x - fall * g.x) * 9.81, (a.y - fall * g.y) * 9.81, (a.z - fall * g.z) * 9.81)
        push = (push.x + level.x * step, push.y + level.y * step, push.z + level.z * step)
        turned += abs(turn) * step
        let along = (level.x * forward.x + level.y * forward.y + level.z * forward.z - drift) * step
        felt += along
        if still >= 2, felt > 0.5 { still = 0 }     // a clear push forward: setting off, two seconds before the GPS notices
        // Standing is standing. Hard braking can be 25 km/h ahead of the late GPS; further away than that is a mistake.
        speed = still >= 2 ? 0 : min(max(speed + along, gps - 7, 0), gps + 7)
    }

    /// One GPS reading: speed in m/s and its time in seconds.
    mutating func fix(speed now: Double, at time: Double) {
        defer {
            gpsBefore = gps; gps = now; gpsTime = time
            pushBefore = push; push = (0, 0, 0); feltBefore = felt; felt = 0; turnedBefore = turned; turned = 0
            atLastFix = speed
        }
        still = now == 0 && felt < 0.5 ? still + 1 : 0
        guard let last = gpsTime, time - last < 3 else {        // first reading, or back from a pause: start afresh
            speed = now; gpsBefore = now; gps = now; trust = 0
            return
        }
        // Learning, over the last two readings because the GPS is late: a clear change of speed on a straight bit,
        // and the summed push of the sensor shows which way forward is in this mount.
        let change = now - gpsBefore
        let sum: Vector = (push.x + pushBefore.x, push.y + pushBefore.y, push.z + pushBefore.z)
        let size = (sum.x * sum.x + sum.y * sum.y + sum.z * sum.z).squareRoot()
        if abs(change) > 0.8, size > 0.5, turned + turnedBefore < 0.25 {
            let seen = felt + feltBefore + drift * (time - last) * 2
            let agrees = seen * change > 0 && abs(seen) > 0.4 * abs(change) && abs(seen) < 2.5 * abs(change)
            trust += ((agrees ? 1 : 0) - trust) * 0.25
            let way = change > 0 ? 1.0 : -1.0
            let mixed: Vector = (forward.x * 0.8 + sum.x / size * way * 0.2, forward.y * 0.8 + sum.y / size * way * 0.2, forward.z * 0.8 + sum.z / size * way * 0.2)
            let length = (mixed.x * mixed.x + mixed.y * mixed.y + mixed.z * mixed.z).squareRoot()
            if length > 0.05 { forward = (mixed.x / length, mixed.y / length, mixed.z / length) }
        }
        // The GPS says what the speed was about a second ago, so it is held against what was carried back then.
        let off = now - atLastFix
        if abs(off) > 2 { trust *= 0.7 }        // far apart even so: the sensor is not to be believed just now
        speed = max(0, speed + off * 0.4)
        if abs(now - gps) < 0.3 { drift = min(max(drift - off * 0.05, -0.2), 0.2) }     // only judged at a steady speed
    }
}

// MARK: Map lean

/// Whether the map leans back: it does once you ride (6 km/h) and lies flat again after 4 seconds of standing.
/// In between it stays as it is, so it doesn't flap at walking pace or at every short stop.
struct Lean {
    private(set) var leaned = false
    private var slowSince: Double?

    mutating func feed(kmh: Double, at time: Double) {
        if kmh >= 6 {
            leaned = true
            slowSince = nil
        } else if kmh >= 2 {
            slowSince = nil
        } else if let since = slowSince {
            if time - since >= 4 { leaned = false }
        } else {
            slowSince = time
        }
    }
}

// MARK: 0–25 km/h timer

/// Arms at a standstill, starts when the wheels roll, stops when the target speed is reached.
struct Sprint {
    var target = 25.0
    private(set) var running = false
    private(set) var result: Double?
    private var armed = false, start = 0.0, lastKmh = 0.0, lastTime = 0.0

    // shortcut: GPS reports speed about once a second, so the result is good to roughly half a second;
    // time the launch with the motion sensor if that ever isn't enough.
    mutating func feed(kmh: Double, at time: TimeInterval) {
        defer { lastKmh = kmh; lastTime = time }
        if kmh < 1 { armed = true; running = false; return }
        if armed {
            armed = false; running = true
            start = (lastTime + time) / 2       // rolling began somewhere between the last two readings
        }
        if running, kmh >= target {
            let part = (target - lastKmh) / (kmh - lastKmh)     // where between the two readings the target was crossed
            result = lastTime + (time - lastTime) * part - start
            running = false
        }
    }
}
