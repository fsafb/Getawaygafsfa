// The Map and Stars tabs, and the pieces the Ride tab shares with them.
import MapKit
import SwiftUI
import UniformTypeIdentifiers

/// The colour for arrows, links and highlights: it follows the picked dial. Root sets it.
private struct AccentKey: EnvironmentKey { static let defaultValue = Color.blue }
extension EnvironmentValues {
    var accent: Color {
        get { self[AccentKey.self] }
        set { self[AccentKey.self] = newValue }
    }
}

/// Trip and ride times as 0:03:12.
func rideClock(_ seconds: Double) -> String {
    let s = Int(seconds)
    return String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
}

struct PanicButton: View {
    let height: CGFloat
    var size: CGFloat = 40
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text("PANIC")
                .font(.system(size: size, weight: .black))
                .foregroundStyle(Color(red: 1, green: 0.27, blue: 0.23))
                .frame(maxWidth: .infinity, minHeight: height)
                .background { Carbon().clipShape(RoundedRectangle(cornerRadius: 16)) }      // the stat cards' corners
        }
        .accessibilityHint("Opens the route to the nearest starred place")
    }
}

/// Dark carbon weave: slanted bands of two near-black greys, 4 points each.
struct Carbon: View {
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(red: 0.106, green: 0.106, blue: 0.122)))
            var bands = Path()
            var x = -size.height
            while x < size.width {
                bands.move(to: CGPoint(x: x, y: 0))
                bands.addLine(to: CGPoint(x: x + size.height, y: size.height))
                x += 8 * 2.0.squareRoot()       // slanted by 45°, so 8 points across the bands is this much along the edge
            }
            context.stroke(bands, with: .color(Color(red: 0.137, green: 0.137, blue: 0.157)), lineWidth: 4)
        }
    }
}

/// Arrow towards a place, as seen from the way the screen's top points.
struct TowardsArrow: View {
    @EnvironmentObject var ride: Ride
    @Environment(\.accent) private var accent
    let place: Place

    var body: some View {
        if let here = ride.location?.coordinate, let facing = ride.facing {
            Image(systemName: "location.north.fill")
                .font(.title3)
                .foregroundStyle(accent)
                .rotationEffect(.degrees(bearing(here.latitude, here.longitude, place.lat, place.lng) - facing))
                .accessibilityHidden(true)
        }
    }
}

/// "Nearest star: 1953 m · name" with the arrow towards it, and the button that sends a friend where you are.
struct NearestRow: View {
    @EnvironmentObject var ride: Ride
    @EnvironmentObject var store: PlaceStore
    @AppStorage("myName") private var myName = ""

    var body: some View {
        let hit = ride.location.flatMap { nearest(store.places, lat: $0.coordinate.latitude, lng: $0.coordinate.longitude) }
        HStack(spacing: 8) {
            if let hit { TowardsArrow(place: hit.place) }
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
    }
}

/// The bar at the bottom, drawn by the app itself, so it is the same floating glass pill on every iOS version.
struct TabPill: View {
    @Binding var page: Int
    @Environment(\.accent) private var accent
    @Environment(\.verticalSizeClass) private var height
    private static let tabs = [("Ride", "speedometer"), ("Map", "map.fill"), ("Stars", "star.fill"), ("More", "slider.horizontal.3")]

    var body: some View {
        let wide = height == .compact       // phone mounted sideways: no room for the words
        HStack(spacing: 0) {
            ForEach(Self.tabs.indices, id: \.self) { index in
                Button { page = index } label: {
                    VStack(spacing: 3) {
                        Image(systemName: Self.tabs[index].1).font(.system(size: 21, weight: .semibold)).frame(height: 24)
                        if !wide { Text(Self.tabs[index].0).font(.caption2.weight(.semibold)) }
                    }
                    .foregroundStyle(page == index ? accent : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: wide ? 38 : 54)
                    .background(Color.primary.opacity(page == index ? 0.13 : 0), in: Capsule())
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Self.tabs[index].0)
                .accessibilityAddTraits(page == index ? .isSelected : [])
            }
        }
        .padding(4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
        .frame(maxWidth: 430)
        .padding(.horizontal, 22).padding(.top, 4).padding(.bottom, wide ? 0 : 2)
    }
}

// MARK: Map tab

/// How the Map tab is laid out, picked on the More tab.
enum MapLayout: String, CaseIterable {
    case card, dial, number

    var name: String {
        switch self {
        case .card: return "Map card"
        case .dial: return "Map + dial"
        case .number: return "Map + number"
        }
    }
}

/// A thumbnail of one map layout: grey is map, the ring is the dial, the pill the speed as a number, red is PANIC.
struct MapSketch: View {
    let kind: MapLayout

    var body: some View {
        let map = Color(red: 0.22, green: 0.25, blue: 0.35)
        let ring = Circle().strokeBorder(Color(red: 0.3, green: 0.64, blue: 1), lineWidth: 3).background(Circle().fill(Color(red: 0.04, green: 0.08, blue: 0.25)))
        ZStack {
            RoundedRectangle(cornerRadius: 12).fill(kind == .card ? Color.black : map)
            VStack(spacing: 5) {
                switch kind {
                case .card:
                    ring.frame(width: 36, height: 36)
                    RoundedRectangle(cornerRadius: 5).fill(map)
                case .dial:
                    ring.frame(width: 22, height: 22).frame(maxWidth: .infinity, alignment: .leading)
                    Spacer(minLength: 0)
                case .number:
                    Capsule().fill(.white).frame(width: 30, height: 10)
                    Spacer(minLength: 0)
                }
                RoundedRectangle(cornerRadius: 5).fill(Color.red).frame(height: 14)
            }
            .padding(6)
        }
        .accessibilityHidden(true)
    }
}

/// The ride with a map: your stars on it, the speed, PANIC. Standing still the map lies flat and can be moved and held
/// to star a place; once you ride it leans back and follows you.
struct MapPage: View {
    @EnvironmentObject var ride: Ride
    @EnvironmentObject var store: PlaceStore
    @AppStorage("mapLayout") private var layout = MapLayout.dial
    @AppStorage("limit") private var limit = 25.0
    @Environment(\.verticalSizeClass) private var height
    @Environment(\.colorScheme) private var scheme
    @Binding var note: String
    let panic: () -> Void
    @State private var lean = Lean()
    @State private var following = true
    @State private var draft: Draft?
    @State private var name = ""
    private var wide: Bool { height == .compact }       // phone mounted sideways
    private static let gold = Color(red: 1, green: 0.8, blue: 0.2)

    /// A place that is about to be starred, while its name is typed.
    struct Draft: Identifiable {
        let id = UUID()
        let spot: CLLocationCoordinate2D
    }

    var body: some View {
        Group {
            if layout != .card { full } else if wide { cardWide } else { card }
        }
        .onChange(of: lean.leaned) { if $0 { following = true } }
        .sheet(item: $draft) { newStar($0) }
        .task {
            // "demoStar" is only set by the automatic simulator pictures: the flat map with the sheet for a new star.
            let demo = UserDefaults.standard.bool(forKey: "demoStar")
            var seconds = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                seconds += 1
                if !demo { lean.feed(kmh: ride.kmh, at: Date().timeIntervalSince1970) }
                if demo, seconds == 6, let here = ride.lastKnown?.coordinate {
                    draft = Draft(spot: CLLocationCoordinate2D(latitude: here.latitude + 0.0012, longitude: here.longitude + 0.001))
                }
            }
        }
    }

    // MARK: Layouts

    private var full: some View {
        ZStack {
            map.ignoresSafeArea(edges: .top)
            VStack(spacing: 0) {
                HStack(alignment: .top) {
                    if layout == .dial {
                        Dial(kmh: ride.kmh, hot: ride.kmh > limit, accel: ride.accel)
                            .frame(width: wide ? 120 : 150, height: wide ? 120 : 150)
                            .padding(5)
                            .background(Color.page.opacity(0.82), in: Circle())
                    }
                    Spacer(minLength: 0)
                    buttons
                }
                .overlay(alignment: .top) {
                    if layout == .number {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(String(format: "%.1f", ride.kmh)).font(.system(size: 40, weight: .bold)).monospacedDigit()
                            Text("km/h").font(.subheadline.weight(.semibold)).foregroundStyle(Color.soft)
                        }
                        .foregroundStyle(ride.kmh > limit ? Color.red : Color.primary)
                        .padding(.horizontal, 22).padding(.vertical, 6)
                        .background(Color.page.opacity(0.86), in: Capsule())
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.horizontal, 14).padding(.top, 8)
                Spacer(minLength: 0)
                VStack(spacing: 8) {
                    if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(Color.soft).lineLimit(2) }
                    PanicButton(height: wide ? 56 : 78, size: 32, action: panic)
                    NearestRow()
                }
                .padding(.horizontal, 16).padding(.top, 46).padding(.bottom, 8)
                .background(LinearGradient(colors: [.page.opacity(0), .page.opacity(0.88)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.4)))
            }
        }
    }

    private var card: some View {
        VStack(spacing: 10) {
            SlidingDial(kmh: ride.kmh, hot: ride.kmh > limit, accel: ride.accel)
            slim
            mapCard.frame(height: 210)
            if !note.isEmpty { Text(note).font(.footnote).foregroundStyle(Color.soft).lineLimit(2) }
            PanicButton(height: 92, size: 36, action: panic)
            NearestRow()
        }
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private var cardWide: some View {
        HStack(spacing: 16) {
            VStack(spacing: 6) { SlidingDial(kmh: ride.kmh, hot: ride.kmh > limit, accel: ride.accel); slim }
            VStack(spacing: 8) { mapCard; PanicButton(height: 60, size: 32, action: panic); NearestRow() }
        }
        .padding(.top, 8).padding(.bottom, 4)
    }

    private var mapCard: some View {
        map.overlay(alignment: .topTrailing) { buttons.padding(10) }
            .clipShape(RoundedRectangle(cornerRadius: 22))
            .zIndex(-1)     // the map is far bigger than its card; underneath, it can't take the touches meant for its neighbours
    }

    private var slim: some View {
        HStack {
            ForEach([("Trip", String(format: "%.2f km", ride.distance / 1000)), ("Time", rideClock(ride.rideTime)),
                     ("Top", String(format: "%.1f", ride.topKmh)), ("Avg", String(format: "%.1f", ride.rideTime > 0 ? ride.distance / ride.rideTime * 3.6 : 0))], id: \.0) { stat in
                VStack(spacing: 1) {
                    Text(stat.0).font(.caption).foregroundStyle(Color.soft)
                    Text(stat.1).font(.subheadline.weight(.bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .combine)
            }
        }
    }

    private var buttons: some View {
        VStack(spacing: 10) {
            roundKey("star.fill", "Star where I am", Self.gold) {
                if let here = ride.lastKnown?.coordinate { draft = Draft(spot: here) } else { note = "No GPS position yet. Try again in a moment." }
            }
            if !following && !lean.leaned { roundKey("location.fill", "Back to where I am", .primary) { following = true } }
        }
    }

    private func roundKey(_ symbol: String, _ label: String, _ colour: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.title3.weight(.semibold)).foregroundStyle(colour)
                .frame(width: 46, height: 46)
                .background(Color.page.opacity(0.9), in: Circle())
        }
        .accessibilityLabel(label)
    }

    // MARK: The map

    private var map: some View {
        GeometryReader { geo in
            // As in the navigation: Apple's own tilted map puts up 3D buildings, so this is the flat map, leaned back here
            // once you ride. Leaned back it has to reach far beyond the screen; drawn at two thirds and enlarged, that
            // saves the battery.
            let size = wide ? CGSize(width: 700, height: 900) : CGSize(width: 520, height: 1450)
            ZStack {
                StarMap(places: store.places, here: ride.location?.coordinate, heading: ride.facing ?? 0, riding: lean.leaned,
                        pending: draft?.spot, sun: scheme == .light, following: $following) { draft = Draft(spot: $0) }
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(1.5)
                    .rotation3DEffect(.degrees(lean.leaned ? 45 : 0), axis: (x: 1, y: 0, z: 0), perspective: max(size.width, size.height) / 1000)
                if lean.leaned { RiderMark().transition(.opacity) }
            }
            .position(x: geo.size.width / 2, y: geo.size.height * (lean.leaned ? 0.62 : 0.46))
            // The far end fades out while it is leaned back.
            LinearGradient(colors: [.page, .page.opacity(0)], startPoint: .top, endPoint: UnitPoint(x: 0.5, y: 0.3))
                .opacity(lean.leaned ? 1 : 0)
                .allowsHitTesting(false)
        }
        .animation(.easeInOut(duration: 0.8), value: lean.leaned)
        .clipped()
    }

    // MARK: A new star

    private func newStar(_ draft: Draft) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("New star").font(.title3.weight(.bold))
            TextField("Name (optional)", text: $name).textFieldStyle(.roundedBorder).submitLabel(.done)
            HStack(spacing: 10) {
                Button { self.draft = nil } label: { Text("Cancel").frame(maxWidth: .infinity, minHeight: 32) }
                    .buttonStyle(.bordered)
                Button { save(draft) } label: { Label("Star it", systemImage: "star.fill").fontWeight(.bold).foregroundStyle(.black).frame(maxWidth: .infinity, minHeight: 32) }
                    .buttonStyle(.borderedProminent).tint(Self.gold)
            }
        }
        .padding(20)
        .presentationDetents([.height(210)])
    }

    private func save(_ draft: Draft) {
        let typed = name.trimmingCharacters(in: .whitespaces)
        let added = store.add([Place(name: typed.isEmpty ? "Star \(store.places.count + 1)" : typed, lat: draft.spot.latitude, lng: draft.spot.longitude)])
        note = added == 0 ? "That place is already starred." : ""
        name = ""
        self.draft = nil
    }
}

/// Apple's map for the Map tab, with your stars on it. Standing still it lies flat, north up, shows you as the blue dot
/// and can be moved, zoomed and held to star a place. Riding, it follows you, turned the way you go.
struct StarMap: UIViewRepresentable {
    let places: [Place]
    let here: CLLocationCoordinate2D?
    let heading: Double
    let riding: Bool
    let pending: CLLocationCoordinate2D?
    let sun: Bool
    @Binding var following: Bool
    let hold: (CLLocationCoordinate2D) -> Void

    final class Star: MKPointAnnotation {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = EdgeToEdgeMap()
        map.insetsLayoutMarginsFromSafeArea = false
        map.layoutMargins = .zero
        let look = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
        look.pointOfInterestFilter = .excludingAll
        map.preferredConfiguration = look
        map.showsCompass = false
        map.isRotateEnabled = false
        map.isPitchEnabled = false
        map.delegate = context.coordinator
        map.addGestureRecognizer(UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.held(_:))))
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        let me = context.coordinator
        me.parent = self
        map.overrideUserInterfaceStyle = sun ? .light : .dark
        // Riding, it only follows: a stray touch on a handlebar must not move it, and MapPage draws the rider's arrow itself.
        map.isScrollEnabled = !riding
        map.isZoomEnabled = !riding
        map.showsUserLocation = !riding
        if me.shown != places {
            me.shown = places
            map.removeAnnotations(map.annotations.filter { $0 is Star })
            map.addAnnotations(places.map { place in
                let star = Star()
                star.coordinate = CLLocationCoordinate2D(latitude: place.lat, longitude: place.lng)
                star.title = place.name
                return star
            })
        }
        if me.pin?.coordinate.latitude != pending?.latitude || me.pin?.coordinate.longitude != pending?.longitude {
            if let old = me.pin { map.removeAnnotation(old) }
            me.pin = nil
            if let pending {
                let pin = MKPointAnnotation()
                pin.coordinate = pending
                me.pin = pin
                map.addAnnotation(pin)
            }
        }
        guard let here, riding || following else { me.last = nil; return }
        let turned = riding ? heading : 0
        // Riding it is close, for the road ahead. Standing it shows more around you, at the zoom you last left it.
        let distance = riding ? 1250 : me.flatDistance
        if !me.placed {
            me.placed = true
            map.camera = MKMapCamera(lookingAtCenter: here, fromDistance: distance, pitch: 0, heading: turned)
        } else if me.last.map({ $0.lat != here.latitude || $0.lng != here.longitude || $0.turned != turned || $0.distance != distance }) ?? true {
            // GPS sends one position a second; glide for as long, so the map never stands still in between.
            UIView.animate(withDuration: 1.05, delay: 0, options: [.curveLinear, .beginFromCurrentState]) {
                map.camera = MKMapCamera(lookingAtCenter: here, fromDistance: distance, pitch: 0, heading: turned)
            }
        }
        me.last = (here.latitude, here.longitude, turned, distance)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: StarMap
        var shown: [Place] = []
        var pin: MKPointAnnotation?         // the place being named
        var placed = false
        var last: (lat: Double, lng: Double, turned: Double, distance: Double)?
        var flatDistance = 5000.0

        init(_ parent: StarMap) { self.parent = parent }

        @objc func held(_ press: UILongPressGestureRecognizer) {
            guard press.state == .began, !parent.riding, let map = press.view as? MKMapView else { return }
            parent.hold(map.convert(press.location(in: map), toCoordinateFrom: map))
        }

        func mapView(_ mapView: MKMapView, regionWillChangeAnimated animated: Bool) {
            // Only a finger moving the map stops the following; the app's own camera moves come without a touch.
            let touched = mapView.subviews.first?.gestureRecognizers?.contains { $0.state == .began || $0.state == .ended } ?? false
            if touched, parent.following { DispatchQueue.main.async { self.parent.following = false } }
        }

        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) {
            if !parent.riding, placed { flatDistance = mapView.camera.centerCoordinateDistance }      // remembers your own zoom
        }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKUserLocation { return nil }
            let mark = MKMarkerAnnotationView(annotation: annotation, reuseIdentifier: nil)
            mark.glyphImage = UIImage(systemName: "star.fill")
            mark.glyphTintColor = .black
            mark.markerTintColor = annotation is Star ? UIColor(red: 1, green: 0.8, blue: 0.2, alpha: 1) : .systemOrange
            mark.titleVisibility = .hidden      // 35 names would cover the map; a tap shows the name
            mark.canShowCallout = annotation is Star
            mark.displayPriority = .required
            return mark
        }
    }
}

// MARK: Stars tab

struct StarsPage: View {
    @EnvironmentObject var store: PlaceStore
    @Binding var note: String
    @State private var importing = false

    var body: some View {
        NavigationStack {
            List {
                Section("Add stars") {
                    Label("On the Map tab, hold a finger on the map, or tap the star button to star where you stand.", systemImage: "hand.tap.fill")
                    // "local_actions" is Google's own name for "Maps (your places)"; the link opens Takeout with only that ticked.
                    Link("From Google Maps, all at once: 1. Open Google Takeout", destination: URL(string: "https://takeout.google.com/settings/takeout/custom/local_actions")!)
                    Text("Only “Maps (your places)” should be ticked. Create the export, download the zip and unzip it in the Files app.")
                        .font(.footnote).foregroundStyle(Color.soft)
                    Button("2. Import Saved Places.json") { importing = true }
                    Text("One place from Google Maps: tap Share there, then Copy link, and open this app.")
                        .font(.footnote).foregroundStyle(Color.soft)
                    if !note.isEmpty { Text(note).font(.footnote) }
                }
                Section("Your stars (\(store.places.count))") {
                    ForEach(store.places) { place in Text(place.name) }
                        .onDelete { store.places.remove(atOffsets: $0) }
                    if store.places.isEmpty { Text("No starred places yet").foregroundStyle(Color.soft) }
                }
            }
            .navigationTitle("Stars")
            .toolbar { EditButton() }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { importTakeout($0) }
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
