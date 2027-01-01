// Getaway's own navigation: gets the cycling route, follows the rider on a map and says the turns.
import AVFoundation
import Combine
import MapKit
import SwiftUI

/// Asks FOSSGIS's free OpenStreetMap route server for a cycling route. Nil if it can't be reached or finds none.
/// Its rules: one request a second at most, a User-Agent that names the app, and credit to OpenStreetMap.
func fetchRoute(from: CLLocationCoordinate2D, to place: Place) async -> Route? {
    let ask: [String: Any] = [
        "locations": [["lat": from.latitude, "lon": from.longitude], ["lat": place.lat, "lon": place.lng]],
        "costing": "bicycle", "directions_options": ["units": "kilometers", "language": "en-US"],
    ]
    guard let json = try? JSONSerialization.data(withJSONObject: ask) else { return nil }
    var request = URLRequest(url: URL(string: "https://valhalla1.openstreetmap.de/route")!, timeoutInterval: 6)
    request.httpMethod = "POST"
    request.httpBody = json
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.setValue("Getaway/0.1 (private iPhone app)", forHTTPHeaderField: "User-Agent")
    guard let (data, _) = try? await URLSession.shared.data(for: request) else { return nil }
    return try? Route(valhalla: data)
}

final class Navigator: NSObject, ObservableObject, AVSpeechSynthesizerDelegate {
    @Published private(set) var guide: Guide?       // nil when not navigating
    @Published private(set) var now: Guide.Now?
    private(set) var target: Place?

    private var feed: AnyCancellable?
    private var lastAsk = Date.distantPast
    private let voice = AVSpeechSynthesizer()

    func begin(_ route: Route, to place: Place, ride: Ride) {
        voice.delegate = self
        target = place
        now = nil
        guide = Guide(route: route)
        lastAsk = Date()
        say("Route to \(place.name), \(shown(route.length).replacingOccurrences(of: " m", with: " meters")).")
        feed = ride.$location.compactMap { $0 }.sink { [weak self] in self?.update($0) }
    }

    func end() {
        feed = nil
        guide = nil
        now = nil
        hush()
    }

    func hush() { voice.stopSpeaking(at: .immediate) }

    private func update(_ fix: CLLocation) {
        guard var guide, let target else { return }
        let here = fix.coordinate
        let now = guide.update(lat: here.latitude, lng: here.longitude, accuracy: fix.horizontalAccuracy, speed: max(0, fix.speed))
        self.guide = guide
        self.now = now
        if let words = now.say { say(words) }
        guard now.lost, Date().timeIntervalSince(lastAsk) > 10 else { return }
        lastAsk = Date()
        let old = guide.route.id
        Task { @MainActor in
            // Only if nobody pressed End, or started another route, in the meantime.
            guard let route = await fetchRoute(from: here, to: target), self.guide?.route.id == old else { return }
            self.guide = Guide(route: route)
            say("New route.")
        }
    }

    // MARK: Voice

    private func say(_ words: String) {
        guard UserDefaults.standard.object(forKey: "voice") as? Bool ?? true else { return }
        // Music gets quieter while it speaks, then goes back up.
        let session = AVAudioSession.sharedInstance()
        try? session.setCategory(.playback, mode: .voicePrompt, options: [.duckOthers, .interruptSpokenAudioAndMixWithOthers])
        try? session.setActive(true)
        let line = AVSpeechUtterance(string: words)
        line.voice = AVSpeechSynthesisVoice(language: "en-US")
        voice.speak(line)
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) { releaseSound() }
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) { releaseSound() }

    private func releaseSound() {
        guard !voice.isSpeaking else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }
}

// MARK: The screen

struct NavScreen: View {
    @EnvironmentObject var nav: Navigator
    @EnvironmentObject var ride: Ride
    @AppStorage("voice") private var voice = true
    @AppStorage("limit") private var limit = 25.0
    let openMaps: (Place) -> Void

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let guide = nav.guide {
                GeometryReader { geo in
                    // The rider is always the map's middle, placed at 64 % of the height: more road ahead, and clear of
                    // the panel at the bottom. Apple's own tilted map puts up 3D buildings that hide the route, and they
                    // can't be switched off, so this is the flat map, leaned back here. Being leaned back it has to reach
                    // far beyond the screen; drawing it at two thirds and enlarging it saves the battery.
                    ZStack {
                        FollowMap(route: guide.route, along: guide.along, now: nav.now)
                            .frame(width: 520, height: 1450)
                            .scaleEffect(1.5)
                            .rotation3DEffect(.degrees(45), axis: (x: 1, y: 0, z: 0), perspective: 1.45)
                        RiderMark()
                    }
                    .position(x: geo.size.width / 2, y: geo.size.height * 0.64)
                    // The far end fades into the dark.
                    LinearGradient(colors: [.black, .black.opacity(0)], startPoint: UnitPoint(x: 0.5, y: 0.13), endPoint: UnitPoint(x: 0.5, y: 0.36))
                }
                .ignoresSafeArea()
                VStack(spacing: 0) {
                    turnBox
                    Spacer()
                    panel(guide)
                }
            }
        }
    }

    private var turnBox: some View {
        HStack(spacing: 18) {
            Image(systemName: nav.now?.arrived == true ? "flag.checkered" : nav.now?.turn?.symbol ?? "arrow.up")
                .font(.system(size: 46, weight: .bold))
                .frame(width: 62)
            VStack(alignment: .leading, spacing: 2) {
                if let now = nav.now, !now.arrived {
                    Text(shown(now.toTurn)).font(.system(size: 42, weight: .bold)).monospacedDigit()
                }
                Text(turnText).font(.title3.weight(.medium)).lineLimit(2).minimumScaleFactor(0.7).foregroundStyle(.white.opacity(0.9))
            }
            Spacer(minLength: 0)
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 20)
        .frame(minHeight: 112)
        .background(Color(red: 0.11, green: 0.36, blue: 1), in: RoundedRectangle(cornerRadius: 28))
        .shadow(color: .black.opacity(0.5), radius: 14, y: 8)
        .padding(.horizontal, 12)
        .accessibilityElement(children: .combine)
    }

    private var turnText: String {
        guard let now = nav.now else { return "Waiting for GPS…" }
        if now.arrived { return "You're at \(nav.target?.name ?? "your star")" }
        if now.lost { return "Finding a new route…" }
        return (now.turn?.text ?? "Follow the route").trimmingCharacters(in: ["."])
    }

    private func panel(_ guide: Guide) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Dial(kmh: ride.kmh, hot: ride.kmh > limit, accel: ride.accel)
                .frame(width: 176, height: 176)
                .padding(.top, -24)
            VStack(alignment: .leading, spacing: 9) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(shown(nav.now?.left ?? guide.route.length)) · \(max(1, Int(((nav.now?.seconds ?? guide.route.seconds) / 60).rounded()))) min")
                        .font(.title2.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                    Text(nav.target?.name ?? "").font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
                }
                HStack(spacing: 8) {
                    key("Google Maps") { if let target = nav.target { openMaps(target) } }
                    Button { voice.toggle() } label: {
                        Image(systemName: voice ? "speaker.wave.2.fill" : "speaker.slash.fill")
                            .frame(width: 44, height: 44)
                            .background(Color.white.opacity(0.12), in: Circle())
                    }
                    .accessibilityLabel(voice ? "Turn the voice off" : "Turn the voice on")
                }
                key("End", colour: Color(red: 1, green: 0.42, blue: 0.48), back: Color.red.opacity(0.22)) { withAnimation { nav.end() } }
                Text("Map: Apple · Route: © OpenStreetMap contributors").font(.system(size: 9)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.6)
            }
            .foregroundStyle(.white)
            .padding(.top, 18)
        }
        .padding(.horizontal, 14)
        .background(alignment: .top) {
            UnevenTop().fill(Color(red: 0.04, green: 0.05, blue: 0.08)).ignoresSafeArea(edges: .bottom)
        }
        .onChange(of: voice) { on in if !on { nav.hush() } }
    }

    private func key(_ title: String, colour: Color = .white, back: Color = .white.opacity(0.12), action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title).font(.callout.weight(.semibold)).foregroundStyle(colour).lineLimit(1).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(back, in: Capsule())
        }
    }
}

/// A box with only its top corners rounded.
struct UnevenTop: Shape {
    func path(in rect: CGRect) -> Path {
        Path(UIBezierPath(roundedRect: rect, byRoundingCorners: [.topLeft, .topRight], cornerRadii: CGSize(width: 32, height: 32)).cgPath)
    }
}

struct RiderMark: View {
    var body: some View {
        ZStack {
            Circle().fill(Color(red: 0.3, green: 0.58, blue: 1).opacity(0.28)).frame(width: 84, height: 84)
            Path { p in
                p.move(to: CGPoint(x: 26, y: 0)); p.addLine(to: CGPoint(x: 52, y: 62))
                p.addLine(to: CGPoint(x: 26, y: 50)); p.addLine(to: CGPoint(x: 0, y: 62)); p.closeSubpath()
            }
            .fill(.white)
            .frame(width: 52, height: 62)
        }
        .rotation3DEffect(.degrees(40), axis: (x: 1, y: 0, z: 0))
        .shadow(color: .black.opacity(0.5), radius: 6)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Apple's map in the dark look, turned the way the rider is going, with the rider in the middle.
struct FollowMap: UIViewRepresentable {
    let route: Route
    let along: Double
    let now: Guide.Now?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.overrideUserInterfaceStyle = .dark
        let look = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        look.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = look
        map.showsCompass = false
        map.isUserInteractionEnabled = false        // it always follows; a stray touch on a handlebar must not move it
        map.delegate = context.coordinator
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let me = context.coordinator
        if me.shownRoute != route.id {
            me.shownRoute = route.id
            map.removeOverlays(map.overlays)
            me.renderers = [:]
            map.removeAnnotations(map.annotations)
            let path = route.points.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng) }
            me.glow = MKPolyline(coordinates: path, count: path.count)
            me.line = MKPolyline(coordinates: path, count: path.count)
            map.addOverlays([me.glow!, me.line!], level: .aboveRoads)
            let star = MKPointAnnotation()
            star.coordinate = path[path.count - 1]
            map.addAnnotation(star)
        }
        // The part already ridden disappears, a few metres late because the map is still gliding there.
        for renderer in me.renderers.values {
            renderer.strokeStart = route.length > 0 ? max(0, along - 8) / route.length : 0
            renderer.setNeedsDisplay()
        }

        let start = route.points[0]
        let middle = CLLocationCoordinate2D(latitude: now?.lat ?? start.lat, longitude: now?.lng ?? start.lng)
        if !me.landed {         // from high above, flying down to the rider
            map.camera = MKMapCamera(lookingAtCenter: middle, fromDistance: 6000, pitch: 0, heading: 0)
            guard now != nil else { return }
            me.landed = true
            me.flying = Date().addingTimeInterval(1.6)
        } else if Date() < me.flying { return }
        guard let now, me.last?.latitude != middle.latitude || me.last?.longitude != middle.longitude else { return }
        me.last = middle
        // GPS sends one position a second; glide for as long, so the map never stands still in between.
        let fly = Date() < me.flying
        UIView.animate(withDuration: fly ? 1.6 : 1.05, delay: 0, options: fly ? .curveEaseInOut : [.curveLinear, .beginFromCurrentState]) {
            map.camera = MKMapCamera(lookingAtCenter: middle, fromDistance: 1250, pitch: 0, heading: now.heading)
        }
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var shownRoute: UUID?
        var glow, line: MKPolyline?
        var renderers: [ObjectIdentifier: MKPolylineRenderer] = [:]
        var landed = false
        var flying = Date.distantPast
        var last: CLLocationCoordinate2D?

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            let renderer = MKPolylineRenderer(overlay: overlay)
            let isGlow = overlay === glow
            renderer.strokeColor = isGlow ? UIColor(red: 0.17, green: 0.45, blue: 1, alpha: 0.45) : UIColor(red: 0.36, green: 0.7, blue: 1, alpha: 1)
            renderer.lineWidth = isGlow ? 14 : 7
            renderer.lineCap = .round
            renderer.lineJoin = .round
            renderers[ObjectIdentifier(overlay)] = renderer
            return renderer
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            let pin = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: "star")
            pin.glyphImage = UIImage(systemName: "star.fill")
            pin.markerTintColor = UIColor(red: 0.11, green: 0.36, blue: 1, alpha: 1)
            pin.displayPriority = .required
            return pin
        }
    }
}
