import Foundation
import TripCore

/// A made-up year of travel, run through the real TripEngine. Used for the `-demo` launch
/// argument (screenshots, testing without a photo library) and for offline frame rendering.
enum DemoData {
    struct City { let name: PlaceName; let c: Coordinate }

    static let austin = City(name: PlaceName(city: "Austin", region: "Texas", country: "United States", countryCode: "US"), c: Coordinate(30.2672, -97.7431))
    static let houston = City(name: PlaceName(city: "Houston", region: "Texas", country: "United States", countryCode: "US"), c: Coordinate(29.7604, -95.3698))
    static let newYork = City(name: PlaceName(city: "New York", region: "New York", country: "United States", countryCode: "US"), c: Coordinate(40.7128, -74.0060))
    static let denver = City(name: PlaceName(city: "Denver", region: "Colorado", country: "United States", countryCode: "US"), c: Coordinate(39.7392, -104.9903))
    static let mexicoCity = City(name: PlaceName(city: "Mexico City", region: "CDMX", country: "Mexico", countryCode: "MX"), c: Coordinate(19.4326, -99.1332))
    static let london = City(name: PlaceName(city: "London", region: "England", country: "United Kingdom", countryCode: "GB"), c: Coordinate(51.5072, -0.1276))
    static let paris = City(name: PlaceName(city: "Paris", region: "Île-de-France", country: "France", countryCode: "FR"), c: Coordinate(48.8566, 2.3522))
    static let rome = City(name: PlaceName(city: "Rome", region: "Lazio", country: "Italy", countryCode: "IT"), c: Coordinate(41.9028, 12.4964))
    static let tokyo = City(name: PlaceName(city: "Tokyo", region: "Tokyo", country: "Japan", countryCode: "JP"), c: Coordinate(35.6762, 139.6503))

    static let lisbon = City(name: PlaceName(city: "Lisbon", region: "Lisbon", country: "Portugal", countryCode: "PT"), c: Coordinate(38.7223, -9.1393))

    static let reykjavik = City(name: PlaceName(city: "Reykjavík", region: "Capital Region", country: "Iceland", countryCode: "IS"), c: Coordinate(64.1466, -21.9426))
    static let all = [austin, houston, newYork, denver, mexicoCity, london, paris, rome, tokyo, lisbon, reykjavik]

    static func timeline(year: Int) -> TravelTimeline {
        var tl = TripEngine(calendar: utc).analyze(points(year: year))
        tl.applyNames(names(for: tl))
        return tl
    }

    static var utc: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        return cal
    }

    /// Names each place after the nearest made-up city.
    static func names(for tl: TravelTimeline) -> [Int: PlaceName] {
        var names: [Int: PlaceName] = [:]
        for place in tl.places {
            if let city = all.min(by: { $0.c.distanceKm(to: place.center) < $1.c.distanceKm(to: place.center) }),
               city.c.distanceKm(to: place.center) < 60 {
                names[place.id] = city.name
            }
        }
        return names
    }

    /// - Parameter strays: also add stray photos at home in the middle of two trips (the
    ///   `-demoStrays` testing flag): one too quick to be real (held for review, Mexico City)
    ///   and one believable that splits the Colorado trip (offers "Join").
    static func points(year: Int, strays: Bool = false) -> [PhotoPoint] {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        var points: [PhotoPoint] = []

        func date(_ m: Int, _ d: Int, _ h: Int = 12) -> Date {
            cal.date(from: DateComponents(year: year, month: m, day: d, hour: h))!
        }
        func add(_ c: Coordinate, _ t: Date, altitude: Double? = nil, speed: Double? = nil, label: String = "On the way",
                 make: String = "Apple", model: String = "iPhone 16 Pro") {
            points.append(PhotoPoint(id: "demo\(points.count)|\(label)", date: t, coordinate: c, altitude: altitude, speed: speed,
                                     cameraMake: make, cameraModel: model))
        }
        func stay(_ city: City, _ from: (Int, Int), _ to: (Int, Int)) {
            var day = date(from.0, from.1)
            while day <= date(to.0, to.1) {
                for k in 0..<3 {
                    let j = Double((points.count * 37) % 20) / 1000.0
                    add(Coordinate(city.c.latitude + j, city.c.longitude - j), cal.date(byAdding: .hour, value: -3 + k * 4, to: day)!,
                        label: city.name.city ?? "")
                }
                day = cal.date(byAdding: .day, value: 1, to: day)!
            }
        }

        stay(austin, (1, 2), (2, 12))
        stay(newYork, (2, 13), (2, 17))
        stay(austin, (2, 18), (3, 20))
        add(Coordinate(30.0, -96.6), date(3, 21, 9), speed: 31)       // I-10, road speed
        stay(houston, (3, 21), (3, 23))
        stay(austin, (3, 24), (4, 30))
        stay(mexicoCity, (5, 1), (5, 5))
        stay(austin, (5, 6), (6, 10))
        add(Coordinate(45, -40), date(6, 11, 3), altitude: 10_900, speed: 250)  // window shot
        stay(london, (6, 11), (6, 15))
        add(Coordinate(51.0, 0.9), date(6, 16, 8), speed: 82)          // Eurostar
        add(Coordinate(50.4, 1.8), date(6, 16, 8), speed: 80)
        stay(paris, (6, 16), (6, 19))
        stay(rome, (6, 20), (6, 24))
        stay(austin, (6, 25), (8, 20))
        stay(denver, (8, 21), (8, 25))
        stay(austin, (8, 26), (10, 9))
        // A friend's photo sent over AirDrop: different phone, one shot, in Lisbon an hour after
        // an Austin photo and back by morning. Impossible, so it's left out without asking.
        add(lisbon.c, date(9, 12, 18), label: "Lisbon", make: "samsung", model: "SM-S928B")
        stay(tokyo, (10, 10), (10, 18))
        stay(austin, (10, 19), (11, 2))
        // Another one: a group-chat photo from a friend's Pixel. Also goes to review.
        add(reykjavik.c, date(11, 3, 14), label: "Reykjavík", make: "Google", model: "Pixel 9")
        stay(austin, (11, 4), (12, 15))

        if strays {
            add(mexicoCity.c, date(5, 2, 23), label: "Mexico City")
            add(austin.c, date(5, 3, 3), label: "Austin")
            add(mexicoCity.c, date(5, 3, 6), label: "Mexico City")
            add(austin.c, date(8, 23, 21), label: "Austin")
            points.sort { $0.date < $1.date }
        }
        return points
    }
}
