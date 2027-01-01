// A cycling route and how the rider gets along it: reading the server's answer, finding the spot on the route,
// the next turn, what the voice says, and noticing a wrong turn. No Apple-only frameworks, so Tests/main.swift can check it.
import Foundation

struct Turn {
    let type: Int           // Valhalla's number for the kind of turn
    let text: String        // "Turn left onto Lindenweg."
    let soon: String        // the same for saying ahead of time ("Your destination will be on the right.")
    let now: String         // the same for saying right at the turn, sometimes with the following turn added
    let at: Double          // metres from the start of the route

    var isGoal: Bool { (4...6).contains(type) }

    /// What the blue box says. The server's own words for the end ("You have arrived") come long before one is there.
    func shownText(goal: String) -> String {
        guard isGoal else { return text.trimmingCharacters(in: ["."]) }
        return goal + (type == 5 ? " is on the right" : type == 6 ? " is on the left" : " is straight ahead")
    }

    /// Name of the SF Symbol for it.
    var symbol: String {
        switch type {
        case 4...6: return "star.fill"
        case 9, 18, 20, 23, 37: return "arrow.up.right"
        case 16, 19, 21, 24, 38: return "arrow.up.left"
        case 10, 11: return "arrow.turn.up.right"
        case 14, 15: return "arrow.turn.up.left"
        case 12: return "arrow.uturn.right"
        case 13: return "arrow.uturn.left"
        case 26, 27: return "arrow.counterclockwise"        // roundabout, the way round it goes in Germany
        default: return "arrow.up"
        }
    }
}

struct NoRoute: Error {}

struct Route {
    let id = UUID()
    let points: [(lat: Double, lng: Double)]
    let along: [Double]         // metres from the start, for each point
    let turns: [Turn]
    let seconds: Double
    var length: Double { along[along.count - 1] }

    /// Reads the answer of a Valhalla routing server.
    init(valhalla data: Data) throws {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let trip = root["trip"] as? [String: Any],
              let leg = (trip["legs"] as? [[String: Any]])?.first,
              let shape = leg["shape"] as? String, let steps = leg["maneuvers"] as? [[String: Any]] else { throw NoRoute() }
        let path = decodePolyline(shape)
        guard path.count > 1 else { throw NoRoute() }
        var sums = [0.0]
        for i in 1..<path.count { sums.append(sums[i - 1] + metres(path[i - 1].lat, path[i - 1].lng, path[i].lat, path[i].lng)) }
        points = path
        along = sums
        seconds = (trip["summary"] as? [String: Any])?["time"] as? Double ?? sums[sums.count - 1] / 5
        turns = steps.compactMap { step in
            // 1–3 is setting off, 7 and 8 only mean "carry on": nothing to do, so nothing to show or say.
            guard let type = step["type"] as? Int, type > 3, type != 7, type != 8,
                  let text = step["instruction"] as? String,
                  let index = step["begin_shape_index"] as? Int, path.indices.contains(index) else { return nil }
            return Turn(type: type, text: text, soon: step["verbal_transition_alert_instruction"] as? String ?? text,
                        now: step["verbal_pre_transition_instruction"] as? String ?? text, at: sums[index])
        }
    }

    func point(at distance: Double) -> (lat: Double, lng: Double) {
        guard let i = along.firstIndex(where: { $0 >= distance }), i > 0 else { return distance <= 0 ? points[0] : points[points.count - 1] }
        let step = along[i] - along[i - 1], part = step > 0 ? (distance - along[i - 1]) / step : 0
        let a = points[i - 1], b = points[i]
        return (a.lat + (b.lat - a.lat) * part, a.lng + (b.lng - a.lng) * part)
    }

    /// The closest spot on the route within a stretch of it: metres from the start, and metres away from it.
    func closest(lat: Double, lng: Double, in stretch: ClosedRange<Double>) -> (along: Double, off: Double) {
        let ky = 111_195.0, kx = ky * cos(lat * .pi / 180)      // metres per degree here
        var best = (along: stretch.lowerBound, off: Double.infinity)
        for i in 1..<points.count where along[i] >= stretch.lowerBound && along[i - 1] <= stretch.upperBound {
            let ax = (points[i - 1].lng - lng) * kx, ay = (points[i - 1].lat - lat) * ky
            let dx = (points[i].lng - points[i - 1].lng) * kx, dy = (points[i].lat - points[i - 1].lat) * ky
            let size = dx * dx + dy * dy
            let t = size > 0 ? max(0, min(1, -(ax * dx + ay * dy) / size)) : 0
            let off = hypot(ax + t * dx, ay + t * dy)
            if off < best.off { best = (along[i - 1] + t * (along[i] - along[i - 1]), off) }
        }
        return best
    }
}

/// Google's "encoded polyline", with the six decimals Valhalla uses.
func decodePolyline(_ text: String) -> [(lat: Double, lng: Double)] {
    var out: [(lat: Double, lng: Double)] = [], sums = [0, 0], axis = 0, value = 0, shift = 0
    for byte in text.utf8 {
        let chunk = Int(byte) - 63
        guard chunk >= 0, shift < 40 else { return [] }
        value |= (chunk & 31) << shift
        shift += 5
        if chunk < 32 {
            sums[axis] += value & 1 == 1 ? ~(value >> 1) : value >> 1
            if axis == 1 { out.append((Double(sums[0]) / 1e6, Double(sums[1]) / 1e6)) }
            axis = 1 - axis; value = 0; shift = 0
        }
    }
    return out
}

/// Distances are always shown in metres, rounded so the number doesn't flicker.
func shown(_ metres: Double) -> String {
    let step = metres < 30 ? 5.0 : 10.0
    return "\(Int((metres / step).rounded() * step)) m"
}

/// Follows the rider along a route.
struct Guide {
    struct Now {
        var lat, lng, heading: Double       // where to put the map and which way is up
        var turn: Turn?
        var toTurn, left, seconds: Double
        var say: String?
        var lost = false, arrived = false
    }

    let route: Route
    private(set) var along = 0.0
    private var misses = 0
    private var said: Set<String> = []

    init(route: Route) { self.route = route }

    mutating func update(lat: Double, lng: Double, accuracy: Double, speed: Double) -> Now {
        // Look near the last spot first, so a route that crosses itself doesn't make us jump ahead.
        var spot = route.closest(lat: lat, lng: lng, in: max(0, along - 50)...(along + 250))
        if spot.off > 40 { spot = route.closest(lat: lat, lng: lng, in: 0...route.length) }
        let onRoute = spot.off <= max(40, accuracy * 1.5)
        misses = onRoute ? 0 : misses + 1
        if onRoute { along = spot.along }

        let here = onRoute ? route.point(at: along) : (lat: lat, lng: lng)
        let ahead = route.point(at: min(along + 12, route.length)), behind = route.point(at: max(0, min(along, route.length - 12)))
        let left = route.length - along
        let index = route.turns.firstIndex { $0.at > along + 3 } ?? route.turns.indices.last
        let turn = index.map { route.turns[$0] }
        var now = Now(lat: here.lat, lng: here.lng, heading: bearing(behind.lat, behind.lng, ahead.lat, ahead.lng),
                      turn: turn, toTurn: max(0, (turn?.at ?? route.length) - along), left: left,
                      seconds: route.length > 0 ? route.seconds * left / route.length : 0)
        now.arrived = said.contains("end") || onRoute && left < 20        // once there it stays that way, also when riding on
        now.lost = misses >= 3 && !now.arrived          // one or two bad GPS readings don't count as a wrong turn

        if now.arrived {
            if said.insert("end").inserted { now.say = "You have arrived." }
        } else if onRoute, let turn, let index {
            // Once well ahead, once about six seconds before the turn.
            if now.toTurn <= max(35, speed * 6) {
                if !turn.isGoal, said.insert("now\(index)").inserted { now.say = turn.now }
            } else if now.toTurn <= 200, now.toTurn > 80, said.insert("soon\(index)").inserted {
                now.say = "In \(Int((now.toTurn / 50).rounded() * 50)) meters, " + turn.soon.prefix(1).lowercased() + turn.soon.dropFirst()
            }
        }
        return now
    }
}
