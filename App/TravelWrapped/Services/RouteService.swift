import Foundation
import MapKit
import TripCore

/// Real road geometry for drive (and train) legs, from Apple Maps directions.
/// Results are cached on disk so each route is requested once, ever.
/// Falls back to nil (the globe then draws a straight ground line) when offline,
/// when there's no road (across water) or when Apple throttles us.
actor RouteService {
    static let shared = RouteService()

    private var cache: [String: [Coordinate]] = [:]
    private var misses: Set<String> = []
    /// Trips Apple Maps says no car can make (across the sea, like Honolulu → Maui).
    private var noRoad: Set<String> = []
    private static func url(_ name: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }
    private let fileURL = RouteService.url("routes.v1.json")
    private let noRoadURL = RouteService.url("noroad.v1.json")

    private struct Stored: Codable { var lat: [Double]; var lon: [Double] }

    init() {
        if let data = try? Data(contentsOf: fileURL),
           let stored = try? JSONDecoder().decode([String: Stored].self, from: data) {
            cache = stored.mapValues { s in zip(s.lat, s.lon).map { Coordinate($0, $1) } }
        }
        if let data = try? Data(contentsOf: noRoadURL), let keys = try? JSONDecoder().decode(Set<String>.self, from: data) {
            noRoad = keys
        }
    }

    /// True when Apple Maps found no road between the two places (not just offline).
    func hasNoRoad(from a: Coordinate, to b: Coordinate) -> Bool { noRoad.contains(Self.key(a, b)) }

    static func key(_ a: Coordinate, _ b: Coordinate) -> String {
        String(format: "%.3f,%.3f>%.3f,%.3f", a.latitude, a.longitude, b.latitude, b.longitude)
    }

    func cached(from a: Coordinate, to b: Coordinate) -> [Coordinate]? { cache[Self.key(a, b)] }

    /// Road polyline from `a` to `b`, simplified to at most ~300 points.
    func route(from a: Coordinate, to b: Coordinate) async -> [Coordinate]? {
        let key = Self.key(a, b)
        if let hit = cache[key] { return hit }
        if misses.contains(key) || noRoad.contains(key) { return nil }
        // Directions only make sense on land and within driving range.
        guard a.distanceKm(to: b) < 3_000 else { misses.insert(key); return nil }

        let request = MKDirections.Request()
        request.source = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: a.latitude, longitude: a.longitude)))
        request.destination = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: b.latitude, longitude: b.longitude)))
        request.transportType = .automobile
        request.requestsAlternateRoutes = false
        do {
            let response = try await withTimeout(seconds: 8) { try await MKDirections(request: request).calculate() }
            guard let polyline = response.routes.first?.polyline, polyline.pointCount >= 2 else {
                misses.insert(key); return nil
            }
            var coords = [CLLocationCoordinate2D](repeating: .init(), count: polyline.pointCount)
            polyline.getCoordinates(&coords, range: NSRange(location: 0, length: polyline.pointCount))
            let simplified = Self.simplify(coords.map { Coordinate($0.latitude, $0.longitude) }, maxPoints: 300)
            cache[key] = simplified
            save()
            return simplified
        } catch {
            misses.insert(key)
            // "Directions not available" means there's no way to drive it (an island hop);
            // a timeout or no signal says nothing, so only this is remembered.
            if Self.isNoRoad(error) {
                noRoad.insert(key)
                if let data = try? JSONEncoder().encode(noRoad) { try? data.write(to: noRoadURL, options: .atomic) }
            }
            return nil
        }
    }

    /// Apple reports "no road" as directionsNotFound, or (as seen for Honolulu → Maui) as a
    /// server error whose details say NOT_REACHABLE (GEO error -7).
    static func isNoRoad(_ error: Error) -> Bool {
        if let e = error as? MKError, e.code == .directionsNotFound { return true }
        let info = (error as NSError).userInfo
        if info["MKErrorGEOError"] as? Int == -7 { return true }
        return String(describing: info["MKErrorDirectionsErrorInfoKey"] ?? "").contains("NOT_REACHABLE")
    }

    private func save() {
        let stored = cache.mapValues { Stored(lat: $0.map(\.latitude), lon: $0.map(\.longitude)) }
        if let data = try? JSONEncoder().encode(stored) { try? data.write(to: fileURL, options: .atomic) }
    }

    /// Keeps evenly spaced points by distance so curves survive and long straights don't
    /// waste vertices.
    static func simplify(_ pts: [Coordinate], maxPoints: Int) -> [Coordinate] {
        guard pts.count > maxPoints else { return pts }
        var cum: [Double] = [0]
        for i in 1..<pts.count { cum.append(cum[i - 1] + pts[i - 1].distanceKm(to: pts[i])) }
        let total = cum.last!
        var out: [Coordinate] = [pts[0]]
        var j = 0
        for k in 1..<(maxPoints - 1) {
            let target = total * Double(k) / Double(maxPoints - 1)
            while j < pts.count - 1 && cum[j + 1] < target { j += 1 }
            out.append(pts[j])
        }
        out.append(pts[pts.count - 1])
        return out
    }
}

/// Runs `op`, throwing if it takes longer than `seconds`.
func withTimeout<T: Sendable>(seconds: Double, _ op: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await op() }
        group.addTask {
            try await Task.sleep(for: .seconds(seconds))
            throw CancellationError()
        }
        let result = try await group.next()!
        group.cancelAll()
        return result
    }
}
