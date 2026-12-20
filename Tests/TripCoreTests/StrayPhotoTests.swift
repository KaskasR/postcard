import Foundation
import Testing
@testable import TripCore

// A friend's photo (AirDropped, sent in a chat) with a place and a date in the middle of
// your trip, and the ways it can bend the trip: split it, add a stop, stretch it.

extension City {
    static let sanJose = Coordinate(37.3382, -121.8863)
    static let kyoto = Coordinate(35.0116, 135.7681)
    static let hiroshima = Coordinate(34.3853, 132.4553)
}

extension Roll {
    /// Home in San Jose, ten days in Japan (Tokyo Jun 1–4, Kyoto 5–7, Hiroshima 8–10), home again.
    static func japan(perDay: Int = 3) -> Roll {
        var r = Roll()
        r.stay(City.sanJose, from: (4, 1), to: (5, 31), perDay: perDay)
        r.stay(City.tokyo, from: (6, 1), to: (6, 4), perDay: perDay)
        r.stay(City.kyoto, from: (6, 5), to: (6, 7), perDay: perDay)
        r.stay(City.hiroshima, from: (6, 8), to: (6, 10), perDay: perDay)
        r.stay(City.sanJose, from: (6, 11), to: (7, 31), perDay: perDay)
        return r
    }

    /// Adds a photo that isn't the user's and returns its id. `model: nil` = no EXIF.
    mutating func stray(_ c: Coordinate, _ t: Date, model: String? = "iPhone 16 Pro") -> String {
        add(c, t)
        points[points.count - 1].cameraModel = model
        if model == nil { points[points.count - 1].cameraMake = nil }
        return points.last!.id
    }
}

/// The trip that has a stop near `c`.
func trip(_ tl: TravelTimeline, near c: Coordinate) -> Trip? {
    tl.trips.first { t in tl.visits(in: t).contains { $0.center.distanceKm(to: c) < 40 } }
}

/// Exactly one Japan trip, Tokyo → Kyoto → Hiroshima, flown there and back, ten days, with
/// nothing else in it or around it.
func expectOneJapanTrip(_ tl: TravelTimeline, sourceLocation: SourceLocation = #_sourceLocation) {
    #expect(tl.trips.count == 1, "trips: \(tl.trips.count)", sourceLocation: sourceLocation)
    guard let t = tl.trips.first else { return }
    let stops = tl.visits(in: t).map(\.center)
    #expect(stops.count == 3, sourceLocation: sourceLocation)
    for (stop, city) in zip(stops, [City.tokyo, City.kyoto, City.hiroshima]) {
        #expect(stop.distanceKm(to: city) < 40, sourceLocation: sourceLocation)
    }
    #expect(t.legIDs.count == 4 && tl.legs.count == 4, sourceLocation: sourceLocation)
    #expect(tl.stats.flights == 2, sourceLocation: sourceLocation)
    #expect(t.daysAway == 10, sourceLocation: sourceLocation)
    #expect(tl.stats.daysAway == 10, sourceLocation: sourceLocation)
    #expect(tl.heldVisits(in: t).isEmpty, sourceLocation: sourceLocation)
    // No blip at home or anywhere else during the trip.
    #expect(!tl.visits.contains { $0.start > t.start && $0.end < t.end && !t.visitIDs.contains($0.id) },
            sourceLocation: sourceLocation)
}

@Suite("Stray photos and trip edits")
struct StrayPhotoTests {

    @Test("A friend's photo mid-trip (home, local area, elsewhere in California, a third country, other camera, no EXIF) never splits the trip",
          arguments: [
            ("home", City.sanJose, "iPhone 16 Pro"),
            ("local area", City.sanFrancisco, "iPhone 16 Pro"),
            ("LA", City.losAngeles, "iPhone 16 Pro"),
            ("Paris", City.paris, "iPhone 16 Pro"),
            ("home, other camera", City.sanJose, "Pixel 8"),
            ("home, no EXIF", City.sanJose, nil),
          ] as [(String, Coordinate, String?)])
    func strayMidTrip(_ name: String, _ place: Coordinate, _ model: String?) {
        // Evening, Kyoto: last photo 17:00, next one 09:00. The overnight gap used to hide it.
        for hour in [15, 21] {
            var r = Roll.japan()
            let id = r.stray(place, r.date(6, 6, hour), model: model)
            let tl = r.engine.analyze(r.points)
            guard case .excluded(let reasons)? = tl.verdicts[id] else {
                Issue.record("\(name) at \(hour):00: expected excluded, got \(String(describing: tl.verdicts[id]))"); continue
            }
            #expect(reasons.contains { $0.contains("impossible jump") })
            expectOneJapanTrip(tl)
            // Removing it by hand (as if it hadn't been caught) gives the same single trip.
            expectOneJapanTrip(r.engine.analyze(r.points, rejectedPhotoIDs: [id]))
        }
    }

    @Test("Several strays in a row, and a duplicate, are all caught")
    func strayRunAndDuplicate() {
        var r = Roll.japan()
        let ids = [r.stray(City.sanJose, r.date(6, 6, 21)), r.stray(City.sanJose, r.date(6, 6, 21, 5)),
                   r.stray(City.sanFrancisco, r.date(6, 6, 21, 10)), r.stray(City.sanFrancisco, r.date(6, 6, 21, 10))]
        let tl = r.engine.analyze(r.points)
        for id in ids {
            if case .excluded? = tl.verdicts[id] {} else { Issue.record("\(id) not excluded: \(String(describing: tl.verdicts[id]))") }
        }
        expectOneJapanTrip(tl)
    }

    @Test("Strays at the very start or end of a trip don't add a stop or stretch it")
    func strayAtTripEdges() {
        var r = Roll.japan()
        let before = r.stray(City.paris, r.date(5, 31, 21))     // home 17:00, Tokyo 09:00 next day
        let after = r.stray(City.london, r.date(6, 10, 21))     // Hiroshima 17:00, home 09:00 next day
        let tl = r.engine.analyze(r.points)
        if case .excluded? = tl.verdicts[before] {} else { Issue.record("start stray kept") }
        if case .excluded? = tl.verdicts[after] {} else { Issue.record("end stray kept") }
        expectOneJapanTrip(tl)
        #expect(placeNear(tl, City.paris) == nil && placeNear(tl, City.london) == nil)
    }

    @Test("A possible but unlikely hop home mid-trip is held for review and doesn't split the trip; Not me and I was there both work")
    func heldHomeBlip() {
        // One photo a day, at noon: home at midnight and back for noon is just about flyable.
        var r = Roll.japan(perDay: 1)
        let id = r.stray(City.sanJose, r.date(6, 6, 0))
        let tl = r.engine.analyze(r.points)
        #expect(tl.verdicts[id] == .own)
        #expect(tl.trips.count == 1)
        let t = tl.trips[0]
        let held = tl.heldVisits(in: t)
        #expect(held.map(\.photoIDs) == [[id]])
        #expect(held.first?.needsReview == true)
        #expect(held.first?.placeID == tl.homePlaceID)
        // Kyoto either side of it is one stop, and there are no Kyoto → home → Kyoto flights.
        #expect(tl.visits(in: t).count == 3)
        #expect(tl.legs.count == 4 && tl.stats.flights == 2)
        #expect(t.daysAway == 10)

        // "Not me": the same single trip, nothing held.
        let rejected = r.engine.analyze(r.points, rejectedPhotoIDs: [id])
        #expect(rejected.trips.count == 1)
        #expect(rejected.heldVisits(in: rejected.trips[0]).isEmpty)
        #expect(rejected.legs.map(\.key) == tl.legs.map(\.key))   // transport choices still apply

        // "I was there": the user really went home, so it's two trips.
        let confirmed = r.engine.analyze(r.points, confirmedPhotoIDs: [id])
        #expect(confirmed.trips.count == 2)
        #expect(confirmed.visits.first { $0.photoIDs == [id] }?.needsReview == false)
    }

    @Test("A possible but unlikely hop to LA mid-trip is asked about; removing the stop rejoins Kyoto")
    func awayBlipStop() {
        var r = Roll.japan(perDay: 1)
        let id = r.stray(City.losAngeles, r.date(6, 6, 0))
        let tl = r.engine.analyze(r.points)
        #expect(tl.trips.count == 1)
        let la = tl.visits.first { $0.photoIDs == [id] }
        #expect(la?.needsReview == true)
        #expect(la.map { v in tl.trips[0].visitIDs.contains(v.id) } == true)   // shown as a stop
        let after = r.engine.analyze(r.points, rejectedPhotoIDs: [id])
        #expect(after.trips.count == 1 && after.visits(in: after.trips[0]).count == 3)
        #expect(after.legs.count == 4 && placeNear(after, City.losAngeles) == nil)
    }

    @Test("Real side trips and layovers in the middle of a trip are not flagged")
    func realDayTripMidTrip() {
        var r = Roll()
        r.stay(City.sanJose, from: (4, 1), to: (5, 31))
        r.stay(City.london, from: (6, 1), to: (6, 3))
        r.add(City.frankfurtAirport, r.date(6, 4, 8))                     // layover on the way
        r.stay(City.rome, from: (6, 4), to: (6, 6))
        r.add(City.rome, r.date(6, 7, 7))
        r.add(Coordinate(43.7696, 11.2558), r.date(6, 7, 13))             // Florence day trip, one photo
        r.add(City.rome, r.date(6, 7, 21))
        r.stay(City.rome, from: (6, 8), to: (6, 9))
        r.stay(City.sanJose, from: (6, 10), to: (7, 31))
        let tl = r.engine.analyze(r.points)
        #expect(tl.verdicts.values.allSatisfy { $0 == .own })
        #expect(tl.visits.allSatisfy { !$0.needsReview })
        #expect(tl.trips.count == 1)
        #expect(tl.visits(in: tl.trips[0]).count == 5)   // London, Frankfurt, Rome, Florence, Rome
    }

    @Test("Home photos that do split a trip: Join with next trip, and Not my trip on one half keeps the other")
    func splitTripJoinAndRemoveHalf() {
        // Six photos at home over two days, mid-trip: believable, so the engine splits the trip.
        var r = Roll()
        r.stay(City.sanJose, from: (4, 1), to: (5, 31))
        r.stay(City.tokyo, from: (6, 1), to: (6, 4))
        r.stay(City.sanJose, from: (6, 5), to: (6, 6))
        r.stay(City.kyoto, from: (6, 7), to: (6, 8))
        r.stay(City.hiroshima, from: (6, 9), to: (6, 10))
        r.stay(City.sanJose, from: (6, 11), to: (7, 31))
        let tl = r.engine.analyze(r.points)
        #expect(tl.trips.count == 2)
        let first = trip(tl, near: City.tokyo)!, second = trip(tl, near: City.kyoto)!

        // Join: the stay home between them is offered, removing it makes one trip.
        let stay = tl.homeStay(after: first)
        #expect(stay?.placeID == tl.homePlaceID && stay?.photoIDs.count == 6)
        #expect(tl.homeStay(after: second) == nil)        // no next trip
        #expect(tl.homeStay(after: first, maxDays: 1) == nil)  // too long a stay to offer
        let joined = r.engine.analyze(r.points, rejectedPhotoIDs: Set(stay!.photoIDs))
        #expect(joined.trips.count == 1)
        #expect(joined.visits(in: joined.trips[0]).count == 3)
        #expect(legs(joined, from: City.tokyo, to: City.kyoto).first?.transport != nil)
        #expect(legs(joined, from: City.tokyo, to: City.sanJose).isEmpty)

        // Not my trip on the Tokyo half: the Kyoto–Hiroshima half is untouched.
        let ids = tl.photoIDsToRemove(trip: first, points: r.points, homeRadiusKm: r.engine.config.homeRadiusKm)
        let kept = Set(tl.visits(in: second).flatMap(\.photoIDs))
        #expect(kept.isDisjoint(with: ids))
        let after = r.engine.analyze(r.points, rejectedPhotoIDs: Set(ids))
        #expect(after.trips.count == 1)
        #expect(trip(after, near: City.kyoto) != nil && placeNear(after, City.tokyo) == nil)
    }

    @Test("Removing a middle stop reconnects the legs; restoring it gives back the exact same trip")
    func removeMiddleStopAndRestore() {
        var r = Roll.japan()
        let tl = r.engine.analyze(r.points)
        let out = legs(tl, from: City.sanJose, to: City.tokyo).first!
        let overrides = [out.key: Transport.flight, legs(tl, from: City.kyoto, to: City.hiroshima).first!.key: .train]
        let before = r.engine.analyze(r.points, transportOverrides: overrides)
        let kyoto = before.visits.first { $0.center.distanceKm(to: City.kyoto) < 40 }!

        let removed = r.engine.analyze(r.points, rejectedPhotoIDs: Set(kyoto.photoIDs), transportOverrides: overrides)
        #expect(removed.trips.count == 1)
        #expect(removed.visits(in: removed.trips[0]).count == 2)
        #expect(removed.legs.count == 3)
        #expect(legs(removed, from: City.tokyo, to: City.hiroshima).count == 1)
        #expect(!removed.legs.contains { $0.from.distanceKm(to: City.kyoto) < 40 || $0.to.distanceKm(to: City.kyoto) < 40 })
        #expect(legs(removed, from: City.sanJose, to: City.tokyo).first?.isUserSet == true)  // untouched leg keeps its choice
        #expect(removed.trips[0].daysAway == 10)

        // Restore (the app also marks restored photos as confirmed).
        let restored = r.engine.analyze(r.points, confirmedPhotoIDs: Set(kyoto.photoIDs), transportOverrides: overrides)
        #expect(restored.trips == before.trips)
        #expect(restored.legs == before.legs)
        #expect(restored.stats == before.stats)
    }

    @Test("Removing the only stop of a trip leaves no trip behind")
    func removeOnlyStop() {
        var r = Roll()
        r.stay(City.sanJose, from: (4, 1), to: (4, 30))
        r.stay(City.losAngeles, from: (5, 1), to: (5, 3))
        r.stay(City.sanJose, from: (5, 4), to: (5, 31))
        let tl = r.engine.analyze(r.points)
        let la = tl.visits(in: tl.trips[0]).first!
        let after = r.engine.analyze(r.points, rejectedPhotoIDs: Set(la.photoIDs))
        #expect(after.trips.isEmpty && after.legs.isEmpty && after.visits.count == 1)
    }

    @Test("Not my trip, then restore: an already-excluded stray isn't swept in and brought back")
    func restoreTripKeepsStrayOut() {
        var r = Roll.japan()
        let stray = r.stray(City.paris, r.date(6, 6, 21))
        let tl = r.engine.analyze(r.points)
        let japan = tl.trips[0]
        let ids = tl.photoIDsToRemove(trip: japan, points: r.points, homeRadiusKm: r.engine.config.homeRadiusKm)
        #expect(!ids.contains(stray))
        #expect(r.engine.analyze(r.points, rejectedPhotoIDs: Set(ids)).trips.isEmpty)
        let restored = r.engine.analyze(r.points, confirmedPhotoIDs: Set(ids))
        expectOneJapanTrip(restored)
        #expect(placeNear(restored, City.paris) == nil)
    }

    @Test("Confirming a photo and then removing it: removal wins")
    func confirmThenRemove() {
        var r = Roll.japan()
        let tl = r.engine.analyze(r.points)
        let kyoto = tl.visits.first { $0.center.distanceKm(to: City.kyoto) < 40 }!
        let after = r.engine.analyze(r.points, rejectedPhotoIDs: Set(kyoto.photoIDs), confirmedPhotoIDs: Set(kyoto.photoIDs))
        #expect(placeNear(after, City.kyoto) == nil)
        #expect(after.trips.count == 1)
    }

    @Test("A trip over New Year: each year's half starts and ends at its own stops")
    func newYear() {
        var end = Roll()
        end.stay(City.sanJose, from: (12, 1), to: (12, 27))
        end.stay(City.tokyo, from: (12, 28), to: (12, 31))
        let a = end.engine.analyze(end.points)
        #expect(a.trips.count == 1)
        #expect(a.trips[0].start < end.date(12, 28, 9))           // left home on the 27th/28th
        #expect(a.trips[0].end == end.date(12, 31, 17))           // last photo, not the arrival in Tokyo
        #expect(a.trips[0].daysAway == 4)

        var start = Roll()
        start.stay(City.tokyo, from: (1, 1), to: (1, 4))
        start.stay(City.sanJose, from: (1, 5), to: (1, 31))
        let b = start.engine.analyze(start.points)
        #expect(b.trips.count == 1)
        #expect(b.trips[0].start == start.date(1, 1, 9))          // first photo, not the flight home
        #expect(b.trips[0].end > start.date(1, 4, 17))
        #expect(b.trips[0].daysAway == 4)
    }

    @Test("Flying east over the date line (Tokyo evening to California morning, same date) is a normal flight home")
    func dateLine() {
        var r = Roll()
        r.stay(City.sanJose, from: (5, 1), to: (5, 31))
        r.stay(City.tokyo, from: (6, 1), to: (6, 9))
        r.add(City.tokyo, r.date(6, 10, 6))        // 15:00 in Tokyo
        r.add(City.sanJose, r.date(6, 10, 17))     // 10:00 in California, same calendar date
        r.stay(City.sanJose, from: (6, 11), to: (6, 30))
        let tl = r.engine.analyze(r.points)
        #expect(tl.verdicts.values.allSatisfy { $0 == .own })
        let home = legs(tl, from: City.tokyo, to: City.sanJose).first
        #expect(home?.transport == .flight)
        #expect(home.map { $0.arrival > $0.departure } == true)
        #expect(tl.trips.count == 1 && tl.trips[0].daysAway == 10)
    }
}
