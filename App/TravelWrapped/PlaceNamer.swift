import Foundation
import CoreLocation
import TripCore

/// Names place centroids (one request per *place*, not per photo) with a disk cache.
/// Apple throttles reverse geocoding, so requests run one at a time.
/// A later version can swap this for bundled Natural Earth boundaries and work fully offline.
actor PlaceNamer {
    private let geocoder = CLGeocoder()
    private var cache: [String: PlaceName]
    private let cacheKey = "placeNameCache.v2"

    init() {
        if let data = UserDefaults.standard.data(forKey: cacheKey),
           let decoded = try? JSONDecoder().decode([String: PlaceName].self, from: data) {
            cache = decoded
        } else {
            cache = [:]
        }
    }

    func names(for places: [Place]) async -> [Int: PlaceName] {
        var out: [Int: PlaceName] = [:]
        for place in places {
            let key = String(format: "%.2f,%.2f", place.center.latitude, place.center.longitude)
            if let hit = cache[key] { out[place.id] = hit; continue }
            let loc = CLLocation(latitude: place.center.latitude, longitude: place.center.longitude)
            guard let mark = try? await geocoder.reverseGeocodeLocation(loc).first else { continue }
            let local = mark.locality ?? mark.subAdministrativeArea
            let name = PlaceName(
                // "Suginami" -> "Tokyo", "Cuauhtémoc" -> "Mexico City", "Brooklyn" -> "New York City".
                city: Self.metro(near: place.center, countryCode: mark.isoCountryCode) ?? local,
                region: Self.expandRegion(mark.administrativeArea, country: mark.isoCountryCode),
                country: mark.country,
                countryCode: mark.isoCountryCode
            )
            cache[key] = name
            out[place.id] = name
            try? await Task.sleep(for: .milliseconds(250))
        }
        if let data = try? JSONEncoder().encode(cache) { UserDefaults.standard.set(data, forKey: cacheKey) }
        return out
    }

    struct City { let name: String; let center: Coordinate; let population: Double; let countryCode: String }

    /// Major cities (population 300k+) from GeoNames, bundled as Resources/cities.json.
    static let cities: [City] = {
        guard let url = Bundle.main.url(forResource: "cities", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [[Any]] else { return [] }
        return rows.compactMap { r in
            guard r.count == 5, let n = r[0] as? String, let lat = (r[1] as? NSNumber)?.doubleValue,
                  let lon = (r[2] as? NSNumber)?.doubleValue, let pop = (r[3] as? NSNumber)?.doubleValue,
                  let cc = r[4] as? String else { return nil }
            return City(name: n, center: Coordinate(lat, lon), population: pop, countryCode: cc)
        }
    }()

    /// The big city a point belongs to, if it is inside one's metro area. Bigger cities
    /// reach further (8 km at 300k people, ~23 km at 10M); among those in reach, a
    /// nearby city beats a far bigger one (Yokohama stays Yokohama, not Tokyo).
    static func metro(near c: Coordinate, countryCode: String?) -> String? {
        var best: (name: String, score: Double)?
        for city in cities where countryCode == nil || city.countryCode == countryCode {
            let d = city.center.distanceKm(to: c)
            let reach = 8 + 10 * log10(city.population / 300_000)
            guard d <= reach else { continue }
            let score = city.population / pow(d + 2, 2)
            if best == nil || score > best!.score { best = (city.name, score) }
        }
        return best?.name
    }

    /// The geocoder often returns "TX"; the video should say "Texas".
    static func expandRegion(_ region: String?, country: String?) -> String? {
        guard let region, country == "US", let full = usStates[region.uppercased()] else { return region }
        return full
    }

    static let usStates: [String: String] = [
        "AL": "Alabama", "AK": "Alaska", "AZ": "Arizona", "AR": "Arkansas", "CA": "California",
        "CO": "Colorado", "CT": "Connecticut", "DE": "Delaware", "FL": "Florida", "GA": "Georgia",
        "HI": "Hawaii", "ID": "Idaho", "IL": "Illinois", "IN": "Indiana", "IA": "Iowa",
        "KS": "Kansas", "KY": "Kentucky", "LA": "Louisiana", "ME": "Maine", "MD": "Maryland",
        "MA": "Massachusetts", "MI": "Michigan", "MN": "Minnesota", "MS": "Mississippi", "MO": "Missouri",
        "MT": "Montana", "NE": "Nebraska", "NV": "Nevada", "NH": "New Hampshire", "NJ": "New Jersey",
        "NM": "New Mexico", "NY": "New York", "NC": "North Carolina", "ND": "North Dakota", "OH": "Ohio",
        "OK": "Oklahoma", "OR": "Oregon", "PA": "Pennsylvania", "RI": "Rhode Island", "SC": "South Carolina",
        "SD": "South Dakota", "TN": "Tennessee", "TX": "Texas", "UT": "Utah", "VT": "Vermont",
        "VA": "Virginia", "WA": "Washington", "WV": "West Virginia", "WI": "Wisconsin", "WY": "Wyoming",
        "DC": "Washington, D.C.",
    ]
}
