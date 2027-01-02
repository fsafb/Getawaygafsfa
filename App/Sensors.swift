// The iPhone's sensors: GPS for speed, position and the trip numbers; the motion sensor for cornering and lean.
import CoreLocation
import CoreMotion
import UIKit

/// How the app's screen is turned right now.
var screenSide: UIInterfaceOrientation {
    (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.interfaceOrientation ?? .portrait
}

final class Ride: NSObject, ObservableObject, CLLocationManagerDelegate {
    @Published var kmh = 0.0
    @Published var accel = 0.0      // m/s², from how the GPS speed changes; + = speeding up
    @Published var location: CLLocation?
    @Published var heading: Double?
    @Published var denied = false
    @Published var sprint = Sprint()
    // The trip survives closing the app; "Reset trip" clears it.
    @Published var distance = UserDefaults.standard.double(forKey: "tripMetres")
    @Published var rideTime = UserDefaults.standard.double(forKey: "tripSeconds")
    @Published var topKmh = UserDefaults.standard.double(forKey: "tripTop")

    private let manager = CLLocationManager()
    private var last: CLLocation?
    private var gpsKmh = 0.0                // the speed as the GPS last told it; `kmh` may be ahead of it
    private var quick = QuickSpeed()
    private var feels = 0
    /// The "Quick speed" switch on the More tab; on unless switched off.
    private var quickOn: Bool { UserDefaults.standard.object(forKey: "quickSpeed") as? Bool ?? true }
    private var lastMoved = Date()

    /// Which way the screen's top points, in compass degrees. While riding, the GPS direction of travel is used,
    /// because a compass next to a motor and a metal handlebar can be off; at a standstill, the compass.
    var facing: Double? {
        if kmh > 5, let course = location?.course, course >= 0 { return course }
        return heading
    }

    /// Best position there is right now, even an older one, so PANIC still works before the first fresh fix.
    var lastKnown: CLLocation? { location ?? manager.location }

    func start() {
        manager.delegate = self
        manager.desiredAccuracy = kCLLocationAccuracyBestForNavigation
        manager.activityType = .otherNavigation
        manager.requestWhenInUseAuthorization()
        // The trip keeps counting while another app (Google Maps) is in front. iOS shows its blue location marker then.
        manager.allowsBackgroundLocationUpdates = true
        manager.showsBackgroundLocationIndicator = true
        manager.pausesLocationUpdatesAutomatically = false      // iOS's own pause doesn't restart by itself after a red light
        lastMoved = Date()
        manager.startUpdatingLocation()
        manager.headingFilter = 2       // degrees; every tiny wobble of the compass would redraw the screen
        manager.startUpdatingHeading()
        UIDevice.current.isBatteryMonitoringEnabled = true
    }

    /// One reading of the motion sensor, 30 a second: carries the speed on between the GPS readings.
    func feel(_ a: QuickSpeed.Vector, down: QuickSpeed.Vector, turn: Double, step: Double) {
        quick.feel(a, down: down, turn: turn, step: step)
        feels += 1
        guard quickOn, feels % 3 == 0 else { return }      // shown 10 times a second; more would only cost battery
        let shown = quickKmh
        if abs(shown - kmh) >= 0.1 { kmh = shown }
    }

    /// Under 1 km/h counts as standing, as with the GPS alone.
    private var quickKmh: Double {
        let shown = quick.shown * 3.6
        return shown < 1 ? 0 : shown
    }

    func resetTrip() {
        distance = 0; rideTime = 0; topKmh = 0
        saveTrip()
    }

    private func saveTrip() {
        UserDefaults.standard.set(distance, forKey: "tripMetres")
        UserDefaults.standard.set(rideTime, forKey: "tripSeconds")
        UserDefaults.standard.set(topKmh, forKey: "tripTop")
    }

    func locationManagerDidChangeAuthorization(_ manager: CLLocationManager) {
        denied = manager.authorizationStatus == .denied || manager.authorizationStatus == .restricted
    }

    func locationManager(_ manager: CLLocationManager, didUpdateLocations locations: [CLLocation]) {
        for fix in locations {
            // Skip fixes that are vague (worse than 50 m) or left over from before the app was opened.
            guard fix.horizontalAccuracy >= 0, fix.horizontalAccuracy <= 50, fix.timestamp.timeIntervalSinceNow > -10 else { continue }
            // GPS wobbles a little at a standstill; under 1 km/h counts as standing. Speed is negative when unknown.
            let now = fix.speed > 0.3 ? fix.speed * 3.6 : 0
            // A gap of 5 s or more means the app was in the background: nothing is counted across it.
            if let last, case let gap = fix.timestamp.timeIntervalSince(last.timestamp), gap > 0, gap < 5 {
                if now > 0 {
                    distance += fix.distance(from: last)
                    rideTime += gap
                }
                accel += ((now - gpsKmh) / 3.6 / gap - accel) * 0.6       // lightly smoothed, GPS speed is a bit jumpy
            } else {
                accel = 0
            }
            topKmh = max(topKmh, now)
            sprint.feed(kmh: now, at: fix.timestamp.timeIntervalSinceReferenceDate)
            if now > 0 { lastMoved = fix.timestamp }
            quick.fix(speed: now / 3.6, at: fix.timestamp.timeIntervalSinceReferenceDate)
            gpsKmh = now
            kmh = quickOn ? quickKmh : now
            last = fix
            location = fix
        }
        saveTrip()
        // Forgotten in the background: after 15 minutes without moving, GPS is let go so it can't drain the battery.
        // Opening the app switches it back on.
        if UIApplication.shared.applicationState == .background, Date().timeIntervalSince(lastMoved) > 900 {
            manager.allowsBackgroundLocationUpdates = false
        }
    }

    func locationManager(_ manager: CLLocationManager, didUpdateHeading newHeading: CLHeading) {
        // Named the other way round: the phone turned left is the screen turned right.
        let side: CLDeviceOrientation = screenSide == .landscapeRight ? .landscapeLeft : screenSide == .landscapeLeft ? .landscapeRight : .portrait
        if manager.headingOrientation != side { manager.headingOrientation = side }
        heading = newHeading.trueHeading >= 0 ? newHeading.trueHeading : newHeading.magneticHeading
    }

    func locationManager(_ manager: CLLocationManager, didFailWithError error: Error) {}
}

final class Motion: ObservableObject {
    @Published var turn = 0.0       // how fast the bike is turning, radians a second, + = to the right
    @Published var lean = 0.0       // degrees, + = leaning right

    private let manager = CMMotionManager()
    private var rawLean = 0.0
    private var lastTime: TimeInterval?
    /// Gets every reading: acceleration without gravity (g), the direction of gravity, the turning rate, seconds since the last one.
    var onReading: ((QuickSpeed.Vector, QuickSpeed.Vector, Double, Double) -> Void)?
    // Kept apart for upright and sideways, which are two different mounts.
    private var leanZero = ["leanZero": UserDefaults.standard.double(forKey: "leanZero"), "leanZeroWide": UserDefaults.standard.double(forKey: "leanZeroWide")]
    private var zeroKey: String { screenSide.isLandscape ? "leanZeroWide" : "leanZero" }

    func start() {
        guard manager.isDeviceMotionAvailable, !manager.isDeviceMotionActive else { return }
        manager.deviceMotionUpdateInterval = 1.0 / 30
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let motion else { return }
            let down = motion.gravity, spin = motion.rotationRate
            // Spin around the "down" direction is the turning of the bike, however the phone is mounted or tilted.
            let yaw = spin.x * down.x + spin.y * down.y + spin.z * down.z
            self.turn += (yaw - self.turn) * 0.07           // smoothed over about half a second, so a twitch of the handlebar or hand isn't a corner
            let push = motion.userAcceleration
            self.onReading?((push.x, push.y, push.z), (down.x, down.y, down.z), yaw, min(0.1, self.lastTime.map { motion.timestamp - $0 } ?? 1.0 / 30))
            self.lastTime = motion.timestamp
            // Lean = how far the screen's right side dips.
            let side = screenSide == .landscapeRight ? -down.y : screenSide == .landscapeLeft ? down.y : down.x
            self.rawLean = asin(max(-1, min(1, side))) * 180 / .pi
            self.lean = self.rawLean - (self.leanZero[self.zeroKey] ?? 0)
        }
    }

    /// Calls the current position "upright", for a mount that doesn't sit perfectly level.
    func zeroLean() {
        leanZero[zeroKey] = rawLean
        UserDefaults.standard.set(rawLean, forKey: zeroKey)
    }
}
