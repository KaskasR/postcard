import Foundation
import Testing
@testable import TripCore

// MARK: - Synthetic camera roll builder

enum City {
    static let austin = Coordinate(30.2672, -97.7431)
    static let sanAntonio = Coordinate(29.4241, -98.4936)   // 118 km from Austin: local area
    static let houston = Coordinate(29.7604, -95.3698)      // 235 km from Austin: a trip
    static let cupertino = Coordinate(37.3230, -122.0322)
    static let sanFrancisco = Coordinate(37.7749, -122.4194)
    static let carmel = Coordinate(36.5552, -121.9233)
    static let losAngeles = Coordinate(34.0522, -118.2437)
    static let london = Coordinate(51.5072, -0.1276)
    static let paris = Coordinate(48.8566, 2.3522)
    static let frankfurtAirport = Coordinate(50.0379, 8.5622)
    static let rome = Coordinate(41.9028, 12.4964)
    static let tokyo = Coordinate(35.6762, 139.6503)
    static let toronto = Coordinate(43.6532, -79.3832)
    static let vancouver = Coordinate(49.2827, -123.1207)
}

struct Roll {
    var points: [PhotoPoint] = []
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()
    let model = "iPhone 16 Pro"

    func date(_ m: Int, _ d: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: h, minute: min))!
    }

    /// A few photos a day scattered within ~5 km of `c`.
    mutating func stay(_ c: Coordinate, from: (Int, Int), to: (Int, Int), perDay: Int = 3, everyNDays: Int = 1) {
        var day = date(from.0, from.1)
        let end = date(to.0, to.1)
        var n = 0
        while day <= end {
            if n % everyNDays == 0 {
                for k in 0..<perDay {
                    let jitter = Double((points.count * 7919 + k * 104729) % 100) / 100.0 - 0.5
                    let t = cal.date(byAdding: .hour, value: 9 + k * 4, to: cal.startOfDay(for: day))!
                    add(Coordinate(c.latitude + jitter * 0.05, c.longitude - jitter * 0.05), t)
                }
            }
            day = cal.date(byAdding: .day, value: 1, to: day)!
            n += 1
        }
    }

    mutating func add(_ c: Coordinate, _ t: Date, altitude: Double? = nil, speed: Double? = nil,
                      model: String? = nil, albums: Set<String> = [], filename: String? = nil,
                      screenshot: Bool = false) {
        points.append(PhotoPoint(id: "p\(points.count)", date: t, coordinate: c, altitude: altitude, speed: speed,
                                 cameraMake: "Apple", cameraModel: model ?? self.model,
                                 isScreenshot: screenshot, albumNames: albums,
                                 originalFilename: filename ?? "IMG_\(1000 + points.count).HEIC"))
    }

    var engine: TripEngine {
        TripEngine(airports: ListAirportIndex([
            Airport(code: "AUS", name: "Austin-Bergstrom", coordinate: Coordinate(30.1975, -97.6664)),
            Airport(code: "FRA", name: "Frankfurt", coordinate: City.frankfurtAirport),
        ]), calendar: cal)
    }
}

func placeNear(_ tl: TravelTimeline, _ c: Coordinate, km: Double = 40) -> Place? {
    tl.places.first { $0.center.distanceKm(to: c) < km }
}

func legs(_ tl: TravelTimeline, from a: Coordinate, to b: Coordinate) -> [Leg] {
    tl.legs.filter { $0.from.distanceKm(to: a) < 50 && $0.to.distanceKm(to: b) < 50 }
}

// MARK: - Scenarios

@Suite("Trip engine")
struct TripEngineTests {

    @Test("Weekend road trip is a drive and a trip; home stays Austin")
    func weekendDrive() {
        var r = Roll()
        r.stay(City.austin, from: (3, 1), to: (3, 13))
        r.add(Coordinate(30.0, -96.6), r.date(3, 14, 10), speed: 30)  // highway photo
        r.stay(City.houston, from: (3, 14), to: (3, 15))
        r.stay(City.austin, from: (3, 16), to: (3, 31))
        let tl = r.engine.analyze(r.points)

        let home = placeNear(tl, City.austin)!
        #expect(tl.homeByMonth["2026-03"] == home.id)
        let out = legs(tl, from: City.austin, to: City.houston)
        #expect(out.count == 1)
        #expect(out.first?.transport == .drive)
        #expect(tl.trips.count == 1)
        #expect(tl.trips.first?.daysAway == 2)  // photos away on the 14th and 15th
    }

    @Test("Transatlantic flight, Eurostar, flight home")
    func europeTrip() {
        var r = Roll()
        r.stay(City.austin, from: (5, 1), to: (5, 9))
        r.add(Coordinate(45.0, -40.0), r.date(5, 10, 3), altitude: 10_600, speed: 245)  // window shot
        r.stay(City.london, from: (5, 10), to: (5, 14))
        r.add(Coordinate(51.0, 0.9), r.date(5, 15, 7, 30), speed: 82)   // on the train
        r.add(Coordinate(50.4, 1.8), r.date(5, 15, 8, 0), speed: 80)
        r.stay(City.paris, from: (5, 15), to: (5, 18))
        r.stay(City.austin, from: (5, 19), to: (5, 31))
        let tl = r.engine.analyze(r.points)

        #expect(legs(tl, from: City.austin, to: City.london).first?.transport == .flight)
        #expect(legs(tl, from: City.london, to: City.paris).first?.transport == .train)
        #expect(legs(tl, from: City.paris, to: City.austin).first?.transport == .flight)
        #expect(tl.trips.count == 1)
        #expect(tl.stats.flights == 2)
        #expect(tl.stats.longestFlightKm > 7_500)
        // The window shot must not become a "place" in the middle of the Atlantic.
        #expect(placeNear(tl, Coordinate(45.0, -40.0), km: 300) == nil)
    }

    @Test("Layover at Frankfurt shows as its own stop, flights both sides")
    func layover() {
        var r = Roll()
        r.stay(City.austin, from: (6, 1), to: (6, 9))
        r.add(City.frankfurtAirport, r.date(6, 10, 8))
        r.stay(City.rome, from: (6, 10), to: (6, 14))
        r.stay(City.austin, from: (6, 15), to: (6, 30))
        let tl = r.engine.analyze(r.points)

        let fra = placeNear(tl, City.frankfurtAirport)
        #expect(fra != nil)
        let toFra = legs(tl, from: City.austin, to: City.frankfurtAirport).first
        let fraToRome = legs(tl, from: City.frankfurtAirport, to: City.rome).first
        #expect(toFra?.transport == .flight)
        #expect(fraToRome?.transport == .flight)
        #expect(fraToRome?.evidence.contains { $0.contains("FRA") } == true)
        // Same-day neighbour, so not flagged as a suspicious singleton.
        #expect(tl.visits.first { $0.placeID == fra?.id }?.needsReview == false)
    }

    @Test("AirDropped Tokyo photo from a friend's phone is excluded")
    func receivedPhotoOtherDevice() {
        var r = Roll()
        r.stay(City.austin, from: (2, 1), to: (2, 28))
        r.add(City.tokyo, r.date(2, 14, 13), model: "iPhone 15 Pro")
        let tl = r.engine.analyze(r.points)

        let tokyoID = r.points.last!.id
        guard case .excluded(let reasons)? = tl.verdicts[tokyoID] else {
            Issue.record("expected excluded, got \(String(describing: tl.verdicts[tokyoID]))"); return
        }
        #expect(reasons.contains { $0.contains("another device") })
        #expect(reasons.contains { $0.contains("impossible jump") })
        #expect(placeNear(tl, City.tokyo) == nil)
        #expect(tl.trips.isEmpty)
    }

    @Test("Same-model photo from a chat app in a quiet week goes to review, not straight in")
    func receivedPhotoSameDeviceNeedsReview() {
        var r = Roll()
        r.stay(City.austin, from: (4, 1), to: (4, 10))
        // No photos Apr 11-17; a saved WhatsApp photo claims Rome on Apr 14.
        r.add(City.rome, r.date(4, 14, 15), albums: ["WhatsApp"], filename: "IMG-20260414-WA0007.jpg")
        r.stay(City.austin, from: (4, 18), to: (4, 30))
        let tl = r.engine.analyze(r.points)

        let romeVisit = tl.visits.first { $0.center.distanceKm(to: City.rome) < 40 }
        #expect(romeVisit != nil)
        #expect(romeVisit?.needsReview == true)
        // After the user rejects it, the trip disappears.
        let cleaned = r.engine.analyze(r.points, rejectedPhotoIDs: Set(romeVisit!.photoIDs))
        #expect(cleaned.trips.isEmpty)
        #expect(placeNear(cleaned, City.rome) == nil)
    }

    @Test("A confirmed doubtful stop stays in and stops asking, even after other edits")
    func confirmedStopStays() {
        var r = Roll()
        r.stay(City.austin, from: (4, 1), to: (4, 10))
        r.add(City.rome, r.date(4, 14, 15), albums: ["WhatsApp"], filename: "IMG-20260414-WA0007.jpg")
        r.stay(City.austin, from: (4, 18), to: (5, 10))
        r.add(City.tokyo, r.date(5, 14, 15), albums: ["WhatsApp"], filename: "IMG-20260514-WA0001.jpg")
        r.stay(City.austin, from: (5, 18), to: (5, 30))
        let tl = r.engine.analyze(r.points)
        let rome = tl.visits.first { $0.center.distanceKm(to: City.rome) < 40 }!
        let tokyo = tl.visits.first { $0.center.distanceKm(to: City.tokyo) < 40 }!
        #expect(rome.needsReview && tokyo.needsReview)

        // "I was there" on Rome, then "Not me" on Tokyo: Rome must not come back for review.
        let after = r.engine.analyze(r.points, rejectedPhotoIDs: Set(tokyo.photoIDs),
                                     confirmedPhotoIDs: Set(rome.photoIDs))
        let rome2 = after.visits.first { $0.center.distanceKm(to: City.rome) < 40 }
        #expect(rome2 != nil)
        #expect(rome2?.needsReview == false)
        #expect(placeNear(after, City.tokyo) == nil)
        #expect(after.trips.count == 1)
    }

    @Test("Not my trip: the trip, its stops, countries and in-transit photos all disappear; other trips stay")
    func removeTripLeavesNoGhost() {
        var r = Roll()
        r.stay(City.austin, from: (3, 1), to: (3, 13))
        r.stay(City.houston, from: (3, 14), to: (3, 15))
        r.stay(City.austin, from: (3, 16), to: (5, 9))
        r.add(Coordinate(45.0, -40.0), r.date(5, 10, 3), altitude: 10_600, speed: 245)
        r.stay(City.london, from: (5, 10), to: (5, 14))
        r.add(Coordinate(51.0, 0.9), r.date(5, 15, 7, 30), speed: 82)
        r.add(Coordinate(50.4, 1.8), r.date(5, 15, 8, 0), speed: 80)
        r.stay(City.paris, from: (5, 15), to: (5, 18))
        r.stay(City.austin, from: (5, 19), to: (5, 31))
        let tl = r.engine.analyze(r.points)
        #expect(tl.trips.count == 2)
        let europe = tl.trips.first { trip in tl.visits(in: trip).contains { $0.center.distanceKm(to: City.paris) < 40 } }!

        let ids = tl.photoIDsToRemove(trip: europe, points: r.points, homeRadiusKm: r.engine.config.homeRadiusKm)
        let after = r.engine.analyze(r.points, rejectedPhotoIDs: Set(ids))
        #expect(after.trips.count == 1)
        #expect(after.stats.trips == 1)
        #expect(Set(after.usedPlaceIDs).count == 2)   // Austin and Houston only
        #expect(placeNear(after, City.london) == nil && placeNear(after, City.paris) == nil)
        #expect(placeNear(after, City.houston) != nil)
        // No Austin photo was touched.
        let austinIDs = Set(r.points.filter { $0.coordinate.distanceKm(to: City.austin) < 50 }.map(\.id))
        #expect(austinIDs.isDisjoint(with: ids))
    }

    @Test("A transport the user picked survives re-analysis and wins over detection")
    func transportOverride() {
        var r = Roll()
        r.stay(City.austin, from: (3, 1), to: (3, 13))
        r.add(Coordinate(30.0, -96.6), r.date(3, 14, 10), speed: 30)
        r.stay(City.houston, from: (3, 14), to: (3, 15))
        r.stay(City.austin, from: (3, 16), to: (3, 31))
        let tl = r.engine.analyze(r.points)
        let out = legs(tl, from: City.austin, to: City.houston).first!
        #expect(out.transport == .drive)
        #expect(!out.key.isEmpty)

        let edited = r.engine.analyze(r.points, rejectedPhotoIDs: [], transportOverrides: [out.key: .train])
        let out2 = legs(edited, from: City.austin, to: City.houston).first!
        #expect(out2.transport == .train)
        #expect(out2.isUserSet)
        #expect(out2.key == out.key)
        // The way back is untouched.
        #expect(legs(edited, from: City.houston, to: City.austin).first?.transport == .drive)
    }

    @Test("Moving cities mid-year changes home instead of creating a 6-month trip")
    func movedMidYear() {
        var r = Roll()
        r.stay(City.toronto, from: (1, 1), to: (6, 30), perDay: 2, everyNDays: 2)
        r.add(Coordinate(45, -100), r.date(7, 1, 12), altitude: 11_000)
        r.stay(City.vancouver, from: (7, 1), to: (12, 15), perDay: 2, everyNDays: 2)
        let tl = r.engine.analyze(r.points)

        let tor = placeNear(tl, City.toronto)!, van = placeNear(tl, City.vancouver)!
        #expect(tl.homeByMonth["2026-03"] == tor.id)
        #expect(tl.homeByMonth["2026-10"] == van.id)
        #expect(tl.trips.isEmpty)
        #expect(legs(tl, from: City.toronto, to: City.vancouver).first?.transport == .flight)
    }

    @Test("All years: an old holiday with years of no photos around it is its own trip, not home")
    func yearsWithGaps() {
        var r = Roll()
        func at(_ y: Int, _ m: Int, _ d: Int, _ h: Int) -> Date {
            r.cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
        }
        let reykjavik = Coordinate(64.1466, -21.9426)
        for (d, h) in [(8, 10), (8, 15), (9, 11)] { r.add(reykjavik, at(2012, 8, d, h)) }
        r.add(City.tokyo, at(2018, 3, 30, 9))
        let old = Set(r.points.map(\.id))
        r.stay(City.cupertino, from: (1, 1), to: (4, 9))
        r.stay(City.losAngeles, from: (4, 10), to: (4, 13))
        r.stay(City.cupertino, from: (4, 14), to: (12, 15))
        let tl = r.engine.analyze(r.points, confirmedPhotoIDs: old)

        let home = placeNear(tl, City.cupertino)!
        #expect(tl.homeByMonth["2012-08"] == home.id)
        #expect(tl.homeByMonth["2018-03"] == home.id)
        #expect(tl.trips.count == 3)
        let iceland = tl.trips.first!
        #expect(r.cal.component(.year, from: iceland.start) == 2012)
        #expect(r.cal.component(.year, from: iceland.end) == 2012)
        #expect(iceland.daysAway == 2)
        let tokyo = tl.trips[1]
        #expect(r.cal.component(.year, from: tokyo.start) == 2018 && r.cal.component(.year, from: tokyo.end) == 2018)
        #expect(tl.trips[2].daysAway == 4)

        // Before the user answers about the old stops, they are still trips, just doubtful.
        let unanswered = r.engine.analyze(r.points)
        #expect(unanswered.homeByMonth["2012-08"] == home.id)
        #expect(unanswered.trips.contains { r.cal.component(.year, from: $0.start) == 2012 })
    }

    @Test("Phone upgrade mid-year: both devices count as the user's")
    func phoneUpgrade() {
        var r = Roll()
        r.stay(City.austin, from: (1, 1), to: (6, 30), everyNDays: 2)
        let firstHalf = r.points.count
        r.stay(City.austin, from: (7, 1), to: (12, 31), everyNDays: 2)
        for i in 0..<firstHalf { r.points[i].cameraModel = "iPhone 14" }
        let owners = ForeignPhotoScorer().ownerDevices(in: r.points)
        #expect(owners == ["apple|iphone 14", "apple|iphone 16 pro"])
    }

    @Test("Screenshots are excluded; filename heuristics")
    func screenshotsAndFilenames() {
        var r = Roll()
        r.stay(City.austin, from: (1, 1), to: (1, 5))
        r.add(City.austin, r.date(1, 3, 20), screenshot: true)
        let v = ForeignPhotoScorer().score(r.points)
        if case .excluded = v[r.points.last!.id] {} else { Issue.record("screenshot should be excluded") }
        #expect(ForeignPhotoScorer.looksLikeMessagingFilename("IMG-20260101-WA0001.jpg"))
        #expect(ForeignPhotoScorer.looksLikeMessagingFilename("photo_2026-01-01_10-00-00.jpg"))
        #expect(!ForeignPhotoScorer.looksLikeMessagingFilename("IMG_4821.HEIC"))
    }

    @Test("Labels: home shows its city; city abroad")
    func labels() {
        var r = Roll()
        r.stay(City.austin, from: (3, 1), to: (3, 20))
        r.stay(City.paris, from: (3, 22), to: (3, 25))
        r.stay(City.austin, from: (3, 27), to: (3, 31))
        var tl = r.engine.analyze(r.points)
        let aus = placeNear(tl, City.austin)!, par = placeNear(tl, City.paris)!
        tl.applyNames([
            aus.id: PlaceName(city: "Austin", region: "Texas", country: "United States", countryCode: "US"),
            par.id: PlaceName(city: "Paris", region: "Île-de-France", country: "France", countryCode: "FR"),
        ])
        #expect(tl.homeCountryCode == "US")
        // Home always shows its city.
        #expect(tl.label(for: aus.id, homeCountryCode: "US") == "Austin")
        #expect(tl.label(for: par.id, homeCountryCode: "US") == "Paris")
        #expect(tl.stats.countries == ["US", "FR"])
        // Another city in the home state gets its city name, not "Texas" again.
        var r2 = Roll()
        r2.stay(City.austin, from: (3, 1), to: (3, 20))
        r2.stay(City.houston, from: (3, 22), to: (3, 23))
        r2.stay(City.austin, from: (3, 25), to: (3, 31))
        var tl2 = r2.engine.analyze(r2.points)
        let a2 = placeNear(tl2, City.austin)!, hou = placeNear(tl2, City.houston)!
        tl2.applyNames([
            a2.id: PlaceName(city: "Austin", region: "Texas", country: "United States", countryCode: "US"),
            hou.id: PlaceName(city: "Houston", region: "Texas", country: "United States", countryCode: "US"),
        ])
        #expect(tl2.label(for: a2.id, homeCountryCode: "US") == "Austin")
        #expect(tl2.label(for: hou.id, homeCountryCode: "US") == "Houston")
        #expect(tl.places[aus.id].name?.flag == "🇺🇸")
    }
    @Test("Day trips to SF and a Carmel weekend are part of home, not trips")
    func localAreaIsHome() {
        var r = Roll()
        r.stay(City.cupertino, from: (5, 1), to: (5, 9))
        r.stay(City.sanFrancisco, from: (5, 10), to: (5, 10))
        r.stay(City.cupertino, from: (5, 11), to: (5, 15))
        r.stay(City.carmel, from: (5, 16), to: (5, 17))
        r.stay(City.cupertino, from: (5, 18), to: (5, 31))
        let tl = r.engine.analyze(r.points)

        #expect(tl.trips.isEmpty)
        #expect(tl.legs.isEmpty)
        // The whole month is one stay at home.
        let home = tl.homePlaceID
        #expect(tl.visits.count == 1)
        #expect(tl.visits.first?.placeID == home)
        #expect(tl.visits.first?.photoIDs.count == r.points.count)
    }

    @Test("Home photos are split into stays by the trips between them")
    func homeStaysSplitByTrips() {
        var r = Roll()
        r.stay(City.cupertino, from: (1, 1), to: (2, 1))
        r.stay(City.tokyo, from: (2, 2), to: (3, 1))
        r.stay(City.cupertino, from: (3, 2), to: (3, 31))
        r.stay(City.losAngeles, from: (4, 3), to: (4, 6))   // 500 km: a real trip
        r.stay(City.cupertino, from: (4, 7), to: (4, 30))
        let tl = r.engine.analyze(r.points)

        let home = tl.homePlaceID!
        let stays = tl.visits.filter { $0.placeID == home }
        #expect(stays.count == 3)
        #expect(tl.trips.count == 2)
        #expect(legs(tl, from: City.cupertino, to: City.losAngeles).first?.transport == .drive)
    }

    @Test("A smaller local-area radius makes the Carmel weekend a trip again")
    func adjustableRadius() {
        var r = Roll()
        r.stay(City.cupertino, from: (5, 1), to: (5, 15))
        r.stay(City.carmel, from: (5, 16), to: (5, 17))
        r.stay(City.cupertino, from: (5, 18), to: (5, 31))
        var engine = r.engine
        engine.config.homeRadiusKm = 80
        let tl = engine.analyze(r.points)
        #expect(tl.trips.count == 1)
    }
}
