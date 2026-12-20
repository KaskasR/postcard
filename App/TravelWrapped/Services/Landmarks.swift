import Foundation
import MapKit
import TripCore

/// Landmarks you took photos at: Apple Maps points of interest (landmarks, monuments,
/// castles, museums, parks, stadiums...) within a short walk of your photos.
/// Lookups are cached on disk per area, so each area is asked about once.
@MainActor
@Observable
final class Landmarks {
    static let shared = Landmarks()

    struct Landmark: Codable, Identifiable, Hashable, Sendable {
        var id: String { "\(name)@\(Int(lat * 1000)),\(Int(lon * 1000))" }
        var name: String
        var city: String?
        var lat: Double
        var lon: Double
        var category: String?
        var coordinate: CLLocationCoordinate2D { CLLocationCoordinate2D(latitude: lat, longitude: lon) }
    }

    struct Collected: Identifiable, Hashable {
        var landmark: Landmark
        var photoIDs: [String]
        var firstVisit: Date
        var id: String { landmark.id }
    }

    private(set) var collected: [Collected] = []
    private(set) var isLoading = false
    private var cache: [String: [Landmark]] = Landmarks.loadCache()
    private var loadedFor: String?
    private var home: Coordinate?
    private var homeRadiusKm = 200.0

    /// At most this many new areas are looked up per load (Apple Maps limits lookups).
    static let maxLookups = 40

    func load(points: [PhotoPoint], key: String, home: Coordinate?, homeRadiusKm: Double) async {
        guard loadedFor != key else { return }
        loadedFor = key
        self.home = home
        self.homeRadiusKm = homeRadiusKm
        isLoading = true
        defer { isLoading = false }
        // ~550 m cells with photos, busiest first.
        var cells: [String: [PhotoPoint]] = [:]
        for p in points { cells[Self.cellKey(p.coordinate), default: []].append(p) }
        let ranked = cells.sorted { $0.value.count > $1.value.count }
        collected = match(cells: ranked)
        var lookups = 0
        let scope = key
        for (cell, pts) in ranked where cache[cell] == nil && lookups < Self.maxLookups {
            guard loadedFor == scope else { return }   // another year was opened meanwhile
            lookups += 1
            let c = Self.cellCenter(cell) ?? pts[0].coordinate
            // Throttled or offline: stop for now, the rest is looked up next time.
            guard let found = await Self.lookup(center: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude)) else { break }
            cache[cell] = found
            if lookups % 6 == 0 { collected = match(cells: ranked); Self.saveCache(cache) }
        }
        collected = match(cells: ranked)
        Self.saveCache(cache)
    }

    private func match(cells: [(key: String, value: [PhotoPoint])]) -> [Collected] {
        var byID: [String: Collected] = [:]
        for (key, pts) in cells {
            guard let marks = cache[key], !marks.isEmpty else { continue }
            let locs = marks.map { CLLocation(latitude: $0.lat, longitude: $0.lon) }
            // Each photo belongs to the one landmark it was taken nearest to, if it's close.
            for p in pts {
                let here = CLLocation(latitude: p.coordinate.latitude, longitude: p.coordinate.longitude)
                var best: (i: Int, d: Double)?
                for (i, loc) in locs.enumerated() {
                    let d = here.distance(from: loc)
                    if d <= Self.radius(marks[i]), d < (best?.d ?? .infinity) { best = (i, d) }
                }
                guard let best else { continue }
                let m = marks[best.i]
                var c = byID[m.id] ?? Collected(landmark: m, photoIDs: [], firstVisit: p.date)
                c.photoIDs.append(p.id)
                c.firstVisit = min(c.firstVisit, p.date)
                byID[m.id] = c
            }
        }
        // Trips first (landmarks near home are everyday places), then the most photographed.
        let home = self.home.map { CLLocation(latitude: $0.latitude, longitude: $0.longitude) }
        func atHome(_ c: Collected) -> Bool {
            guard let home else { return false }
            return CLLocation(latitude: c.landmark.lat, longitude: c.landmark.lon).distance(from: home) < homeRadiusKm * 1000
        }
        return byID.values.sorted {
            let (a, b) = (atHome($0), atHome($1))
            if a != b { return !a }
            return $0.photoIDs.count != $1.photoIDs.count ? $0.photoIDs.count > $1.photoIDs.count : $0.firstVisit < $1.firstVisit
        }
    }

    /// How close a photo must be: big monuments and castles can be photographed from further away.
    static func radius(_ m: Landmark) -> Double {
        let big: Set<String> = ["MKPOICategoryLandmark", "MKPOICategoryNationalMonument", "MKPOICategoryCastle",
                                "MKPOICategoryFortress", "MKPOICategoryStadium"]
        return big.contains(m.category ?? "") ? 180 : 120
    }

    static func cellKey(_ c: Coordinate) -> String {
        "\(Int((c.latitude / 0.005).rounded(.down))),\(Int((c.longitude / 0.005).rounded(.down)))"
    }

    static func cellCenter(_ key: String) -> Coordinate? {
        let parts = key.split(separator: ",").compactMap { Double($0) }
        guard parts.count == 2 else { return nil }
        return Coordinate((parts[0] + 0.5) * 0.005, (parts[1] + 0.5) * 0.005)
    }

    static var categories: [MKPointOfInterestCategory] {
        var c: [MKPointOfInterestCategory] = [.museum, .nationalPark, .stadium, .amusementPark, .aquarium, .zoo]
        if #available(iOS 18.0, *) { c += [.landmark, .nationalMonument, .castle, .fortress, .planetarium] }
        return c
    }

    private static func lookup(center: CLLocationCoordinate2D) async -> [Landmark]? {
        let request = MKLocalPointsOfInterestRequest(center: center, radius: 600)
        request.pointOfInterestFilter = MKPointOfInterestFilter(including: categories)
        do {
            let response = try await MKLocalSearch(request: request).start()
            return response.mapItems.compactMap { item in
                guard let name = item.name else { return nil }
                let c = item.placemark.coordinate
                return Landmark(name: name, city: item.placemark.locality, lat: c.latitude, lon: c.longitude,
                                category: item.pointOfInterestCategory?.rawValue)
            }
        } catch {
            // "No results" is an answer worth caching; throttling and network errors aren't.
            if (error as? MKError)?.code == .placemarkNotFound { return [] }
            return nil
        }
    }

    // MARK: Cache

    private static var cacheURL: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("landmarks.v1.json")
    }

    private static func loadCache() -> [String: [Landmark]] {
        guard let data = try? Data(contentsOf: cacheURL) else { return [:] }
        return (try? JSONDecoder().decode([String: [Landmark]].self, from: data)) ?? [:]
    }

    private static func saveCache(_ cache: [String: [Landmark]]) {
        if let data = try? JSONEncoder().encode(cache) { try? data.write(to: cacheURL, options: .atomic) }
    }
}
