// The main screens: speedometer page with PANIC, second page with the extra gauges, settings and starred places.
import CoreLocation
import SwiftUI
import UniformTypeIdentifiers

@main
struct GetawayApp: App {
    @StateObject private var ride = Ride()
    @StateObject private var motion = Motion()
    @StateObject private var store = PlaceStore()
    @StateObject private var nav = Navigator()
    @AppStorage("sun") private var sun = false

    var body: some Scene {
        WindowGroup {
            Root()
                .environmentObject(ride)
                .environmentObject(motion)
                .environmentObject(store)
                .environmentObject(nav)
                .preferredColorScheme(sun ? .light : .dark)
        }
    }
}

/// The app's colours: the first for the normal dark look, the second for sun mode (black on white reads best in sunlight).
extension Color {
    static func pick(_ dark: Color, _ sun: Color) -> Color {
        Color(UIColor { $0.userInterfaceStyle == .light ? UIColor(sun) : UIColor(dark) })
    }
    static let page = pick(.black, .white)
    static let card = pick(.white.opacity(0.1), .black.opacity(0.08))
    static let soft = pick(Color(white: 0.6), Color(white: 0.2))
}

/// The starred places, kept in a file inside the app.
final class PlaceStore: ObservableObject {
    @Published var places: [Place] = [] {
        didSet { try? JSONEncoder().encode(places).write(to: file, options: .atomic) }
    }
    /// Where the ride is parked, if it is.
    @Published var parked: Place? {
        didSet { UserDefaults.standard.set(try? JSONEncoder().encode(parked), forKey: "parked") }
    }
    private let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("places.json")

    init() {
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Place].self, from: data) { places = saved }
        parked = UserDefaults.standard.data(forKey: "parked").flatMap { try? JSONDecoder().decode(Place.self, from: $0) }
    }

    /// Adds the places that aren't there yet and says how many that were.
    @discardableResult func add(_ new: [Place]) -> Int {
        let before = places.count
        places = merged(places, with: new)
        return places.count - before
    }
}

/// Follows a Google Maps link (also the short "Copy link" kind) to the place's position.
func resolveMapsLink(_ link: String, name: String? = nil) async -> Place? {
    guard let url = URL(string: link.replacingOccurrences(of: "http://", with: "https://")) else { return nil }
    // Plain request on purpose: Google answers a browser-like one with a script page instead of forwarding to the real link.
    guard let (data, response) = try? await URLSession.shared.data(from: url) else { return nil }
    let landed = response.url?.absoluteString ?? link
    let page = String(decoding: data, as: UTF8.self)
    guard let spot = coordinates(inLink: landed) ?? coordinates(in: page) ?? coordinates(inLink: landed, loose: true) else { return nil }
    return Place(name: name ?? placeName(inLink: landed) ?? "Starred place", lat: spot.lat, lng: spot.lng)
}

/// Rain in the next hour, from Open-Meteo (free for private use, no key). Asked every ten minutes.
final class RainWatch: ObservableObject {
    @Published private var ends: [Double] = []
    private var amounts: [Double] = []
    private var sunset: Double?
    /// Where the wind comes from (degrees, 0 is north) and how strong (km/h). "demoWind" is only set by the automatic simulator pictures.
    private(set) var wind: (from: Double, kmh: Double)? = UserDefaults.standard.bool(forKey: "demoWind") ? (250, 18) : nil
    private var asked = Date.distantPast

    var text: String? { UserDefaults.standard.string(forKey: "demoRain") ?? rainText(ends: ends, amounts: amounts, now: Date().timeIntervalSince1970) }
    var dusk: String? { UserDefaults.standard.string(forKey: "demoSunset") ?? sunsetText(sunset: sunset, now: Date().timeIntervalSince1970) }

    func check(_ here: CLLocationCoordinate2D) {
        guard Date().timeIntervalSince(asked) > 600 else { return }
        asked = Date()
        // Two decimals are about a kilometre: enough for rain, and the service doesn't learn the exact spot.
        let spot = String(format: "latitude=%.2f&longitude=%.2f", here.latitude, here.longitude)
        let url = URL(string: "https://api.open-meteo.com/v1/forecast?\(spot)&minutely_15=precipitation&forecast_minutely_15=8&daily=sunset&forecast_days=1&current=wind_speed_10m,wind_direction_10m&timezone=auto&timeformat=unixtime")!
        struct Answer: Decodable { struct Quarters: Decodable { let time: [Double], precipitation: [Double?] }; let minutely_15: Quarters }
        // Read apart from the rain, so a surprise in one doesn't take the other with it.
        struct Extras: Decodable {
            struct Day: Decodable { let sunset: [Double] }
            struct Now: Decodable { let wind_speed_10m: Double, wind_direction_10m: Double }
            let daily: Day?
            let current: Now?
        }
        Task { @MainActor in
            guard let (data, _) = try? await URLSession.shared.data(from: url) else { return }
            if let extras = try? JSONDecoder().decode(Extras.self, from: data) {
                sunset = extras.daily?.sunset.first
                wind = extras.current.map { ($0.wind_direction_10m, $0.wind_speed_10m) }
            }
            guard let quarters = (try? JSONDecoder().decode(Answer.self, from: data))?.minutely_15 else { objectWillChange.send(); return }
            amounts = quarters.precipitation.map { $0 ?? 0 }
            ends = quarters.time
        }
    }
}

/// The notes above the dial: rain coming, sunset coming, and the wind once it is strong enough to feel.
struct WeatherPills: View {
    @EnvironmentObject var weather: RainWatch
    @EnvironmentObject var ride: Ride

    var body: some View {
        VStack(spacing: 6) {
            if let text = weather.text { pill(Label(text, systemImage: "cloud.rain.fill"), Color(red: 0.1, green: 0.33, blue: 0.75)) }
            HStack(spacing: 6) {
                if let text = weather.dusk { pill(Label(text, systemImage: "sunset.fill"), Color(red: 0.8, green: 0.38, blue: 0.08)) }
                if let wind = weather.wind, wind.kmh >= 10 {
                    pill(HStack(spacing: 6) {
                        // The arrow flies with the wind as the rider sees it: pointing down is headwind.
                        if let facing = ride.facing { Image(systemName: "arrow.down").rotationEffect(.degrees(wind.from - facing)) } else { Image(systemName: "wind") }
                        Text("Wind \(Int(wind.kmh.rounded())) km/h")
                    }, Color(red: 0.25, green: 0.3, blue: 0.4))
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }

    private func pill(_ content: some View, _ colour: Color) -> some View {
        content
            .font(.subheadline.weight(.semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(colour, in: Capsule())
    }
}

struct Root: View {
    @EnvironmentObject var ride: Ride
    @EnvironmentObject var motion: Motion
    @EnvironmentObject var store: PlaceStore
    @EnvironmentObject var nav: Navigator
    @Environment(\.scenePhase) private var phase
    @AppStorage("page") private var page = 0
    @AppStorage("clipSeen") private var clipSeen = -1      // the clipboard content that was already offered
    @AppStorage("sun") private var sun = false
    @StateObject private var rain = RainWatch()
    @State private var oldBrightness: CGFloat?
    @State private var stoodSince: Date?
    @State private var resting = false                     // stood still for a while: the screen is dimmed
    @State private var incoming: (place: Place, sent: Double?)?
    @State private var panic = false
    @State private var linkOffer = false
    @State private var note = ""

    var body: some View {
        ZStack {
            Color.page.ignoresSafeArea()
            TabView(selection: $page) {
                MainPage(note: $note, panic: { firePanic() }, findParked: { if let spot = store.parked { go(to: spot, as: .parked) } }).tag(0)
                MorePage(note: $note).tag(1)
            }
            .tabViewStyle(.page)
            .indexViewStyle(.page(backgroundDisplayMode: sun ? .always : .automatic))      // white dots need a backing on white
            if nav.guide != nil { NavScreen(openMaps: { openRoute(to: $0, onFoot: nav.goal.onFoot) }).transition(.opacity).zIndex(1) }
            if panic { PanicLights().transition(.opacity).zIndex(2) }
            // While dimmed, the first tap anywhere only brings the light back.
            if resting { Color.clear.contentShape(Rectangle()).ignoresSafeArea().onTapGesture { stoodSince = Date(); resting = false }.zIndex(3) }
        }
        .environmentObject(rain)
        .safeAreaInset(edge: .top) { if linkOffer { offerBar } }
        .onAppear { wake() }
        .onChange(of: phase) { now in
            if now == .active { wake() }
            stoodSince = nil
            resting = false
            light(active: now == .active)      // "phase" itself may still hold the old value in here
        }
        .onChange(of: sun) { _ in light(active: phase == .active) }
        .onChange(of: resting) { _ in light(active: phase == .active) }
        // Standing still on the ride page for 15 seconds dims the screen to save battery; rolling again brings it back.
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { now in
            guard ride.kmh < 1, page == 0, nav.guide == nil, !panic, phase == .active else { stoodSince = nil; resting = false; return }
            if let since = stoodSince { resting = now.timeIntervalSince(since) > 15 } else { stoodSince = now }
        }
        .onReceive(ride.$location) { if let here = $0?.coordinate { rain.check(here) } }
        // "demoPanic" is only set by the automatic simulator pictures, which can't press the button.
        .onChange(of: ride.location != nil) { ready in
            guard ready else { return }
            rideToBuddy()
            if UserDefaults.standard.bool(forKey: "demoPanic") { firePanic() }
        }
        .onOpenURL { url in
            incoming = buddy(from: url)
            if incoming == nil { note = "That link has no place in it." }
            rideToBuddy()
        }
    }

    private var offerBar: some View {
        HStack(spacing: 12) {
            Text("Link copied. Add it as a starred place?").font(.footnote)
            Spacer()
            Button("Add") { addCopiedLink() }.buttonStyle(.borderedProminent)
            Button { closeOffer() } label: { Image(systemName: "xmark") }
                .accessibilityLabel("Don't add")
        }
        .padding(12)
        .background(Color.pick(Color(white: 0.16), Color(white: 0.9)), in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal)
    }

    /// Dimmed while standing still, full brightness in sun mode; otherwise, and when the app is left, the phone's own brightness.
    private func light(active: Bool) {
        let own = oldBrightness ?? UIScreen.main.brightness
        if active, resting || sun {
            oldBrightness = own
            UIScreen.main.brightness = resting ? own * 0.3 : 1
        } else if let old = oldBrightness {
            UIScreen.main.brightness = old
            oldBrightness = nil
        }
    }

    private func wake() {
        UIApplication.shared.isIdleTimerDisabled = true     // the screen stays on while the app is open
        light(active: true)
        // Only set by the automatic simulator pictures, which can't turn the phone.
        if UserDefaults.standard.bool(forKey: "demoWide") {
            (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.requestGeometryUpdate(.iOS(interfaceOrientations: .landscapeRight))
        }
        if let link = UserDefaults.standard.string(forKey: "demoLink").flatMap(URL.init) { incoming = buddy(from: link) }
        ride.start()
        motion.start()
        // Asking whether the clipboard holds a web link doesn't show iOS's paste question; reading it (on "Add") does.
        let board = UIPasteboard.general
        guard board.changeCount != clipSeen else { return }
        board.detectPatterns(for: [UIPasteboard.DetectionPattern.probableWebURL]) { result in
            guard case .success(let found) = result, found.contains(.probableWebURL) else { return }
            DispatchQueue.main.async { linkOffer = true }
        }
    }

    private func closeOffer() {
        linkOffer = false
        clipSeen = UIPasteboard.general.changeCount
    }

    private func addCopiedLink() {
        closeOffer()
        let text = UIPasteboard.general.string ?? UIPasteboard.general.url?.absoluteString ?? ""
        guard let link = mapsLink(in: text) else { note = "The copied link isn't from Google Maps."; return }
        note = "Looking up the place…"
        Task { @MainActor in
            if let place = await resolveMapsLink(link) {
                note = store.add([place]) == 1 ? "Added \(place.name)." : "\(place.name) is already starred."
            } else {
                note = "Couldn't read the position from that link."
            }
        }
    }

    private func firePanic() {
        guard !panic else { return }
        guard let here = ride.lastKnown?.coordinate else { note = "No GPS position yet. Try again in a moment."; return }
        guard let target = nearest(store.places, lat: here.latitude, lng: here.longitude)?.place else {
            note = "No starred places yet. Add them on the second page."; return
        }
        withAnimation(.easeOut(duration: 0.3)) { panic = true }
        go(to: target, as: .star)
    }

    private func go(to target: Place, as goal: Goal, sent: Double? = nil) {
        guard let here = ride.lastKnown?.coordinate else { note = "No GPS position yet. Try again in a moment."; return }
        note = "Finding the route…"
        Task { @MainActor in
            async let found = fetchRoute(from: here, to: target, onFoot: goal.onFoot)        // already on its way while the lights flash
            if panic {
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                withAnimation(.easeIn(duration: 0.3)) { panic = false }
            }
            if let route = await found {
                withAnimation(.easeOut(duration: 0.3)) { nav.begin(route, to: target, goal: goal, sent: sent, ride: ride) }
            } else {
                openRoute(to: target, onFoot: goal.onFoot)       // no internet or the server is down: Google Maps instead
            }
            note = ""
        }
    }

    /// A friend's link opened the app. Right after a cold start there may be no position yet, so it waits for one.
    private func rideToBuddy() {
        guard let friend = incoming, ride.lastKnown != nil else { return }
        incoming = nil
        go(to: friend.place, as: .buddy, sent: friend.sent)
    }

    private func openRoute(to place: Place, onFoot: Bool) {
        let mode = onFoot ? "walking" : "bicycling"
        let spot = String(format: "%.6f,%.6f", place.lat, place.lng)
        // Only the web-style link can ask Google Maps to start navigating right away; iOS hands it straight to the app.
        let go = URL(string: "https://www.google.com/maps/dir/?api=1&destination=\(spot)&travelmode=\(mode)&dir_action=navigate")!
        let app = URL(string: "comgooglemaps://?daddr=\(spot)&directionsmode=\(mode)")!
        UIApplication.shared.open(go, options: [.universalLinksOnly: true]) { opened in
            guard !opened else { return }
            // The app didn't take the link: open it the old way (route shown, Start by hand), or in the browser without the app.
            UIApplication.shared.open(app) { opened in
                if !opened { UIApplication.shared.open(go) }
            }
        }
    }
}

/// Red from the left, blue from the right, taking turns like police lights.
struct PanicLights: View {
    @State private var red = true

    var body: some View {
        ZStack {
            LinearGradient(colors: [.red, .red.opacity(0)], startPoint: .leading, endPoint: UnitPoint(x: 0.8, y: 0.5))
                .opacity(red ? 1 : 0.1)
            LinearGradient(colors: [.blue, .blue.opacity(0)], startPoint: .trailing, endPoint: UnitPoint(x: 0.2, y: 0.5))
                .opacity(red ? 0.1 : 1)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.25).repeatForever(autoreverses: true)) { red = false }
        }
    }
}

// MARK: Page 1

struct MainPage: View {
    @EnvironmentObject var ride: Ride
    @EnvironmentObject var store: PlaceStore
    @AppStorage("limit") private var limit = 25.0
    @Environment(\.verticalSizeClass) private var height
    @State private var askFound = false
    @AppStorage("myName") private var myName = ""
    @Binding var note: String
    let panic: () -> Void
    let findParked: () -> Void
    private var wide: Bool { height == .compact }       // phone mounted sideways

    var body: some View {
        if wide {
            HStack(spacing: 16) {
                VStack(spacing: 6) { WeatherPills(); dial }
                VStack(spacing: 8) { numbers }
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
        } else {
            VStack(spacing: 10) { WeatherPills(); dial; numbers }
                .padding(.horizontal, 16)
                .padding(.bottom, 44)       // room for the page dots
        }
    }

    private var dial: some View {
        // "demoAccel" is only set by the automatic simulator pictures, to show the speeding-up look.
        let accel = max(ride.accel, UserDefaults.standard.double(forKey: "demoAccel"))
        return SlidingDial(kmh: ride.kmh, hot: ride.kmh > limit, accel: accel)
            .overlay(alignment: .topLeading) {
                if store.parked == nil {
                    Button { park() } label: {
                        Image(systemName: "parkingsign").font(.title3.weight(.semibold)).foregroundStyle(Color.primary)
                            .frame(width: 48, height: 48)
                            .background(Color.card, in: Circle())
                    }
                    .accessibilityLabel("I parked here")
                }
            }
    }

    private func park() {
        guard let here = ride.lastKnown?.coordinate else { note = "No GPS position yet. Try again in a moment."; return }
        store.parked = Place(name: "your parked ride", lat: here.latitude, lng: here.longitude)
        note = ""
    }

    @ViewBuilder private var numbers: some View {
        let hit = ride.location.flatMap { nearest(store.places, lat: $0.coordinate.latitude, lng: $0.coordinate.longitude) }
            HStack(spacing: 10) {
                Stat("Trip", String(format: "%.2f km", ride.distance / 1000))
                Stat("Ride time", span(ride.rideTime))
            }
            HStack(spacing: 10) {
                Stat("Top", String(format: "%.1f km/h", ride.topKmh))
                Stat("Average", String(format: "%.1f km/h", ride.rideTime > 0 ? ride.distance / ride.rideTime * 3.6 : 0))
            }
            let message = ride.denied ? "Location is switched off for this app. Turn it on in Settings." : note
            if !wide || !message.isEmpty {
                Text(message)
                    .font(.footnote).foregroundStyle(Color.soft).lineLimit(2)
                    .frame(maxWidth: .infinity, minHeight: 18)
            }
            Button(action: panic) {
                Text("PANIC")
                    .font(.system(size: 40, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: wide ? 72 : 104)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 28))
            }
            .accessibilityHint("Opens the route to the nearest starred place")
            HStack(spacing: 8) {
                if let hit { arrow(to: hit.place) }
                Text(hit.map { String(format: "Nearest star: %.0f m · ", $0.metres) + $0.place.name }
                     ?? (store.places.isEmpty ? "No starred places yet" : "Nearest star: … m"))
                    .font(.subheadline.weight(.medium)).foregroundStyle(Color.soft)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if let here = ride.location?.coordinate {
                    ShareLink(item: shareText(lat: here.latitude, lng: here.longitude, name: myName, time: Date().timeIntervalSince1970)) {
                        Image(systemName: "square.and.arrow.up").font(.body.weight(.semibold)).foregroundStyle(Color.primary)
                            .frame(width: 44, height: 40)
                            .background(Color.card, in: Capsule())
                    }
                    .accessibilityLabel("Send a friend where I am")
                }
            }
            if let spot = store.parked {
                HStack(spacing: 10) {
                    arrow(to: spot)
                    Text("Parked ride: " + (ride.location.map { String(format: "%.0f m", metres($0.coordinate.latitude, $0.coordinate.longitude, spot.lat, spot.lng)) } ?? "… m"))
                        .font(.subheadline.weight(.medium)).lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 0)
                    Button("Take me there", action: findParked).font(.subheadline.weight(.semibold)).frame(minHeight: 44)
                    Button { askFound = true } label: { Image(systemName: "xmark").frame(width: 36, height: 44) }
                        .foregroundStyle(Color.soft).accessibilityLabel("Forget the parking spot")
                }
                .padding(.leading, 14).padding(.trailing, 4)
                .background(Color.card, in: RoundedRectangle(cornerRadius: 16))
                .confirmationDialog("Forget the parking spot?", isPresented: $askFound, titleVisibility: .visible) {
                    Button("Forget it", role: .destructive) { store.parked = nil }
                }
            }
    }

    /// Arrow towards a place, as seen from the way the screen's top points.
    @ViewBuilder private func arrow(to place: Place) -> some View {
        if let here = ride.location?.coordinate, let facing = ride.facing {
            Image(systemName: "location.north.fill")
                .font(.title3)
                .foregroundStyle(Color.pick(Color(red: 0.42, green: 0.86, blue: 1), Color(red: 0, green: 0.3, blue: 0.95)))
                .rotationEffect(.degrees(bearing(here.latitude, here.longitude, place.lat, place.lng) - facing))
                .accessibilityHidden(true)
        }
    }

    private func span(_ seconds: Double) -> String {
        let s = Int(seconds)
        return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
    }
}

/// The dial, pushed sideways in corners. On its own so only it redraws 30 times a second.
struct SlidingDial: View {
    @EnvironmentObject var motion: Motion
    @AppStorage("flipSlide") private var flip = false
    let kmh: Double
    let hot: Bool
    let accel: Double

    var body: some View {
        // Sideways force in g = speed × turning rate ÷ gravity. The dial goes to the outside of the corner,
        // like the rider's body; 0.4 g is the full slide.
        let g = kmh / 3.6 * motion.turn / 9.81
        let push = max(-1, min(1, -g / 0.4)) * (flip ? -1 : 1)
        Dial(kmh: kmh, hot: hot, push: push, accel: accel)
            .padding(.horizontal, 40)
            .offset(x: push * 40)
    }
}

/// The colour of the ring and the sky, picked on page 2.
enum DialColour: String, CaseIterable {
    case theme, blue, purple, green, red, pink, rainbow     // theme: the colours that go with the picked dial

    /// Place on the colour wheel, 0…1. Rainbow goes round it slowly, once in 40 seconds.
    func hue(at time: Date = Date()) -> Double {
        switch self {
        case .theme, .blue: return 0.614
        case .purple: return 0.72
        case .green: return 0.41
        case .red: return 0.985
        case .pink: return 0.91
        case .rainbow: return (time.timeIntervalSinceReferenceDate / 40).truncatingRemainder(dividingBy: 1)
        }
    }
}

/// The inside of an old endurance racer's dial, kept as plain as the real ones: flat black, white print, one orange
/// pointer, red from the set speed on, and a small red mark that stays at the trip's top speed.
struct Endurance: View {
    let kmh: Double
    let top: Double
    let redFrom: Double
    let sun: Bool
    private static let full = 70.0
    private static let red = Color(red: 0.9, green: 0.21, blue: 0.17)

    /// Where a speed sits on the scale: 0 at the lower left, 70 at the lower right, three quarters of a circle.
    private static func angle(_ kmh: Double) -> Angle { .degrees(135 + 270 * min(max(kmh, 0), full) / full) }

    var body: some View {
        GeometryReader { geo in
            let r = min(geo.size.width, geo.size.height) / 2       // every size below is a share of the face's radius
            let ink = sun ? Color.black : Color(white: 0.95)
            ZStack {
                Circle().fill(sun ? Color.white : Color(red: 0.043, green: 0.047, blue: 0.055))
                if redFrom < Self.full {
                    Circle().trim(from: 0, to: 0.75 * (Self.full - redFrom) / Self.full)
                        .rotation(Self.angle(redFrom))
                        .stroke(Self.red, lineWidth: r * 0.035)
                        .padding(r * 0.078)
                }
                Canvas { context, size in
                    let mid = CGPoint(x: size.width / 2, y: size.height / 2)
                    for k in stride(from: 0.0, through: Self.full, by: 2) {
                        let big = k.truncatingRemainder(dividingBy: 10) == 0
                        let length = r * (big ? 0.11 : 0.05), width = r * (big ? 0.018 : 0.008)
                        var mark = context
                        mark.translateBy(x: mid.x, y: mid.y)
                        mark.rotate(by: Self.angle(k))
                        mark.fill(Path(CGRect(x: r * 0.94 - length, y: -width / 2, width: length, height: width)), with: .color(ink))
                        guard big else { continue }
                        let a = Self.angle(k).radians
                        context.draw(Text(String(Int(k))).font(.system(size: r * 0.17, weight: .medium)).foregroundColor(k >= redFrom ? Self.red : ink),
                                     at: CGPoint(x: mid.x + r * 0.66 * cos(a), y: mid.y + r * 0.66 * sin(a)))
                    }
                }
                // The number sits in the middle, as big as fits between the marks; the needle is a short pointer around it.
                Text(String(format: "%.1f", kmh)).font(.system(size: r * 0.4, weight: .semibold)).monospacedDigit().foregroundStyle(ink)
                    .lineLimit(1).minimumScaleFactor(0.5).frame(width: r * 0.98)
                Text("km/h").font(.system(size: r * 0.085, weight: .semibold)).foregroundStyle(Color(white: 0.55)).offset(y: r * 0.27)
                if top > 0 {
                    Rectangle().fill(Self.red).frame(width: r * 0.14, height: r * 0.022).offset(x: r * 0.83)       // ends just inside the red band, where red on red would vanish
                        .rotationEffect(Self.angle(top))
                }
                Rectangle().fill(Color(red: 1, green: 0.42, blue: 0.12)).frame(width: r * 0.41, height: r * 0.026).offset(x: r * 0.675)     // from outside the number to the marks
                    .rotationEffect(Self.angle(kmh))
                    .animation(.linear(duration: 1), value: kmh)        // GPS sends one speed a second; glide between them
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
    }
}

/// Rim, glowing speed ring and, inside it, the night sky with the number or the needle dial.
struct Dial: View {
    let kmh: Double
    let hot: Bool
    var push = 0.0              // −1…1 sideways shove: the inside floats a little within the rim
    var accel = 0.0             // m/s²; speeding up makes the ring glow harder
    @Environment(\.colorScheme) private var scheme
    private let full = 70.0     // km/h at which the ring has gone all the way round

    private static let rim = Color.pick(Color(red: 0.18, green: 0.20, blue: 0.26), .black)
    private static let band = Color.pick(Color(red: 0.12, green: 0.155, blue: 0.21), Color(white: 0.84))
    // Light and shade across the ring, inner edge first: a bright outer lip and a dip in the middle make it look curved.
    private static let curve = Gradient(stops: [
        .init(color: .white.opacity(0.03), location: 0),
        .init(color: .black.opacity(0.14), location: 0.45),
        .init(color: .black.opacity(0), location: 0.8),
        .init(color: .white.opacity(0.05), location: 0.93),
        .init(color: .white.opacity(0.13), location: 1),
    ])
    private static let label = Color.pick(Color(red: 0.56, green: 0.61, blue: 0.75), .black)
    @AppStorage("dialColour") private var look = DialColour.theme
    @AppStorage("dialFace") private var inside = DialFace.sky
    @AppStorage("limit") private var limit = 25.0
    @EnvironmentObject private var ride: Ride
    // Above the set speed. Top of the dial first, bottom second.
    private static let warm = [Color.pick(Color(red: 1, green: 0.18, blue: 0.38), Color(red: 0.85, green: 0, blue: 0.1)), Color.pick(Color(red: 1, green: 0.56, blue: 0.72), Color(red: 0.85, green: 0, blue: 0.1))]

    var body: some View {
        if look == .rainbow, scheme == .dark {
            TimelineView(.animation(minimumInterval: 1.0 / 15)) { face(hue: look.hue(at: $0.date)) }
                .aspectRatio(1, contentMode: .fit)
        } else {
            face(hue: scheme == .light ? DialColour.blue.hue() : look.hue())     // sun mode keeps the blue that reads best
        }
    }

    private func face(hue: Double) -> some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)       // every size below is a share of the dial's width
            let ring = d * 0.07
            let themed = look == .theme && scheme == .dark ? inside.ring : nil
            let normal = themed ?? [Color.pick(Color(hue: hue, saturation: 0.88, brightness: 1), Color(red: 0, green: 0.3, blue: 0.95)),
                          Color.pick(Color(hue: (hue + ([.theme, .blue, .rainbow].contains(look) ? 0.92 : 1.02)).truncatingRemainder(dividingBy: 1), saturation: 0.55, brightness: 1), Color(red: 0, green: 0.22, blue: 0.9))]
            // The pink-red warning wouldn't stand out from a red, pink or rainbow ring, so there it is white.
            let plain = scheme == .dark && ([.red, .pink, .rainbow].contains(look) || themed != nil && inside == .road)
            let colours = hot ? (plain ? [.white, .white] : Self.warm) : normal
            let boost = max(0, min(1, accel / 2.5))             // 0…1, full at 2.5 m/s²
            let sun = scheme == .light                          // plain black on white, no glow and no sky
            ZStack {
                Circle().strokeBorder(Self.rim, lineWidth: d * 0.035)
                    .shadow(color: sun ? .clear : colours[0].opacity(0.3 + 0.4 * boost), radius: d * 0.08)
                ZStack {
                    Circle().fill(Self.band)
                    Circle().trim(from: 0, to: min(kmh / full, 1))
                        .rotation(.degrees(90))             // starts at the bottom; the colours stay upright
                        .stroke(LinearGradient(colors: colours, startPoint: .top, endPoint: .bottom), style: StrokeStyle(lineWidth: ring))
                        .padding(ring / 2)
                        .shadow(color: sun ? .clear : colours[1].opacity(0.45 + 0.5 * boost), radius: ring * (0.3 + 0.6 * boost))
                        .animation(.linear(duration: 1), value: kmh)        // GPS sends one speed a second; glide between them
                    if inside == .endurance {
                        if !sun { Circle().fill(RadialGradient(gradient: Self.curve, center: .center, startRadius: d * 0.453 - ring, endRadius: d * 0.453)) }
                        Endurance(kmh: kmh, top: ride.topKmh, redFrom: limit, sun: sun).padding(ring)
                    } else if sun {
                        Circle().fill(.white).padding(ring)
                    } else {
                        Circle().fill(RadialGradient(gradient: Self.curve, center: .center, startRadius: d * 0.453 - ring, endRadius: d * 0.453))
                        if let picture = inside.picture {
                            MovingFace(picture: picture, kmh: kmh, push: push).clipShape(Circle()).padding(ring)
                        } else if inside == .bars {
                            LightBars(kmh: kmh).padding(ring)
                        } else {
                            Stars(kmh: kmh, accel: accel, hue: hue).padding(ring)
                        }
                        if inside != .sky {     // the picture sinks into shade at the rim
                            Circle().fill(RadialGradient(colors: [.clear, .black.opacity(0.55)], center: .center, startRadius: d * 0.383 * 0.86, endRadius: d * 0.383)).padding(ring)
                        }
                    }
                    if inside != .endurance {
                        let plain = sun || inside == .sky                               // no picture behind the number
                        let big = d * (plain ? 0.29 : inside == .hole ? 0.155 : 0.245)   // in the black hole it has to fit the dark middle
                        let lift = !plain && inside == .road ? -d * 0.035 : 0           // on the road it stands in the sun
                        let weight: Font.Weight = sun ? .bold : plain ? .medium : .semibold
                        Text("km / h")
                            .font(.system(size: d * (sun ? 0.065 : inside == .hole ? 0.036 : 0.05), weight: sun ? .bold : .regular))
                            .foregroundStyle(plain ? Self.label : Color.white.opacity(0.8))
                            .offset(y: lift - big * 0.76)
                        Text(String(format: "%.1f", kmh))
                            .font(.system(size: big, weight: weight))
                            .lineLimit(1).minimumScaleFactor(0.5)
                            .foregroundStyle(sun ? Color.black : .white)
                            .shadow(color: plain ? .clear : .black.opacity(0.55), radius: d * 0.03)
                            .frame(width: d * 0.68)
                            .offset(y: lift)
                    }
                }
                .padding(d * 0.047)         // a hair more than the rim, which leaves the thin dark line between them
                .offset(x: push * d * 0.03)
                .animation(.easeOut(duration: 0.6), value: boost)
            }
            .frame(width: d, height: d)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: "%.0f kilometres per hour", kmh))
    }
}

/// The night sky behind the number. The stars drift outwards with the speed and stretch into streaks while speeding up.
/// The middle is a soft ring of haze with the stars out of focus; towards the edge they get sharp and crowded.
/// Stands still at a standstill.
struct Stars: View {
    let kmh: Double
    let accel: Double
    let hue: Double
    @State private var flow = Flow()

    final class Flow { var travel = 0.0, streak = 0.0, last: Date? }

    // Always the same sky: a fixed recipe for "random" numbers instead of real chance.
    private static let field: [(angle: Double, depth: Double, size: Double, shine: Double)] = {
        var seed: UInt64 = 42
        func roll() -> Double {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Double(seed >> 11) / 9007199254740992
        }
        return (0..<260).map { _ in (roll() * 2 * .pi, roll(), 0.5 + roll(), 0.35 + 0.65 * roll()) }
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: kmh == 0)) { tick in
            Canvas { context, size in
                let step = min(0.1, flow.last.map { tick.date.timeIntervalSince($0) } ?? 0)
                flow.last = tick.date
                flow.travel += step * kmh / 400                 // at 40 km/h a star takes about 10 s from the middle to the edge
                flow.streak += (max(0, min(1, accel / 2.5)) - flow.streak) * min(1, step * 4)

                let r = min(size.width, size.height) / 2
                let mid = CGPoint(x: size.width / 2, y: size.height / 2)
                let sky = Gradient(stops: [
                    .init(color: Color(hue: hue, saturation: 0.82, brightness: 0.28), location: 0),
                    .init(color: Color(hue: hue, saturation: 0.77, brightness: 0.56), location: 0.6),
                    .init(color: Color(hue: hue, saturation: 0.82, brightness: 0.22), location: 1),
                ])
                context.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)), with: .radialGradient(sky, center: mid, startRadius: 0, endRadius: r))

                // The ring of haze in the middle: a wide, heavily blurred band of light around a darker core.
                context.drawLayer { haze in
                    haze.addFilter(.blur(radius: r * 0.13))
                    haze.stroke(Path(ellipseIn: CGRect(x: mid.x - r * 0.4, y: mid.y - r * 0.4, width: r * 0.8, height: r * 0.8)),
                                with: .color(Color(hue: hue, saturation: 0.64, brightness: 1).opacity(0.34)), lineWidth: r * 0.26)
                }

                func draw(_ layer: inout GraphicsContext, soft: Bool) {
                    for star in Self.field {
                        let depth = (star.depth + flow.travel).truncatingRemainder(dividingBy: 1)   // 0 = far off in the middle, 1 = at the edge
                        let away = pow(depth, 0.45)                 // crowds the stars towards the edge
                        guard (away < 0.55) == soft else { continue }
                        let dot = r * 0.006 * star.size * (0.5 + away) * (soft ? 1.6 : 1)
                        let fade = min(1, depth * 12) * min(1, (1 - depth) * 15)    // appears in the middle, slips away at the edge
                        let colour = Color(hue: hue, saturation: 0.25, brightness: 1).opacity(star.shine * fade * (soft ? 0.55 : 1))
                        let x = cos(star.angle), y = sin(star.angle)
                        let head = CGPoint(x: mid.x + x * away * r, y: mid.y + y * away * r)
                        if flow.streak > 0.03 {
                            let tail = away * r * (1 - 0.16 * flow.streak)
                            var line = Path()
                            line.move(to: CGPoint(x: mid.x + x * tail, y: mid.y + y * tail))
                            line.addLine(to: head)
                            layer.stroke(line, with: .color(colour), style: StrokeStyle(lineWidth: dot * 1.6, lineCap: .round))
                        } else {
                            layer.fill(Path(ellipseIn: CGRect(x: head.x - dot, y: head.y - dot, width: dot * 2, height: dot * 2)), with: .color(colour))
                        }
                    }
                }
                context.drawLayer { blurred in
                    blurred.addFilter(.blur(radius: r * 0.02))
                    draw(&blurred, soft: true)
                }
                draw(&context, soft: false)
            }
        }
        .clipShape(Circle())
    }
}

struct Stat: View {
    let title: String
    let value: String

    init(_ title: String, _ value: String) { self.title = title; self.value = value }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(Color.soft)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10).padding(.horizontal, 14)
        .background(Color.card, in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

// MARK: Page 2

struct MorePage: View {
    @EnvironmentObject var ride: Ride
    @EnvironmentObject var store: PlaceStore
    @AppStorage("limit") private var limit = 25.0
    @AppStorage("flipSlide") private var flip = false
    @AppStorage("voice") private var voice = true
    @AppStorage("dialColour") private var look = DialColour.theme
    @AppStorage("dialFace") private var inside = DialFace.sky
    @AppStorage("myName") private var myName = ""
    @AppStorage("sun") private var sun = false
    @Binding var note: String
    @State private var importing = false
    @State private var showPlaces = false

    var body: some View {
        ScrollView {
            VStack(spacing: 10) {
                HStack(spacing: 10) {
                    Stat("Compass", compassText)
                    Stat("Altitude", ride.location.map { String(format: "%.0f m", $0.altitude) } ?? "…")
                }
                TimelineView(.periodic(from: .now, by: 1)) { tick in
                    HStack(spacing: 10) {
                        Stat("Clock", tick.date.formatted(date: .omitted, time: .shortened))
                        Stat("Battery", UIDevice.current.batteryLevel < 0 ? "…" : "\(Int((UIDevice.current.batteryLevel * 100).rounded())) %")
                    }
                }
                HStack(spacing: 10) {
                    LeanTile()
                    Stat("0–25 km/h", ride.sprint.running ? "timing…" : ride.sprint.result.map { String(format: "%.1f s", $0) } ?? "stop, then go")
                }

                VStack(spacing: 14) {
                    Stepper("Colour change above \(Int(limit)) km/h", value: $limit, in: 5...100, step: 5)
                    Toggle("Flip the slide direction", isOn: $flip)
                    Toggle("Voice directions", isOn: $voice)
                    Toggle("Sun mode", isOn: $sun)
                    HStack(spacing: 4) {
                        Text("Colour").lineLimit(1).minimumScaleFactor(0.8)
                        Spacer(minLength: 0)
                        ForEach(DialColour.allCases, id: \.self) { colour in
                            Button { look = colour } label: {
                                let plain = [Color(hue: colour.hue(), saturation: 0.8, brightness: 1)]
                                let colours = colour == .rainbow ? stride(from: 0.0, through: 1, by: 0.125).map { Color(hue: $0, saturation: 0.8, brightness: 1) }
                                    : colour == .theme ? inside.ring.map { $0 + [$0[0]] } ?? plain : plain
                                Circle()
                                    .fill(AngularGradient(colors: colours, center: .center))
                                    .frame(width: 25, height: 25)
                                    .overlay { if colour == .theme { Image(systemName: "sparkles").font(.system(size: 11, weight: .bold)).foregroundStyle(.white) } }     // tells it apart from the plain blue
                                    .padding(4.5)
                                    .overlay(Circle().strokeBorder(Color.primary, lineWidth: look == colour ? 2.5 : 0))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(colour == .theme ? "matches the dial" : colour.rawValue)
                            .accessibilityAddTraits(look == colour ? .isSelected : [])
                        }
                    }
                    HStack {
                        Text("Dial")
                        Spacer()
                        Picker("Dial", selection: $inside) { ForEach(DialFace.allCases, id: \.self) { Text($0.name) } }
                            .pickerStyle(.menu)
                    }
                    HStack {
                        Text("Your name for sharing")
                        TextField("optional", text: $myName).multilineTextAlignment(.trailing).submitLabel(.done).textContentType(.givenName)
                    }
                    Button("Reset trip", role: .destructive) { ride.resetTrip() }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14)
                .background(Color.card, in: RoundedRectangle(cornerRadius: 16))

                VStack(alignment: .leading, spacing: 14) {
                    Button("Starred places (\(store.places.count))") { showPlaces = true }
                    Text("All your stars at once:").font(.footnote).foregroundStyle(Color.soft)
                    // "local_actions" is Google's own name for "Maps (your places)"; the link opens Takeout with only that ticked.
                    Link("1. Open Google Takeout", destination: URL(string: "https://takeout.google.com/settings/takeout/custom/local_actions")!)
                    Text("Only “Maps (your places)” should be ticked. Create the export, download the zip and unzip it in the Files app.")
                        .font(.footnote).foregroundStyle(Color.soft)
                    Button("2. Import Saved Places.json") { importing = true }
                    Text("One new place later: in Google Maps tap Share, then Copy link, and open this app.")
                        .font(.footnote).foregroundStyle(Color.soft)
                    if !note.isEmpty { Text(note).font(.footnote) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.card, in: RoundedRectangle(cornerRadius: 16))

                Link("Weather data by Open-Meteo.com", destination: URL(string: "https://open-meteo.com/")!).font(.caption2)
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 44)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { importTakeout($0) }
        .sheet(isPresented: $showPlaces) { PlacesList().environmentObject(store) }
    }

    private var compassText: String {
        guard let heading = ride.heading else { return "…" }
        let names = ["N", "NE", "E", "SE", "S", "SW", "W", "NW"]
        return "\(names[Int((heading + 22.5) / 45) % 8]) \(Int(heading))°"
    }

    private func importTakeout(_ result: Result<URL, Error>) {
        guard let url = try? result.get() else { return }
        let allowed = url.startAccessingSecurityScopedResource()
        defer { if allowed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), let found = try? parseTakeout(data) else {
            note = "That isn't the Saved Places file from Google Takeout."; return
        }
        let first = store.add(found.places)
        note = "Added \(first) places."
        guard !found.links.isEmpty else { return }
        // Google exported these without a position, so each one is looked up through its link.
        Task { @MainActor in
            var added = first, missing = 0
            for (i, link) in found.links.enumerated() {
                note = "Added \(added) places. Looking up \(i + 1) of \(found.links.count) more…"
                if let place = await resolveMapsLink(link.url, name: link.name) { added += store.add([place]) } else { missing += 1 }
            }
            note = "Added \(added) places." + (missing > 0 ? " \(missing) had no position and were left out." : "")
        }
    }
}

struct LeanTile: View {
    @EnvironmentObject var motion: Motion

    var body: some View {
        Button { motion.zeroLean() } label: {
            let degrees = Int(motion.lean.rounded())
            Stat("Lean · tap to zero", degrees == 0 ? "0°" : "\(abs(degrees))° " + (degrees > 0 ? "right" : "left"))
        }
        .buttonStyle(.plain)
    }
}

struct PlacesList: View {
    @EnvironmentObject var store: PlaceStore

    var body: some View {
        NavigationStack {
            List {
                ForEach(store.places) { place in Text(place.name) }
                    .onDelete { store.places.remove(atOffsets: $0) }
            }
            .overlay { if store.places.isEmpty { Text("No starred places yet").foregroundStyle(Color.soft) } }
            .navigationTitle("Starred places")
            .toolbar { EditButton() }
        }
    }
}
