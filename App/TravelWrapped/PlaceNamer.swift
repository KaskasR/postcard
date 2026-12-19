import Foundation
import CoreLocation
import TripCore

/// Names place centroids (one request per *place*, not per photo) with a disk cache.
/// Apple throttles reverse geocoding, so requests run one at a time.
/// A later version can swap this for bundled Natural Earth boundaries and work fully offline.
actor PlaceNamer {
    private let geocoder = CLGeocoder()
    private var cache: [String: PlaceName]
    private let cacheKey = "placeNameCache.v1"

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
            let name = PlaceName(
                city: mark.locality ?? mark.subAdministrativeArea,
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
