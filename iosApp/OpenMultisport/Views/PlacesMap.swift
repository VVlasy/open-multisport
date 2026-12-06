import CoreLocation
import MapKit
import Shared
import SwiftUI

/// A map of the places some cards get you into: one card's, on its own page,
/// or every added card's, from the wallet.
///
/// The pins are the card's own icon, so a map of several cards reads at a
/// glance, and they gather into counted clusters when zoomed out - MultiSport
/// alone has a few thousand. A place that several cards list is one pin with
/// each card's icon. A pin opens a sheet with the place's name and address
/// and the ways to get there.
struct PlacesMap: View {
    let types: [ProviderChoice]
    @ObservedObject private var store = PlacesStore.shared
    @State private var selected: MapSpot?
    /// Several places at one spot, to pick one from.
    @State private var stack: PlaceStack?
    @State private var locator = Locator()

    var body: some View {
        let places = store.spots(types)
        ClusteredMap(spots: places, selected: $selected, stack: $stack)
            .ignoresSafeArea()
            .overlay(alignment: .top) {
                if places.isEmpty {
                    Label(
                        types.contains(where: { store.loading.contains($0) }) ? L("Loading places…") : L("No places to show yet"),
                        systemImage: "mappin.slash"
                    )
                    .font(.footnote.weight(.medium))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
                    .padding(.top, 12)
                }
            }
            .sheet(item: $selected) { spot in
                PlaceSheet(spot: spot)
                    .presentationDetents([.height(300), .medium])
                    .presentationDragIndicator(.visible)
            }
            .sheet(item: $stack) { stack in
                PlaceStackSheet(spots: stack.spots)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
            }
            .onAppear {
                types.forEach(store.load)
                locator.ask()
            }
            // Again as places arrive: each may stand beside another card's.
            .task(id: store.mappable(types).count) { await store.nameNeighbours(types) }
    }
}

/// Asks, once, to show the person on the map. Only while the app is in use.
private final class Locator: NSObject {
    private let manager = CLLocationManager()

    func ask() {
        if manager.authorizationStatus == .notDetermined {
            manager.requestWhenInUseAuthorization()
        }
    }
}

/// MapKit's own map view: SwiftUI's `Map` does not cluster, and thousands of
/// separate pins are neither readable nor quick.
private struct ClusteredMap: UIViewRepresentable {
    let spots: [MapSpot]
    @Binding var selected: MapSpot?
    @Binding var stack: PlaceStack?

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.showsUserLocation = true
        map.showsCompass = true
        map.pointOfInterestFilter = .excludingAll
        map.register(PlaceMarker.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultAnnotationViewReuseIdentifier)
        map.register(ClusterMarker.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier)
        // The Czech Republic until there is something better to show.
        map.setRegion(
            MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: 49.82, longitude: 15.47),
                span: MKCoordinateSpan(latitudeDelta: 3.6, longitudeDelta: 6.4)
            ),
            animated: false
        )
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.parent = self
        // Only what changed: a few thousand pins are not laid out again
        // because one more place found its coordinates or its other card.
        let pins = map.annotations.compactMap { $0 as? PlacePin }
        let shown = Set(pins.map(\.spot.id))
        let wanted = Set(spots.map(\.id))
        guard shown != wanted else { return }
        map.removeAnnotations(pins.filter { !wanted.contains($0.spot.id) })
        map.addAnnotations(spots.filter { !shown.contains($0.id) }.map(PlacePin.init))
        context.coordinator.frame(map, count: spots.count)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: ClusteredMap
        private var framed = false

        init(_ parent: ClusteredMap) { self.parent = parent }

        /// Once: on the person when the map knows where they are, else on
        /// the places themselves when they are few enough to take in.
        func frame(_ map: MKMapView, count: Int) {
            guard !framed, count > 0 else { return }
            if let here = map.userLocation.location {
                framed = true
                map.setRegion(MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 6000, longitudinalMeters: 6000), animated: false)
            } else if count <= 60 {
                framed = true
                // With room around them: clear of the bars above and below.
                let rect = map.annotations.filter { $0 is PlacePin }.reduce(MKMapRect.null) { union, pin in
                    union.union(MKMapRect(origin: MKMapPoint(pin.coordinate), size: MKMapSize(width: 1, height: 1)))
                }
                map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 140, left: 48, bottom: 160, right: 48), animated: false)
            }
        }

        /// How far apart a cluster's places are, in metres, corner to corner.
        private static func spread(of annotations: [MKAnnotation]) -> CLLocationDistance {
            let lats = annotations.map(\.coordinate.latitude), lons = annotations.map(\.coordinate.longitude)
            guard let minLat = lats.min(), let maxLat = lats.max(), let minLon = lons.min(), let maxLon = lons.max() else { return 0 }
            return CLLocation(latitude: minLat, longitude: minLon).distance(from: CLLocation(latitude: maxLat, longitude: maxLon))
        }

        func mapView(_ map: MKMapView, didUpdate userLocation: MKUserLocation) {
            guard !framed, let here = userLocation.location else { return }
            framed = true
            map.setRegion(MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 6000, longitudinalMeters: 6000), animated: true)
        }

        func mapView(_ map: MKMapView, didSelect view: MKAnnotationView) {
            guard let annotation = view.annotation else { return }
            if let pin = annotation as? PlacePin {
                parent.selected = pin.spot
                map.deselectAnnotation(annotation, animated: false)
            } else if let cluster = annotation as? MKClusterAnnotation {
                map.deselectAnnotation(annotation, animated: false)
                let members = cluster.memberAnnotations.compactMap { ($0 as? PlacePin)?.spot }
                // Places at one address - a sports centre's several halls -
                // or already zoomed in as far as it helps: no zoom will part
                // them, so they are offered as a list. Otherwise the cluster
                // opens up into what it holds.
                let spread = Self.spread(of: cluster.memberAnnotations)
                if spread < 40 || map.region.span.latitudeDelta < 0.0015 {
                    parent.stack = PlaceStack(spots: members)
                } else {
                    map.showAnnotations(cluster.memberAnnotations, animated: true)
                }
            }
        }
    }
}

private final class PlacePin: NSObject, MKAnnotation {
    let spot: MapSpot
    let coordinate: CLLocationCoordinate2D
    var title: String? { spot.name }

    init(_ spot: MapSpot) {
        self.spot = spot
        coordinate = spot.coordinate ?? CLLocationCoordinate2D()
    }
}

/// The colours a card type's places wear on the map.
private extension ProviderChoice {
    var pinColour: UIColor {
        switch self {
        case .multisport: return UIColor(MultisportBrand.blue)
        case .maxfitness: return .black
        }
    }

    /// The card type's own icon, as the wallet and Settings show it.
    var pinIcon: UIImage? {
        CardTypes.type(for: self).iconAsset.flatMap { UIImage(named: $0) }
    }
}

/// Card icons side by side on a white rounded tile: one card's icon alone,
/// or every card's that a place - or a bubble of places - belongs to.
private final class IconStrip: UIView {
    private var icons: [UIImageView] = []
    private static let edge: CGFloat = 1.5
    /// Beyond this many the strip would cover the map it is on.
    private static let most = 4

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .white
        layer.cornerCurve = .continuous
        isUserInteractionEnabled = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    /// Lays the cards' icons out, each `side` across, and answers the size taken.
    @discardableResult
    func show(_ types: [ProviderChoice], side: CGFloat) -> CGSize {
        let types = Array(types.prefix(Self.most))
        while icons.count > types.count { icons.removeLast().removeFromSuperview() }
        while icons.count < types.count {
            let icon = UIImageView()
            icon.contentMode = .scaleAspectFill
            icon.layer.cornerCurve = .continuous
            icon.layer.masksToBounds = true
            addSubview(icon)
            icons.append(icon)
        }
        let edge = Self.edge
        let inner = side - 2 * edge
        for (index, type) in types.enumerated() {
            let icon = icons[index]
            icon.image = type.pinIcon
            icon.backgroundColor = type.pinColour
            icon.layer.cornerRadius = side * 0.25 - edge
            icon.frame = CGRect(x: edge + CGFloat(index) * (inner + edge), y: edge, width: inner, height: inner)
        }
        let size = CGSize(width: edge + CGFloat(max(types.count, 1)) * (inner + edge), height: side)
        frame = CGRect(origin: .zero, size: size)
        layer.cornerRadius = side * 0.25
        return size
    }
}

/// The card types of some spots, each once, in the app's own order.
private func cardTypes(of spots: [MapSpot]) -> [ProviderChoice] {
    let present = Set(spots.flatMap(\.types))
    return ProviderChoice.allCases.filter(present.contains)
}

/// A place on the map: its card's own icon as a small rounded badge - its
/// cards' icons side by side, when several cards list it.
private final class PlaceMarker: MKAnnotationView {
    private let strip = IconStrip()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        addSubview(strip)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 1)
        collisionMode = .circle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var annotation: MKAnnotation? {
        didSet {
            guard let pin = annotation as? PlacePin else { return }
            // One kind of cluster for every card type: kept apart, two
            // cards' clusters over the same town hid one another.
            clusteringIdentifier = "place"
            bounds = CGRect(origin: .zero, size: strip.show(cardTypes(of: [pin.spot]), side: 32))
            displayPriority = .defaultLow
        }
    }
}

/// Several places too close to tell apart: how many, on the icon of the card
/// they are all on - or on every card's icon, side by side, when they are a mix.
private final class ClusterMarker: MKAnnotationView {
    private let strip = IconStrip()
    private let count = UILabel()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        addSubview(strip)
        count.font = .systemFont(ofSize: 12, weight: .bold)
        count.textColor = .white
        count.textAlignment = .center
        count.backgroundColor = UIColor(white: 0.1, alpha: 0.92)
        count.layer.masksToBounds = true
        count.layer.borderWidth = 1.5
        count.layer.borderColor = UIColor.white.cgColor
        addSubview(count)
        layer.shadowColor = UIColor.black.cgColor
        layer.shadowOpacity = 0.3
        layer.shadowRadius = 3
        layer.shadowOffset = CGSize(width: 0, height: 1)
        collisionMode = .circle
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var annotation: MKAnnotation? {
        didSet {
            guard let cluster = annotation as? MKClusterAnnotation else { return }
            let spots = cluster.memberAnnotations.compactMap { ($0 as? PlacePin)?.spot }
            bounds = CGRect(origin: .zero, size: strip.show(cardTypes(of: spots), side: 40))
            count.text = spots.count > 999 ? "999+" : "\(spots.count)"
            // A pill at the top right corner, as wide as its number.
            let width = max(20, count.intrinsicContentSize.width + 10)
            count.frame = CGRect(x: bounds.width - width + 8, y: -8, width: width, height: 20)
            count.layer.cornerRadius = 10
            displayPriority = .defaultHigh
        }
    }
}

/// Places that share a spot on the map, for the list to pick one from.
struct PlaceStack: Identifiable {
    let id = UUID()
    let spots: [MapSpot]
}

/// The icons of the cards a place is on, side by side.
private struct CardBadges: View {
    let types: [ProviderChoice]
    var size: CGFloat

    var body: some View {
        HStack(spacing: size * 0.18) {
            ForEach(types, id: \.self) { CardTypes.type(for: $0).badge(size: size) }
        }
    }
}

private extension MapSpot {
    /// The spot with each of its cards' listings asked for in full.
    func filledIn() async -> MapSpot {
        var spot = self
        for index in spot.places.indices where !spot.places[index].detailed {
            spot.places[index] = await PlacesStore.shared.detail(spot.places[index])
        }
        return spot
    }
}

/// The places behind one bubble that no zoom parts: each by name, to open,
/// with the cards it is on at the row's end.
private struct PlaceStackSheet: View {
    @State var spots: [MapSpot]

    var body: some View {
        NavigationStack {
            List(spots) { spot in
                NavigationLink {
                    PlaceSheet(spot: spot)
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            if let name = spot.name {
                                Text(verbatim: name).font(.body.weight(.medium))
                            } else {
                                Text("Loading…").foregroundStyle(.secondary)
                            }
                            if let address = spot.addressLine {
                                Text(verbatim: address).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        CardBadges(types: spot.types, size: 28)
                    }
                }
            }
            .navigationTitle(Text("\(spots.count) places here"))
            .navigationBarTitleDisplayMode(.inline)
        }
        // The map feed gives pins without names: each is asked for here.
        .task {
            for index in spots.indices where !spots[index].detailed {
                spots[index] = await spots[index].filledIn()
            }
        }
    }
}

/// One place, opened from its pin: whose it is, where it is, how to get there.
private struct PlaceSheet: View {
    @State var spot: MapSpot
    @State private var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                CardBadges(types: spot.types, size: 30)
                VStack(alignment: .leading, spacing: 2) {
                    if let name = spot.name {
                        Text(verbatim: name).font(.title3.weight(.semibold))
                    } else if loading {
                        ProgressView()
                    } else {
                        Text("Place").font(.title3.weight(.semibold))
                    }
                    // Every card that gets you in here.
                    Text(verbatim: spot.types.map(\.displayName).joined(separator: " · "))
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }

            if let address = spot.addressLine {
                Label(address, systemImage: "mappin.and.ellipse").font(.subheadline)
            }
            if let note = spot.note {
                Text(verbatim: note).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
            }

            HStack(spacing: 10) {
                if spot.coordinate != nil {
                    Button { openInMaps() } label: {
                        Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                    }
                    .buttonStyle(.borderedProminent)
                }
                if let phone = spot.phone, let url = URL(string: "tel:" + phone.filter { !$0.isWhitespace }) {
                    Link(destination: url) { Label("Call", systemImage: "phone.fill") }
                        .buttonStyle(.bordered)
                }
                if let website = spot.website, let url = URL(string: website) {
                    Link(destination: url) { Label("Website", systemImage: "safari") }
                        .buttonStyle(.bordered)
                }
            }
            .labelStyle(.titleAndIcon)
            .font(.subheadline.weight(.medium))

            Spacer(minLength: 0)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .task {
            guard !spot.detailed else { return }
            loading = true
            spot = await spot.filledIn()
            loading = false
        }
    }

    private func openInMaps() {
        guard let coordinate = spot.coordinate else { return }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
        item.name = spot.name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
    }
}
