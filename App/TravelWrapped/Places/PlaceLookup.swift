import Foundation
import MapKit
import TripCore

/// Nearby venues from Apple Maps (free, no key). Answers are cached on disk per ~50 m
/// cell, and requests are spaced out because Apple Maps throttles apps that ask too fast.
/// Only a coordinate is sent: no photo, no name, nothing about the user.
actor PlaceLookup {
    static let shared = PlaceLookup()

    private var cache: [String: [PlaceCandidate]]
    private var lastRequest = Date.distantPast
    private var dirty = 0
    /// Seconds between two Apple Maps requests.
    static let spacing: TimeInterval = 0.7

    init() { cache = Self.loadCache() }

    /// Venues within `radius` metres; nil if Apple Maps couldn't be asked (offline, throttled).
    func candidates(near c: Coordinate, radius: Double = 130) async -> [PlaceCandidate]? {
        let key = Self.cellKey(c)
        if let hit = cache[key] { return hit }
        for attempt in 0..<2 {
            await waitTurn()
            switch await Self.request(center: c, radius: radius) {
            case .found(let list):
                cache[key] = list
                dirty += 1
                if dirty >= 5 { save() }
                return list
            case .throttled where attempt == 0:
                try? await Task.sleep(for: .seconds(6))
            case .throttled, .failed:
                return nil
            }
        }
        return nil
    }

    /// "Somewhere else": a name typed by the user, searched around the stop.
    func search(_ query: String, near c: Coordinate) async -> [PlaceCandidate] {
        await waitTurn()
        let request = MKLocalSearch.Request()
        request.naturalLanguageQuery = query
        request.region = MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude),
                                            latitudinalMeters: 1500, longitudinalMeters: 1500)
        request.resultTypes = .pointOfInterest
        guard let response = try? await MKLocalSearch(request: request).start() else { return [] }
        return response.mapItems.compactMap(Self.candidate)
    }

    func save() {
        dirty = 0
        guard let data = try? JSONEncoder().encode(cache) else { return }
        try? data.write(to: Self.cacheURL, options: .atomic)
    }

    private func waitTurn() async {
        let wait = lastRequest.addingTimeInterval(Self.spacing).timeIntervalSinceNow
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        lastRequest = Date()
    }

    enum Outcome { case found([PlaceCandidate]), throttled, failed }

    private static func request(center c: Coordinate, radius: Double) async -> Outcome {
        let request = MKLocalPointsOfInterestRequest(center: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude),
                                                     radius: radius)
        request.pointOfInterestFilter = .includingAll
        do {
            let response = try await MKLocalSearch(request: request).start()
            return .found(response.mapItems.filter { !ignored.contains($0.pointOfInterestCategory ?? .restaurant) }.compactMap(candidate))
        } catch {
            switch (error as? MKError)?.code {
            case .placemarkNotFound: return .found([])
            case .loadingThrottled: return .throttled
            default: return .failed
            }
        }
    }

    /// Places nobody means when they say where they went.
    static let ignored: Set<MKPointOfInterestCategory> = [.parking, .evCharger, .atm, .bank, .police, .fireStation,
                                                          .postOffice, .laundry, .restroom, .school, .hospital, .carRental]

    static func candidate(_ item: MKMapItem) -> PlaceCandidate? {
        guard let name = item.name else { return nil }
        let p = item.placemark.coordinate
        let id = "\(name)@\(String(format: "%.5f,%.5f", p.latitude, p.longitude))"
        return PlaceCandidate(id: id, name: name, kind: kind(item.pointOfInterestCategory), coordinate: Coordinate(p.latitude, p.longitude))
    }

    static func kind(_ c: MKPointOfInterestCategory?) -> PlaceKind {
        guard let c else { return .other }
        switch c {
        case .restaurant, .bakery, .foodMarket: return .food
        case .cafe: return .cafe
        case .brewery, .winery, .nightlife: return .night
        case .store, .pharmacy: return .shop
        case .hotel, .campground: return .stay
        case .museum, .theater, .movieTheater, .aquarium, .zoo, .amusementPark, .library, .stadium, .university: return .sight
        case .park, .nationalPark, .beach, .marina: return .nature
        case .airport, .publicTransport, .gasStation: return .transit
        default: break
        }
        if #available(iOS 18.0, *) {
            switch c {
            case .landmark, .nationalMonument, .castle, .fortress, .planetarium, .musicVenue, .conventionCenter, .fairground: return .sight
            case .distillery: return .night
            case .hiking, .skiing, .kayaking, .surfing, .rvPark: return .nature
            default: break
            }
        }
        return .other
    }

    static func cellKey(_ c: Coordinate) -> String {
        "\(Int((c.latitude / 0.0005).rounded())),\(Int((c.longitude / 0.0005).rounded()))"
    }

    static var cacheURL: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("place-candidates-v2.json")
    }

    static func loadCache() -> [String: [PlaceCandidate]] {
        guard let data = try? Data(contentsOf: cacheURL) else { return [:] }
        return (try? JSONDecoder().decode([String: [PlaceCandidate]].self, from: data)) ?? [:]
    }
}

/// Optional paid lookup for close calls (for example Google Places or Foursquare, which list
/// more small restaurants in Japan than Apple Maps). Not enabled: there is no key and no
/// implementation. To add one, implement this on a server you run (never ship a key in the
/// app), send only the stop's rounded coordinate, and call it only when the on-device
/// ranking is unsure. See docs/PLACE_DETECTION.md.
protocol RemotePlaceResolver: Sendable {
    func candidates(near: Coordinate, radiusMeters: Double) async throws -> [PlaceCandidate]
}

enum RemotePlaces {
    /// Stays nil: no paid lookup ships with the app.
    static let resolver: (any RemotePlaceResolver)? = nil
}
