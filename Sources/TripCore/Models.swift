import Foundation

// MARK: - Geometry

public struct Coordinate: Sendable, Hashable, Codable {
    public var latitude: Double
    public var longitude: Double

    public init(_ latitude: Double, _ longitude: Double) {
        self.latitude = latitude
        self.longitude = longitude
    }

    /// Great-circle distance in kilometres (haversine).
    public func distanceKm(to other: Coordinate) -> Double {
        let r = 6371.0088
        let φ1 = latitude * .pi / 180, φ2 = other.latitude * .pi / 180
        let dφ = φ2 - φ1
        let dλ = (other.longitude - longitude) * .pi / 180
        let a = sin(dφ / 2) * sin(dφ / 2) + cos(φ1) * cos(φ2) * sin(dλ / 2) * sin(dλ / 2)
        return 2 * r * atan2(sqrt(a), sqrt(1 - a))
    }

    /// Mean of coordinates on the unit sphere (safe across the antimeridian).
    public static func centroid(of coords: [Coordinate]) -> Coordinate {
        precondition(!coords.isEmpty)
        var x = 0.0, y = 0.0, z = 0.0
        for c in coords {
            let φ = c.latitude * .pi / 180, λ = c.longitude * .pi / 180
            x += cos(φ) * cos(λ); y += cos(φ) * sin(λ); z += sin(φ)
        }
        let n = Double(coords.count)
        x /= n; y /= n; z /= n
        let λ = atan2(y, x), φ = atan2(z, sqrt(x * x + y * y))
        return Coordinate(φ * 180 / .pi, λ * 180 / .pi)
    }
}

// MARK: - Input

/// One geotagged photo, reduced to the metadata the engine needs.
/// On iOS this is built from a `PHAsset` (location, altitude, speed, date, subtypes)
/// plus EXIF Make/Model when it has been read.
public struct PhotoPoint: Sendable, Hashable, Identifiable, Codable {
    public var id: String
    public var date: Date
    public var coordinate: Coordinate
    /// Metres above sea level, if the device recorded it.
    public var altitude: Double?
    /// Metres per second, if the device recorded it (PHAsset gives -1 when invalid; pass nil).
    public var speed: Double?
    public var cameraMake: String?
    public var cameraModel: String?
    public var isScreenshot: Bool
    /// Asset came from a shared album / shared library rather than the user's own captures.
    public var isFromSharedSource: Bool
    /// Names of albums the asset belongs to (used for "WhatsApp", "Telegram"... hints).
    public var albumNames: Set<String>
    public var originalFilename: String?

    public init(
        id: String, date: Date, coordinate: Coordinate,
        altitude: Double? = nil, speed: Double? = nil,
        cameraMake: String? = nil, cameraModel: String? = nil,
        isScreenshot: Bool = false, isFromSharedSource: Bool = false,
        albumNames: Set<String> = [], originalFilename: String? = nil
    ) {
        self.id = id; self.date = date; self.coordinate = coordinate
        self.altitude = altitude; self.speed = speed
        self.cameraMake = cameraMake; self.cameraModel = cameraModel
        self.isScreenshot = isScreenshot; self.isFromSharedSource = isFromSharedSource
        self.albumNames = albumNames; self.originalFilename = originalFilename
    }

    public var deviceKey: String? {
        guard let model = cameraModel?.trimmingCharacters(in: .whitespaces), !model.isEmpty else { return nil }
        let make = cameraMake?.trimmingCharacters(in: .whitespaces) ?? ""
        return "\(make)|\(model)".lowercased()
    }
}

// MARK: - Output

public enum Transport: String, Sendable, Codable, CaseIterable {
    case flight, train, drive, boat
}

public enum PhotoVerdict: Sendable, Hashable {
    case own
    case needsReview(reasons: [String])
    case excluded(reasons: [String])
}

/// A stay in one place: many photos generalised into one stop.
public struct Visit: Sendable, Hashable, Identifiable {
    public var id: Int
    public var placeID: Int
    public var center: Coordinate
    public var start: Date
    public var end: Date
    public var photoIDs: [String]
    /// True when the user should confirm it (singleton, mostly doubtful photos...).
    public var needsReview: Bool
    public var reviewReasons: [String]
}

/// A distinct location visited one or more times during the year.
public struct Place: Sendable, Hashable, Identifiable {
    public var id: Int
    public var center: Coordinate
    public var name: PlaceName?
}

public struct PlaceName: Sendable, Hashable, Codable {
    public var city: String?
    public var region: String?
    public var country: String?
    public var countryCode: String?

    public init(city: String? = nil, region: String? = nil, country: String? = nil, countryCode: String? = nil) {
        self.city = city; self.region = region; self.country = country; self.countryCode = countryCode
    }

    /// Flag emoji from an ISO 3166-1 alpha-2 code.
    public var flag: String? {
        guard let code = countryCode?.uppercased(), code.count == 2 else { return nil }
        var s = ""
        for u in code.unicodeScalars {
            guard let scalar = Unicode.Scalar(127397 + u.value) else { return nil }
            s.unicodeScalars.append(scalar)
        }
        return s
    }
}

/// Movement between two consecutive visits.
public struct Leg: Sendable, Hashable, Identifiable {
    public var id: Int
    public var fromVisitID: Int
    public var toVisitID: Int
    public var from: Coordinate
    public var to: Coordinate
    public var departure: Date
    public var arrival: Date
    public var distanceKm: Double
    public var transport: Transport
    /// 0...1, how sure the transport guess is.
    public var confidence: Double
    public var evidence: [String]
    /// Stable across re-analysis: last photo of the stop you left > first photo where you arrived.
    public var key: String = ""
    /// The user picked this transport themselves.
    public var isUserSet = false
}

/// Days spent away from home, with the visits and legs inside.
public struct Trip: Sendable, Hashable, Identifiable {
    public var id: Int
    public var start: Date
    public var end: Date
    public var visitIDs: [Int]
    public var legIDs: [Int]
    public var daysAway: Int
}

public struct YearStats: Sendable, Hashable {
    public var countries: Set<String>
    public var placesVisited: Int
    public var trips: Int
    public var flights: Int
    public var kmFlown: Double
    public var kmDriven: Double
    public var kmByTrain: Double
    public var longestFlightKm: Double
    public var daysAway: Int
}

public struct TravelTimeline: Sendable {
    public var verdicts: [String: PhotoVerdict]
    public var places: [Place]
    public var visits: [Visit]
    public var legs: [Leg]
    public var trips: [Trip]
    /// Home place per month (1...12) of the analysed period, keyed by "yyyy-MM".
    public var homeByMonth: [String: Int]
    public var stats: YearStats

    public func place(_ id: Int) -> Place? { places.first { $0.id == id } }
    public func visit(_ id: Int) -> Visit? { visits.first { $0.id == id } }
}
