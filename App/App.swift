// The screens: speedometer page with PANIC, second page with the extra gauges, settings and starred places.
import SwiftUI
import UniformTypeIdentifiers

@main
struct GetawayApp: App {
    @StateObject private var ride = Ride()
    @StateObject private var motion = Motion()
    @StateObject private var store = PlaceStore()

    var body: some Scene {
        WindowGroup {
            Root()
                .environmentObject(ride)
                .environmentObject(motion)
                .environmentObject(store)
                .preferredColorScheme(.dark)
        }
    }
}

/// The starred places, kept in a file inside the app.
final class PlaceStore: ObservableObject {
    @Published var places: [Place] = [] {
        didSet { try? JSONEncoder().encode(places).write(to: file, options: .atomic) }
    }
    private let file = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("places.json")

    init() {
        if let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode([Place].self, from: data) { places = saved }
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

struct Root: View {
    @EnvironmentObject var ride: Ride
    @EnvironmentObject var motion: Motion
    @EnvironmentObject var store: PlaceStore
    @Environment(\.scenePhase) private var phase
    @AppStorage("page") private var page = 0
    @AppStorage("clipSeen") private var clipSeen = -1      // the clipboard content that was already offered
    @State private var panic = false
    @State private var linkOffer = false
    @State private var note = ""

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            TabView(selection: $page) {
                MainPage(note: note, panic: { firePanic() }).tag(0)
                MorePage(note: $note).tag(1)
            }
            .tabViewStyle(.page)
            if panic { PanicLights().transition(.opacity).zIndex(1) }
        }
        .safeAreaInset(edge: .top) { if linkOffer { offerBar } }
        .onAppear { wake() }
        .onChange(of: phase) { now in if now == .active { wake() } }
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
        .background(Color(white: 0.16), in: RoundedRectangle(cornerRadius: 16))
        .padding(.horizontal)
    }

    private func wake() {
        UIApplication.shared.isIdleTimerDisabled = true     // the screen stays on while the app is open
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
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            withAnimation(.easeIn(duration: 0.3)) { panic = false }
            openRoute(to: target)
        }
    }

    private func openRoute(to place: Place) {
        let spot = String(format: "%.6f,%.6f", place.lat, place.lng)
        let app = URL(string: "comgooglemaps://?daddr=\(spot)&directionsmode=bicycling")!
        let web = URL(string: "https://www.google.com/maps/dir/?api=1&destination=\(spot)&travelmode=bicycling")!
        UIApplication.shared.open(app) { opened in
            if !opened { UIApplication.shared.open(web) }       // Google Maps app missing: same route in the browser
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
    let note: String
    let panic: () -> Void

    var body: some View {
        let hit = ride.location.flatMap { nearest(store.places, lat: $0.coordinate.latitude, lng: $0.coordinate.longitude) }
        let waiting = store.places.isEmpty ? "–" : "…"      // no stars yet, or no GPS position yet
        VStack(spacing: 10) {
            SlidingDial(kmh: ride.kmh, hot: ride.kmh > limit, badge: hit.map { String(format: "%.0f", $0.metres) } ?? waiting)
            HStack(spacing: 10) {
                Stat("Trip", String(format: "%.2f km", ride.distance / 1000))
                Stat("Ride time", span(ride.rideTime))
            }
            HStack(spacing: 10) {
                Stat("Top", String(format: "%.1f km/h", ride.topKmh))
                Stat("Average", String(format: "%.1f km/h", ride.rideTime > 0 ? ride.distance / ride.rideTime * 3.6 : 0))
            }
            Stat("Nearest star", hit?.place.name ?? (store.places.isEmpty ? "none yet" : "…"))
            Text(ride.denied ? "Location is switched off for this app. Turn it on in Settings." : note)
                .font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                .frame(maxWidth: .infinity, minHeight: 18)
            Button(action: panic) {
                Text("PANIC")
                    .font(.system(size: 40, weight: .heavy, design: .rounded))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 104)
                    .background(Color.red, in: RoundedRectangle(cornerRadius: 28))
            }
            .accessibilityHint("Opens the route to the nearest starred place")
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 44)       // room for the page dots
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
    let badge: String

    var body: some View {
        // Sideways force in g = speed × turning rate ÷ gravity. The dial goes to the outside of the corner,
        // like the rider's body; 0.4 g is the full slide.
        let g = kmh / 3.6 * motion.turn / 9.81
        let push = max(-1, min(1, -g / 0.4)) * (flip ? -1 : 1)
        Dial(kmh: kmh, hot: hot, push: push, badge: badge)
            .padding(.horizontal, 40)
            .offset(x: push * 40)
    }
}

/// Rim, speed ring, night-sky disc with the number, and a small badge with the metres to the nearest starred place.
struct Dial: View {
    let kmh: Double
    let hot: Bool
    var push = 0.0              // −1…1 sideways shove: the inside floats a little within the rim
    var badge = "…"
    private let full = 70.0             // km/h at which the ring is full
    private let sweep = 308.0 / 360     // the ring starts and ends at the badge

    private static let rim = Color(red: 0.15, green: 0.19, blue: 0.28)
    private static let track = Color(red: 0.10, green: 0.13, blue: 0.20)
    private static let label = Color(red: 0.56, green: 0.61, blue: 0.75)
    private static let badgeRim = Color(red: 0.25, green: 0.32, blue: 0.43)
    private static let badgeFill = Color(red: 0.04, green: 0.05, blue: 0.09)
    private static let cool = [Color(red: 0.16, green: 0.45, blue: 0.98), Color(red: 0.49, green: 0.89, blue: 1)]
    private static let warm = [Color.red, Color.orange]

    var body: some View {
        GeometryReader { geo in
            let d = min(geo.size.width, geo.size.height)       // every size below is a share of the dial's width
            let ring = d * 0.07
            ZStack {
                Circle().fill(Self.rim)
                    .shadow(color: Color(red: 0.1, green: 0.3, blue: 0.9).opacity(0.3), radius: d * 0.08)
                ZStack {
                    Circle().fill(Self.track)
                    Circle().trim(from: 0, to: sweep * min(kmh / full, 1))
                        .rotation(.degrees(65))             // start at about 5 o'clock, next to the badge; the colours stay upright
                        .stroke(LinearGradient(colors: hot ? Self.warm : Self.cool, startPoint: .top, endPoint: .bottom),
                                style: StrokeStyle(lineWidth: ring))
                        .padding(ring / 2)
                        .animation(.linear(duration: 1), value: kmh)        // GPS sends one speed a second; glide between them
                    Stars().padding(ring)
                    Text("km / h")
                        .font(.system(size: d * 0.05))
                        .foregroundStyle(Self.label)
                        .offset(y: -d * 0.22)
                    Text(String(format: "%.1f", kmh))
                        .font(.system(size: d * 0.29, weight: .medium))
                        .lineLimit(1).minimumScaleFactor(0.5)
                        .foregroundStyle(hot ? Color.orange : Color.white)
                        .frame(width: d * 0.66)
                }
                .padding(d * 0.045)
                .offset(x: push * d * 0.03)

                VStack(spacing: 0) {
                    Text(badge).font(.system(size: d * 0.075, weight: .medium)).lineLimit(1).minimumScaleFactor(0.5)
                    Text("m").font(.system(size: d * 0.036, weight: .medium))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, d * 0.02)
                .frame(width: d * 0.24, height: d * 0.24)
                .background(Circle().fill(Self.badgeFill))
                .padding(d * 0.035)
                .background(Circle().fill(Self.badgeRim))
                .offset(x: d * 0.29, y: d * 0.27)
            }
            .frame(width: d, height: d)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .aspectRatio(1, contentMode: .fit)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(String(format: "%.0f kilometres per hour, nearest starred place %@ metres", kmh, badge))
    }
}

/// The night-sky disc behind the number. Always the same stars, drawn once.
struct Stars: View {
    var body: some View {
        Canvas { context, size in
            let r = min(size.width, size.height) / 2
            let sky = Gradient(colors: [Color(red: 0.13, green: 0.21, blue: 0.54), Color(red: 0.04, green: 0.07, blue: 0.20)])
            context.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)),
                         with: .radialGradient(sky, center: CGPoint(x: size.width / 2, y: size.height * 0.4), startRadius: 0, endRadius: r * 1.15))
            var seed: UInt64 = 42
            func roll() -> Double {         // fixed recipe for "random" numbers, so the sky is the same every time
                seed = seed &* 6364136223846793005 &+ 1442695040888963407
                return Double(seed >> 11) / 9007199254740992
            }
            for _ in 0..<320 {
                let angle = roll() * 2 * .pi
                let away = pow(roll(), 0.4) * r * 0.97          // more stars towards the edge
                let dot = r * (0.003 + 0.013 * pow(roll(), 3))  // mostly tiny, a few bigger
                let spot = CGRect(x: size.width / 2 + cos(angle) * away - dot, y: size.height / 2 + sin(angle) * away - dot,
                                  width: dot * 2, height: dot * 2)
                context.fill(Path(ellipseIn: spot), with: .color(Color(red: 0.72, green: 0.86, blue: 1).opacity(0.25 + 0.7 * roll())))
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
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title3.weight(.semibold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 10).padding(.horizontal, 14)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityElement(children: .combine)
    }
}

// MARK: Page 2

struct MorePage: View {
    @EnvironmentObject var ride: Ride
    @EnvironmentObject var store: PlaceStore
    @AppStorage("limit") private var limit = 25.0
    @AppStorage("flipSlide") private var flip = false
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
                    Button("Reset trip", role: .destructive) { ride.resetTrip() }
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(14)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))

                VStack(alignment: .leading, spacing: 14) {
                    Button("Starred places (\(store.places.count))") { showPlaces = true }
                    Button("Import Saved Places from Google Takeout") { importing = true }
                    Text("New place later: in Google Maps tap Share, then Copy link, and open this app.")
                        .font(.footnote).foregroundStyle(.secondary)
                    if !note.isEmpty { Text(note).font(.footnote) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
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
            .overlay { if store.places.isEmpty { Text("No starred places yet").foregroundStyle(.secondary) } }
            .navigationTitle("Starred places")
            .toolbar { EditButton() }
        }
    }
}
