import CoreLocation
import MapKit
import Shared
import SwiftUI

/// A map of the places some cards get you into: one card's, on its own page,
/// or every added card's, from the wallet.
///
/// The pins are the card's own colour, so a map of several cards reads at a
/// glance, and they gather into counted clusters when zoomed out - MultiSport
/// alone has a few thousand. A pin opens a sheet with the place's name and
/// address and the ways to get there.
struct PlacesMap: View {
    let types: [ProviderChoice]
    @ObservedObject private var store = PlacesStore.shared
    @State private var selected: MapPlace?
    @State private var locator = Locator()

    var body: some View {
        let places = store.mappable(types)
        ClusteredMap(places: places, selected: $selected)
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
            .sheet(item: $selected) { place in
                PlaceSheet(place: place)
                    .presentationDetents([.height(300), .medium])
                    .presentationDragIndicator(.visible)
            }
            .onAppear {
                types.forEach(store.load)
                locator.ask()
            }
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
    let places: [MapPlace]
    @Binding var selected: MapPlace?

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
        let shown = Set(map.annotations.compactMap { ($0 as? PlacePin)?.place.id })
        let wanted = Set(places.map(\.id))
        guard shown != wanted else { return }
        map.removeAnnotations(map.annotations.filter { $0 is PlacePin })
        map.addAnnotations(places.map(PlacePin.init))
        context.coordinator.frame(map, places: places)
    }

    final class Coordinator: NSObject, MKMapViewDelegate {
        var parent: ClusteredMap
        private var framed = false

        init(_ parent: ClusteredMap) { self.parent = parent }

        /// Once: on the person when the map knows where they are, else on
        /// the places themselves when they are few enough to take in.
        func frame(_ map: MKMapView, places: [MapPlace]) {
            guard !framed, !places.isEmpty else { return }
            if let here = map.userLocation.location {
                framed = true
                map.setRegion(MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 6000, longitudinalMeters: 6000), animated: false)
            } else if places.count <= 60 {
                framed = true
                // With room around them: clear of the bars above and below.
                let rect = map.annotations.filter { $0 is PlacePin }.reduce(MKMapRect.null) { union, pin in
                    union.union(MKMapRect(origin: MKMapPoint(pin.coordinate), size: MKMapSize(width: 1, height: 1)))
                }
                map.setVisibleMapRect(rect, edgePadding: UIEdgeInsets(top: 140, left: 48, bottom: 160, right: 48), animated: false)
            }
        }

        func mapView(_ map: MKMapView, didUpdate userLocation: MKUserLocation) {
            guard !framed, let here = userLocation.location else { return }
            framed = true
            map.setRegion(MKCoordinateRegion(center: here.coordinate, latitudinalMeters: 6000, longitudinalMeters: 6000), animated: true)
        }

        func mapView(_ map: MKMapView, didSelect view: MKAnnotationView) {
            guard let annotation = view.annotation else { return }
            if let pin = annotation as? PlacePin {
                parent.selected = pin.place
                map.deselectAnnotation(annotation, animated: false)
            } else if let cluster = annotation as? MKClusterAnnotation {
                // A cluster opens up into what it holds.
                map.showAnnotations(cluster.memberAnnotations, animated: true)
                map.deselectAnnotation(annotation, animated: false)
            }
        }
    }
}

private final class PlacePin: NSObject, MKAnnotation {
    let place: MapPlace
    let coordinate: CLLocationCoordinate2D
    var title: String? { place.name }

    init(_ place: MapPlace) {
        self.place = place
        coordinate = place.coordinate ?? CLLocationCoordinate2D()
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

    var pinGlyphColour: UIColor {
        switch self {
        case .multisport: return .white
        case .maxfitness: return UIColor(MaxFitnessBrand.gold)
        }
    }
}

private final class PlaceMarker: MKMarkerAnnotationView {
    override var annotation: MKAnnotation? {
        didSet {
            guard let pin = annotation as? PlacePin else { return }
            let type = pin.place.cardType
            // One kind of cluster for every card type: kept apart, two
            // cards' clusters over the same town hid one another.
            clusteringIdentifier = "place"
            markerTintColor = type?.pinColour ?? .systemGreen
            glyphTintColor = type?.pinGlyphColour ?? .white
            glyphImage = UIImage(systemName: "figure.run")
            displayPriority = .defaultLow
            titleVisibility = .adaptive
        }
    }
}

private final class ClusterMarker: MKMarkerAnnotationView {
    override var annotation: MKAnnotation? {
        didSet {
            guard let cluster = annotation as? MKClusterAnnotation else { return }
            // One card's places wear its colour; a mix, the app's own.
            let types = Set(cluster.memberAnnotations.compactMap { ($0 as? PlacePin)?.place.provider })
            let type = types.count == 1 ? types.first.flatMap(ProviderChoice.init(rawValue:)) : nil
            markerTintColor = type?.pinColour ?? UIColor(named: "AccentColor") ?? .systemGreen
            glyphTintColor = type?.pinGlyphColour ?? .white
            glyphText = cluster.memberAnnotations.count > 999 ? "999+" : "\(cluster.memberAnnotations.count)"
            displayPriority = .defaultHigh
            titleVisibility = .hidden
            subtitleVisibility = .hidden
        }
    }
}

/// One place, opened from its pin: whose it is, where it is, how to get there.
private struct PlaceSheet: View {
    @State var place: MapPlace
    @State private var loading = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                if let type = place.cardType {
                    CardTypes.type(for: type).badge(size: 30)
                }
                VStack(alignment: .leading, spacing: 2) {
                    if let name = place.name {
                        Text(verbatim: name).font(.title3.weight(.semibold))
                    } else if loading {
                        ProgressView()
                    } else {
                        Text("Place").font(.title3.weight(.semibold))
                    }
                    if let type = place.cardType {
                        Text(verbatim: type.displayName).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }

            if let address = place.addressLine {
                Label(address, systemImage: "mappin.and.ellipse").font(.subheadline)
            }
            if let note = place.note {
                Text(verbatim: note).font(.footnote).foregroundStyle(.secondary).lineLimit(3)
            }

            HStack(spacing: 10) {
                if place.coordinate != nil {
                    Button { openInMaps() } label: {
                        Label("Directions", systemImage: "arrow.triangle.turn.up.right.diamond.fill")
                    }
                    .buttonStyle(.borderedProminent)
                }
                if let phone = place.phone, let url = URL(string: "tel:" + phone.filter { !$0.isWhitespace }) {
                    Link(destination: url) { Label("Call", systemImage: "phone.fill") }
                        .buttonStyle(.bordered)
                }
                if let website = place.website, let url = URL(string: website) {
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
            guard !place.detailed else { return }
            loading = true
            place = await PlacesStore.shared.detail(place)
            loading = false
        }
    }

    private func openInMaps() {
        guard let coordinate = place.coordinate else { return }
        let item = MKMapItem(placemark: MKPlacemark(coordinate: coordinate))
        item.name = place.name
        item.openInMaps(launchOptions: [MKLaunchOptionsDirectionsModeKey: MKLaunchOptionsDirectionsModeDefault])
    }
}
