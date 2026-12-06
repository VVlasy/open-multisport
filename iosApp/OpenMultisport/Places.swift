import CoreLocation
import Foundation
import Shared

/// A place a card gets you into, as the app keeps it: the shared `Place`,
/// flattened to what a map draws and a file can hold.
struct MapPlace: Identifiable, Codable, Hashable {
    /// Unique across services: the service's id and the place's own.
    var id: String { "\(provider)/\(placeId)" }
    let placeId: String
    /// The card type it belongs to, as `ProviderChoice.rawValue`.
    let provider: String
    var name: String?
    var street: String?
    var city: String?
    var zip: String?
    var latitude: Double?
    var longitude: Double?
    var phone: String?
    var website: String?
    var note: String?
    /// False while only the map feed's fields are known.
    var detailed: Bool

    var coordinate: CLLocationCoordinate2D? {
        guard let latitude, let longitude else { return nil }
        return CLLocationCoordinate2D(latitude: latitude, longitude: longitude)
    }

    var addressLine: String? {
        let town = [zip, city].compactMap { $0 }.joined(separator: " ")
        let parts = [street, town.isEmpty ? nil : town].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: ", ")
    }

    var cardType: ProviderChoice? { ProviderChoice(rawValue: provider) }

    init(_ place: Place, provider: ProviderChoice) {
        placeId = place.id
        self.provider = provider.rawValue
        name = place.name
        street = place.street
        city = place.city
        zip = place.zip
        latitude = place.latitude?.doubleValue
        longitude = place.longitude?.doubleValue
        phone = place.phone
        website = place.website
        note = place.note
        detailed = place.detailed
    }
}

/// One spot on the map: a place, under every card that lists it. A gym that
/// is a chain's own and a partner of a network too is one spot with two
/// cards - see the shared `PlaceMatch` for how that is told.
struct MapSpot: Identifiable, Hashable {
    /// The place as each card lists it: one per card type, never empty.
    var places: [MapPlace]

    var id: String { places.map(\.id).joined(separator: "+") }
    /// The cards it is on, in the app's own order wherever they are shown.
    var types: [ProviderChoice] {
        let present = Set(places.compactMap(\.cardType))
        return ProviderChoice.allCases.filter(present.contains)
    }
    var coordinate: CLLocationCoordinate2D? { places.lazy.compactMap(\.coordinate).first }
    var detailed: Bool { places.allSatisfy(\.detailed) }

    // What any of the cards says about it, the first that does.
    var name: String? { places.lazy.compactMap(\.name).first }
    var addressLine: String? { places.lazy.compactMap(\.addressLine).first }
    var phone: String? { places.lazy.compactMap(\.phone).first }
    var website: String? { places.lazy.compactMap(\.website).first }
    var note: String? { places.lazy.compactMap(\.note).first }
}

/// Every card type's places, for the maps.
///
/// A service's places change about never and are wanted where there is no
/// signal - outside a gym, in a basement car park - so they are kept on
/// disk and refreshed in the background once they are a week old. A service
/// that gives addresses without coordinates (Max Fitness) has them looked
/// up here, one at a time as the system's geocoder asks, and remembered.
@MainActor
final class PlacesStore: ObservableObject {
    static let shared = PlacesStore()

    @Published private(set) var places: [ProviderChoice: [MapPlace]] = [:] {
        didSet { revision += 1 }
    }
    /// Counts the changes to `places`: what the merged spots are kept by.
    private var revision = 0
    private var spotCache: (types: [ProviderChoice], revision: Int, spots: [MapSpot])?
    private var naming = false
    private var askedNames: Set<String> = []
    @Published private(set) var loading: Set<ProviderChoice> = []

    private var started: Set<ProviderChoice> = []
    private static let maxAge: TimeInterval = 7 * 24 * 3600

    private struct Stored: Codable {
        var fetchedAt: Date
        var places: [MapPlace]
    }

    /// The places of these card types that can go on a map.
    func mappable(_ types: [ProviderChoice]) -> [MapPlace] {
        types.flatMap { places[$0] ?? [] }.filter { $0.coordinate != nil }
    }

    /// The same places as spots: one for each place, with a place that
    /// several of these cards list given once, under all of them.
    func spots(_ types: [ProviderChoice]) -> [MapSpot] {
        if let cache = spotCache, cache.types == types, cache.revision == revision { return cache.spots }
        let all = mappable(types)
        var spots: [MapSpot] = []
        spots.reserveCapacity(all.count)
        if types.count > 1 {
            let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            var head: [String: [String]] = [:]
            var rest: Set<String> = []
            for keys in PlaceMatch.shared.merge(refs: all.compactMap(Self.ref)) {
                guard let first = keys.first else { continue }
                head[first] = keys
                rest.formUnion(keys.dropFirst())
            }
            for place in all where !rest.contains(place.id) {
                spots.append(MapSpot(places: head[place.id]?.compactMap { byId[$0] } ?? [place]))
            }
        } else {
            spots = all.map { MapSpot(places: [$0]) }
        }
        spotCache = (types, revision, spots)
        return spots
    }

    /// Asks for the names that telling shared places apart needs: a feed
    /// that gives pins alone (MultiSport's) says nothing of what stands
    /// beside another card's gym until each such pin is asked about. A few
    /// dozen questions, once; the answers are kept.
    func nameNeighbours(_ types: [ProviderChoice]) async {
        guard types.count > 1, !naming else { return }
        naming = true
        defer { naming = false }
        let all = mappable(types)
        let keys = PlaceMatch.shared.unnamedNear(refs: all.compactMap(Self.ref), limit: 200)
        let byId = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for key in keys where !askedNames.contains(key) {
            askedNames.insert(key)
            guard let place = byId[key] else { continue }
            _ = await detail(place)
            try? await Task.sleep(nanoseconds: 120_000_000)
        }
    }

    private static func ref(_ place: MapPlace) -> PlaceRef? {
        guard let latitude = place.latitude, let longitude = place.longitude else { return nil }
        return PlaceRef(key: place.id, group: place.provider, name: place.name, latitude: latitude, longitude: longitude)
    }

    /// Loads a type's places: from disk at once, from its service when
    /// there is nothing on disk or it has grown old. Safe to call again.
    func load(_ type: ProviderChoice) {
        guard !started.contains(type) else { return }
        started.insert(type)
        let stored = read(type)
        if let stored { places[type] = stored.places }
        let fresh = stored.map { Date().timeIntervalSince($0.fetchedAt) < Self.maxAge } ?? false
        Task {
            if !fresh || (stored?.places.isEmpty ?? true) { await fetch(type) }
            await locate(type)
        }
    }

    private func fetch(_ type: ProviderChoice) async {
        loading.insert(type)
        defer { loading.remove(type) }
        guard let loaded = try? await CoreEnvironment.sportsProvider(for: type).loadPlaces(), !loaded.isEmpty else { return }
        // Coordinates found here before are kept: the service has none to give.
        let known = Dictionary(uniqueKeysWithValues: (places[type] ?? []).map { ($0.placeId, $0) })
        let merged = loaded.map { place -> MapPlace in
            var next = MapPlace(place, provider: type)
            if let old = known[next.placeId] {
                if next.coordinate == nil, old.street == next.street {
                    next.latitude = old.latitude
                    next.longitude = old.longitude
                }
                // A name asked for one place at a time is kept as well.
                if !next.detailed, old.detailed { next = old }
            }
            return next
        }
        places[type] = merged
        write(type)
    }

    /// Finds coordinates for the places that came with an address alone.
    private func locate(_ type: ProviderChoice) async {
        let geocoder = CLGeocoder()
        for place in places[type] ?? [] where place.coordinate == nil {
            guard let address = place.addressLine else { continue }
            let found = try? await geocoder.geocodeAddressString(address + ", Czechia")
            if let location = found?.first?.location, var list = places[type],
               let index = list.firstIndex(where: { $0.placeId == place.placeId }) {
                list[index].latitude = location.coordinate.latitude
                list[index].longitude = location.coordinate.longitude
                places[type] = list
                write(type)
            }
            // The geocoder serves one request at a time and few a minute.
            try? await Task.sleep(nanoseconds: 1_200_000_000)
        }
    }

    /// One place in full: its name, address and contacts, asked of the
    /// service when the map feed gave only a pin. Remembered.
    func detail(_ place: MapPlace) async -> MapPlace {
        guard !place.detailed, let type = place.cardType else { return place }
        guard let loaded = try? await CoreEnvironment.sportsProvider(for: type).loadPlace(id: place.placeId) else { return place }
        var full = MapPlace(loaded, provider: type)
        full.latitude = full.latitude ?? place.latitude
        full.longitude = full.longitude ?? place.longitude
        if var list = places[type], let index = list.firstIndex(where: { $0.placeId == place.placeId }) {
            list[index] = full
            places[type] = list
            write(type)
        }
        return full
    }

    // MARK: - Disk

    private func url(_ type: ProviderChoice) -> URL? {
        guard let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else { return nil }
        let directory = base.appendingPathComponent("places", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Demo and live places apart, as their accounts are.
        let name = CoreEnvironment.storageId(for: type, backend: CoreEnvironment.backend(for: type))
        return directory.appendingPathComponent("\(name).json")
    }

    private func read(_ type: ProviderChoice) -> Stored? {
        guard let url = url(type), let data = try? Data(contentsOf: url) else { return nil }
        return try? JSONDecoder().decode(Stored.self, from: data)
    }

    private func write(_ type: ProviderChoice) {
        guard let url = url(type), let list = places[type] else { return }
        let previous = read(type)?.fetchedAt
        let stored = Stored(fetchedAt: loading.contains(type) ? Date() : (previous ?? Date()), places: list)
        if let data = try? JSONEncoder().encode(stored) { try? data.write(to: url, options: .atomic) }
    }
}
