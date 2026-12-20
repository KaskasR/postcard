import Foundation

/// Optional airport lookup (for example backed by the OurAirports dataset).
public protocol AirportIndex: Sendable {
    /// Nearest airport within `radiusKm`, if any.
    func airport(near c: Coordinate, radiusKm: Double) -> Airport?
}

public struct Airport: Sendable, Hashable, Codable {
    public var code: String
    public var name: String
    public var coordinate: Coordinate
    public init(code: String, name: String, coordinate: Coordinate) {
        self.code = code; self.name = name; self.coordinate = coordinate
    }
}

/// Simple in-memory airport index; fine for a few thousand airports.
public struct ListAirportIndex: AirportIndex {
    public var airports: [Airport]
    public init(_ airports: [Airport]) { self.airports = airports }
    public func airport(near c: Coordinate, radiusKm: Double) -> Airport? {
        airports
            .map { ($0, $0.coordinate.distanceKm(to: c)) }
            .filter { $0.1 <= radiusKm }
            .min { $0.1 < $1.1 }?.0
    }
}

/// Turns a year of photo points into visits, places, legs (with transport) and trips.
public struct TripEngine: Sendable {
    public struct Config: Sendable {
        /// Photos within this distance of the running visit centre join the visit (city scale).
        public var visitRadiusKm = 30.0
        /// Visits to the same area across the year collapse into one place.
        public var placeMergeRadiusKm = 50.0
        /// Moves shorter than this are local and do not become legs.
        public var minLegKm = 60.0
        /// Your "local area": anything within this distance of home (day trips to the city,
        /// a weekend at the coast) counts as being home, not as travel. User-adjustable.
        public var homeRadiusKm = 200.0
        /// A lone photo further than this from the stops around it is suspicious.
        public var singletonDistanceKm = 100.0
        /// In-air evidence from a single photo.
        public var flightAltitudeM = 3000.0
        public var flightSpeedMps = 100.0  // 360 km/h: faster than any normal train
        public var driveSpeedRangeMps: ClosedRange<Double> = 8...40
        public var trainSpeedRangeMps: ClosedRange<Double> = 41...99
        /// Average door-to-door speed no car keeps up.
        public var flightImpliedSpeedKmh = 150.0
        public var alwaysFlightKm = 800.0
        public var alwaysDriveKm = 500.0
        public var airportRadiusKm = 4.0
        /// Longer than this with no photos, where you were is unknown: no place is carried
        /// across the gap and a trip ends at it (libraries spanning many years have such gaps).
        public var maxGapDays = 30.0
        /// A month with photos on fewer days than this is too thin to say where home was: it
        /// takes home from the nearest well-photographed month (so an old year holding only
        /// holiday photos still reads as a trip).
        public var minHomeEvidenceDays = 4
        public init() {}
    }

    public var config: Config
    public var scorer: ForeignPhotoScorer
    public var airports: AirportIndex?
    public var calendar: Calendar

    public init(config: Config = Config(), scorer: ForeignPhotoScorer = ForeignPhotoScorer(),
                airports: AirportIndex? = nil, calendar: Calendar = .current) {
        self.config = config; self.scorer = scorer; self.airports = airports; self.calendar = calendar
    }

    // MARK: Pipeline

    /// - Parameters:
    ///   - rejectedPhotoIDs: photos the user said are not theirs ("Not me").
    ///   - confirmedPhotoIDs: photos the user vouched for ("I was there"); never flagged again.
    ///   - transportOverrides: the user's own choice of transport, keyed by `Leg.key`.
    public func analyze(_ input: [PhotoPoint], rejectedPhotoIDs: Set<String> = [],
                        confirmedPhotoIDs: Set<String> = [],
                        transportOverrides: [String: Transport] = [:]) -> TravelTimeline {
        var verdicts = scorer.score(input)
        for id in confirmedPhotoIDs where verdicts[id] != nil { verdicts[id] = .own }
        var usable = input.filter {
            if rejectedPhotoIDs.contains($0.id) { return false }
            if case .excluded = verdicts[$0.id] { return false }
            return true
        }.sorted { $0.date < $1.date }

        // Transit photos (plane window, highway) are evidence about legs, not stays.
        let transit = usable.filter { isInAir($0) || isMovingFast($0) }
        let transitIDs = Set(transit.map(\.id))
        usable.removeAll { transitIDs.contains($0.id) }

        var visits = clusterVisits(usable, verdicts: verdicts)
        let places = mergePlaces(&visits)
        flagSingletons(&visits, confirmed: confirmedPhotoIDs)
        let homeByMonth = homes(visits: visits, places: places)
        absorbLocalArea(&visits, places: places, homeByMonth: homeByMonth)
        let detours = flagDetours(&visits, confirmed: confirmedPhotoIDs)
        // A doubtful detour home in the middle of a trip waits for the user's answer instead
        // of splitting the trip in two: it stays in `visits` (so it can be reviewed) but out of
        // the route, and the stops either side of it join up again.
        let held = visits.filter { detours.contains($0.id) && $0.placeID == homeByMonth[monthKey($0.start)] }
        let route = joinBackToBack(visits.filter { v in !held.contains { $0.id == v.id } })
        visits = (route + held).sorted { $0.start < $1.start }
        var legs = buildLegs(visits: route, places: places, transit: transit)
        for i in legs.indices {
            if let t = transportOverrides[legs[i].key] {
                legs[i].transport = t; legs[i].confidence = 1; legs[i].isUserSet = true
            }
        }
        let trips = buildTrips(visits: route, legs: legs, places: places, homeByMonth: homeByMonth)
        let stats = summarize(visits: visits, places: places, legs: legs, trips: trips, homeByMonth: homeByMonth)
        return TravelTimeline(verdicts: verdicts, places: places, visits: visits, legs: legs,
                              trips: trips, homeByMonth: homeByMonth, stats: stats)
    }

    // MARK: Visits

    func isInAir(_ p: PhotoPoint) -> Bool {
        if let alt = p.altitude, alt >= config.flightAltitudeM { return true }
        if let s = p.speed, s >= config.flightSpeedMps { return true }
        return false
    }

    func isMovingFast(_ p: PhotoPoint) -> Bool {
        guard let s = p.speed else { return false }
        return config.driveSpeedRangeMps.contains(s) || config.trainSpeedRangeMps.contains(s)
    }

    /// Sequential stay clustering: walk photos in time order, keep extending the current
    /// visit while photos stay within `visitRadiusKm` of its running centre.
    func clusterVisits(_ points: [PhotoPoint], verdicts: [String: PhotoVerdict]) -> [Visit] {
        var visits: [Visit] = []
        var current: [PhotoPoint] = []
        var center = Coordinate(0, 0)

        func close() {
            guard !current.isEmpty else { return }
            let doubtful = current.filter { if case .needsReview = verdicts[$0.id] { return true }; return false }
            var reasons: [String] = []
            if Double(doubtful.count) / Double(current.count) > 0.5 {
                // Say why, using the most common per-photo reasons.
                var counts: [String: Int] = [:]
                for p in doubtful {
                    if case .needsReview(let r) = verdicts[p.id] { for x in r { counts[x, default: 0] += 1 } }
                }
                let top = counts.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }.prefix(2).map(\.key)
                reasons = top.isEmpty ? ["most photos here may not be yours"] : top
            }
            visits.append(Visit(id: visits.count, placeID: -1, center: center,
                                start: current.first!.date, end: current.last!.date,
                                photoIDs: current.map(\.id), needsReview: !reasons.isEmpty,
                                reviewReasons: reasons))
            current = []
        }

        for p in points {
            if current.isEmpty || center.distanceKm(to: p.coordinate) <= config.visitRadiusKm {
                current.append(p)
                center = Coordinate.centroid(of: current.map(\.coordinate))
            } else {
                close()
                current = [p]
                center = p.coordinate
            }
        }
        close()
        return visits
    }

    /// Greedy merge of visit centres into places (largest visits seed places first).
    func mergePlaces(_ visits: inout [Visit]) -> [Place] {
        var places: [Place] = []
        var members: [[Int]] = []
        let order = visits.indices.sorted { visits[$0].photoIDs.count > visits[$1].photoIDs.count }
        for i in order {
            if let p = places.firstIndex(where: { $0.center.distanceKm(to: visits[i].center) <= config.placeMergeRadiusKm }) {
                members[p].append(i)
            } else {
                places.append(Place(id: places.count, center: visits[i].center, name: nil))
                members.append([i])
            }
        }
        for (pid, idxs) in members.enumerated() {
            for i in idxs { visits[i].placeID = pid }
            // Weight the place centre by photo count.
            let coords = idxs.flatMap { i in Array(repeating: visits[i].center, count: max(1, min(visits[i].photoIDs.count, 50))) }
            places[pid].center = Coordinate.centroid(of: coords)
        }
        return places
    }

    /// A lone photo in a far-away place with nothing around it that day is suspicious.
    func flagSingletons(_ visits: inout [Visit], confirmed: Set<String> = []) {
        for i in visits.indices where visits[i].photoIDs.count == 1 && !confirmed.contains(visits[i].photoIDs[0]) {
            let prev = i > 0 ? visits[i - 1] : nil
            let next = i + 1 < visits.count ? visits[i + 1] : nil
            let sameDayNeighbour = [prev, next].compactMap { $0 }.contains {
                abs($0.end.timeIntervalSince(visits[i].start)) < 12 * 3600
                    || abs($0.start.timeIntervalSince(visits[i].end)) < 12 * 3600
            }
            let neighbourPlaces = Set([prev?.placeID, next?.placeID].compactMap { $0 })
            let farFromNeighbours = [prev, next].compactMap { $0 }.allSatisfy {
                $0.center.distanceKm(to: visits[i].center) > config.singletonDistanceKm
            }
            if farFromNeighbours && !neighbourPlaces.contains(visits[i].placeID) && !sameDayNeighbour {
                visits[i].needsReview = true
                visits[i].reviewReasons.append("only one photo here, nothing around it")
            }
        }
    }

    /// A detour in the middle of a trip that's too short to be real: a stop of a photo or
    /// two, far from where you were just before and just after (Kyoto, home for an evening,
    /// Kyoto again), with less time there than the journey there and back would take. A
    /// friend's photo looks like that; a real side trip doesn't. The scorer already drops the
    /// physically impossible ones, so these are only asked about. Returns the flagged ids.
    func flagDetours(_ visits: inout [Visit], confirmed: Set<String>) -> Set<Int> {
        var flagged = Set<Int>()
        guard visits.count >= 3 else { return flagged }
        for i in 1..<(visits.count - 1) where visits[i].photoIDs.count <= 3
            && !visits[i].photoIDs.contains(where: confirmed.contains) {
            let prev = visits[i - 1], v = visits[i], next = visits[i + 1]
            let out = prev.center.distanceKm(to: v.center), back = v.center.distanceKm(to: next.center)
            // Out and back: far from both sides, which are closer to each other than to it.
            guard out > config.singletonDistanceKm, back > config.singletonDistanceKm,
                  prev.center.distanceKm(to: next.center) < back else { continue }
            let travel = scorer.minTravelHours(out) + scorer.minTravelHours(back)
            let window = next.start.timeIntervalSince(prev.end) / 3600
            if window - travel < travel {
                visits[i].needsReview = true
                visits[i].reviewReasons.append("a short hop far from where you were before and after")
                flagged.insert(v.id)
            }
        }
        return flagged
    }

    // MARK: Home

    func monthKey(_ d: Date) -> String {
        let c = calendar.dateComponents([.year, .month], from: d)
        return String(format: "%04d-%02d", c.year ?? 0, c.month ?? 0)
    }

    /// Day-by-day location: each day belongs to the place of its last photo, and days with
    /// no photos carry forward the previous place. Home for a month = place with most days.
    func dayTimeline(_ visits: [Visit]) -> [(day: Date, placeID: Int)] {
        guard let first = visits.first, let last = visits.last else { return [] }
        var lastPlaceOfDay: [Date: Int] = [:]
        for v in visits {
            lastPlaceOfDay[calendar.startOfDay(for: v.end)] = v.placeID
            // A multi-day stay covers its whole span.
            var d = calendar.startOfDay(for: v.start)
            while d < calendar.startOfDay(for: v.end) {
                if lastPlaceOfDay[d] == nil { lastPlaceOfDay[d] = v.placeID }
                d = calendar.date(byAdding: .day, value: 1, to: d)!
            }
        }
        var out: [(Date, Int)] = []
        var day = calendar.startOfDay(for: first.start)
        let end = calendar.startOfDay(for: last.end)
        var carry = first.placeID
        var seen = day
        while day <= end {
            if let p = lastPlaceOfDay[day] { carry = p; seen = day }
            if day.timeIntervalSince(seen) <= config.maxGapDays * 86_400 { out.append((day, carry)) }
            day = calendar.date(byAdding: .day, value: 1, to: day)!
        }
        return out
    }

    func homes(visits: [Visit], places: [Place]) -> [String: Int] {
        let sure = visits.filter { !$0.needsReview }
        let days = dayTimeline(sure)
        guard !days.isEmpty else { return [:] }
        // Days on which photos were actually taken, per month.
        var evidence: [String: Set<Date>] = [:]
        for v in sure {
            var d = calendar.startOfDay(for: v.start)
            while d <= v.end {
                evidence[monthKey(d), default: []].insert(d)
                d = calendar.date(byAdding: .day, value: 1, to: d)!
            }
        }
        let overall = Dictionary(grouping: days, by: \.placeID).max { $0.value.count < $1.value.count }!.key
        var result: [String: Int] = [:]
        for (month, ds) in Dictionary(grouping: days, by: { monthKey($0.day) }) {
            let counts = Dictionary(grouping: ds, by: \.placeID).mapValues(\.count)
            let best = counts.max { $0.value < $1.value }!
            // A month mostly away (long trip) keeps the overall home unless it's >2/3 of the month.
            result[month] = Double(best.value) / Double(ds.count) > 0.66 || best.key == overall ? best.key : overall
        }
        // Thin months borrow home from the nearest well-photographed month.
        let strong = result.keys.filter { (evidence[$0]?.count ?? 0) >= config.minHomeEvidenceDays }.sorted()
        if !strong.isEmpty {
            func index(_ k: String) -> Int { Int(k.prefix(4))! * 12 + Int(k.suffix(2))! }
            for (month, home) in result where (evidence[month]?.count ?? 0) < config.minHomeEvidenceDays && home != overall {
                let m = index(month)
                let nearest = strong.min { abs(index($0) - m) < abs(index($1) - m) }!
                result[month] = result[nearest]
            }
        }
        // Months with no sure days at all (only doubtful stops, or a gap) take the nearest
        // known month's home, so their stops can still be trips.
        let known = (strong.isEmpty ? Array(result.keys) : strong).sorted()
        if !known.isEmpty {
            func index(_ k: String) -> Int { Int(k.prefix(4))! * 12 + Int(k.suffix(2))! }
            for v in visits {
                for month in [monthKey(v.start), monthKey(v.end)] where result[month] == nil {
                    let m = index(month)
                    result[month] = result[known.min { abs(index($0) - m) < abs(index($1) - m) }!]
                }
            }
        }
        // Smooth: a single odd month between two equal months is a long trip, not a move.
        let keys = result.keys.sorted()
        if keys.count >= 3 {
            for i in 1..<(keys.count - 1) where result[keys[i - 1]] == result[keys[i + 1]] && result[keys[i]] != result[keys[i - 1]] {
                result[keys[i]] = result[keys[i - 1]]
            }
        }
        return result
    }

    /// Day trips and weekends inside the local area become part of home: every visit within
    /// `homeRadiusKm` of that month's home is reassigned to the home place, and back-to-back
    /// visits at the same place are joined into one stay (so a month at home with a day in
    /// the city is one stay, split only by real trips). Visit ids keep the first part's id.
    func absorbLocalArea(_ visits: inout [Visit], places: [Place], homeByMonth: [String: Int]) {
        for i in visits.indices {
            guard let home = homeByMonth[monthKey(visits[i].start)], visits[i].placeID != home else { continue }
            if places[visits[i].placeID].center.distanceKm(to: places[home].center) <= config.homeRadiusKm {
                visits[i].placeID = home
                visits[i].center = places[home].center
                visits[i].needsReview = false
                visits[i].reviewReasons = []
            }
        }
        visits = joinBackToBack(visits)
    }

    /// Joins back-to-back visits at the same place into one stay (the first part's id stays).
    func joinBackToBack(_ visits: [Visit]) -> [Visit] {
        var merged: [Visit] = []
        for v in visits {
            if var last = merged.last, last.placeID == v.placeID {
                last.end = max(last.end, v.end)
                last.photoIDs += v.photoIDs
                // A doubtful stop joined to a confirmed stay at the same place is fine.
                last.needsReview = last.needsReview && v.needsReview
                if !last.needsReview { last.reviewReasons = [] }
                merged[merged.count - 1] = last
            } else {
                merged.append(v)
            }
        }
        return merged
    }

    // MARK: Legs

    func buildLegs(visits: [Visit], places: [Place], transit: [PhotoPoint]) -> [Leg] {
        var legs: [Leg] = []
        for (a, b) in zip(visits, visits.dropFirst()) where a.placeID != b.placeID {
            let dist = a.center.distanceKm(to: b.center)
            guard dist >= config.minLegKm else { continue }
            let between = transit.filter { $0.date >= a.end && $0.date <= b.start }
            let (mode, confidence, evidence) = inferTransport(from: a, to: b, distanceKm: dist, transit: between)
            legs.append(Leg(id: legs.count, fromVisitID: a.id, toVisitID: b.id,
                            from: a.center, to: b.center, departure: a.end, arrival: b.start,
                            distanceKm: dist, transport: mode, confidence: confidence, evidence: evidence,
                            key: "\(a.photoIDs.last ?? "")>\(b.photoIDs.first ?? "")"))
        }
        return legs
    }

    func inferTransport(from a: Visit, to b: Visit, distanceKm dist: Double, transit: [PhotoPoint]) -> (Transport, Double, [String]) {
        var flight = 0.0, drive = 0.0, train = 0.0
        var evidence: [String] = []

        let inAir = transit.filter(isInAir)
        if !inAir.isEmpty {
            flight += 3
            evidence.append("\(inAir.count) photo(s) taken in the air")
        }
        let trainish = transit.filter { $0.speed.map(config.trainSpeedRangeMps.contains) ?? false && !isInAir($0) }
        if trainish.count >= 2 { train += 3; evidence.append("photos at train speeds") }
        let roadish = transit.filter { $0.speed.map(config.driveSpeedRangeMps.contains) ?? false }
        if !roadish.isEmpty { drive += Double(min(roadish.count, 3)) * 0.7; evidence.append("photos at road speeds") }

        if let airports {
            if let ap = airports.airport(near: a.center, radiusKm: config.airportRadiusKm + 1) {
                flight += 1; evidence.append("departed near \(ap.code)")
            }
            if let ap = airports.airport(near: b.center, radiusKm: config.airportRadiusKm + 1) {
                flight += 1; evidence.append("arrived near \(ap.code)")
            }
        }

        let hours = max(b.start.timeIntervalSince(a.end) / 3600, 0.25)
        let implied = dist / hours
        if implied > config.flightImpliedSpeedKmh {
            flight += 2; evidence.append(String(format: "%.0f km in %.1f h", dist, hours))
        }
        if dist >= config.alwaysFlightKm { flight += 2; evidence.append(String(format: "%.0f km apart", dist)) }
        else if dist <= config.alwaysDriveKm { drive += 1.5 }
        else { drive += 0.5; flight += 0.5 }

        let scores: [(Transport, Double)] = [(.flight, flight), (.drive, drive), (.train, train)]
        let best = scores.max { $0.1 < $1.1 }!
        let total = scores.reduce(0) { $0 + $1.1 }
        return (best.0, total > 0 ? best.1 / total : 0.5, evidence)
    }

    // MARK: Trips

    func buildTrips(visits: [Visit], legs: [Leg], places: [Place], homeByMonth: [String: Int]) -> [Trip] {
        func isAway(_ v: Visit) -> Bool {
            guard let home = homeByMonth[monthKey(v.start)] else { return false }
            if v.placeID == home { return false }
            return places[v.placeID].center.distanceKm(to: places[home].center) > config.homeRadiusKm
        }
        var trips: [Trip] = []
        var run: [Visit] = []
        func close() {
            guard !run.isEmpty else { return }
            let ids = Set(run.map(\.id))
            // Include the legs out of and back home. A trip still going at either end of the
            // year (New Year abroad) has no leg out or back: it starts or ends at its stops.
            let tripLegs = legs.filter { ids.contains($0.toVisitID) || ids.contains($0.fromVisitID) }
            // After a long gap with no photos the leg out says nothing about when you left.
            let gap = config.maxGapDays * 86_400
            let out = tripLegs.first { $0.toVisitID == run.first!.id }?.departure
            let back = tripLegs.last { $0.fromVisitID == run.last!.id }?.arrival
            let start = out.flatMap { run.first!.start.timeIntervalSince($0) <= gap ? $0 : nil } ?? run.first!.start
            let end = back.flatMap { $0.timeIntervalSince(run.last!.end) <= gap ? $0 : nil } ?? run.last!.end
            // Days actually evidenced by photos away from home.
            let days = (calendar.dateComponents([.day], from: calendar.startOfDay(for: run.first!.start),
                                                to: calendar.startOfDay(for: run.last!.end)).day ?? 0) + 1
            trips.append(Trip(id: trips.count, start: start, end: end, visitIDs: run.map(\.id),
                              legIDs: tripLegs.map(\.id), daysAway: days))
            run = []
        }
        for v in visits {
            guard isAway(v) else { close(); continue }
            // A long gap with no photos ends the trip: the next stop starts a new one.
            if let last = run.last, v.start.timeIntervalSince(last.end) > config.maxGapDays * 86_400 { close() }
            run.append(v)
        }
        close()
        return trips
    }

    // MARK: Stats

    func summarize(visits: [Visit], places: [Place], legs: [Leg], trips: [Trip], homeByMonth: [String: Int]) -> YearStats {
        let flights = legs.filter { $0.transport == .flight }
        let usedPlaces = Set(visits.map(\.placeID))
        return YearStats(
            countries: Set(usedPlaces.compactMap { places[$0].name?.countryCode }),
            placesVisited: usedPlaces.count,
            trips: trips.count,
            flights: flights.count,
            kmFlown: flights.reduce(0) { $0 + $1.distanceKm },
            kmDriven: legs.filter { $0.transport == .drive }.reduce(0) { $0 + $1.distanceKm },
            kmByTrain: legs.filter { $0.transport == .train }.reduce(0) { $0 + $1.distanceKm },
            longestFlightKm: flights.map(\.distanceKm).max() ?? 0,
            daysAway: trips.reduce(0) { $0 + $1.daysAway }
        )
    }
}

extension TravelTimeline {
    /// Fill place names (from a geocoder or bundled boundaries) and recompute country stats.
    public mutating func applyNames(_ names: [Int: PlaceName]) {
        for (id, name) in names where id < places.count { places[id].name = name }
        let used = Set(visits.map(\.placeID))
        stats.countries = Set(used.compactMap { places[$0].name?.countryCode })
    }

    /// The label a video should show for a place: state/region for domestic stops in big
    /// countries (like "Texas"), city otherwise, falling back to country.
    public func label(for placeID: Int, homeCountryCode: String?) -> String {
        guard places.indices.contains(placeID), let name = places[placeID].name else { return "Unknown" }
        // Home is always your own town, never "California".
        if placeID == homePlaceID, let city = name.city { return city }
        let big: Set<String> = ["US", "CA", "AU", "BR", "RU", "CN", "IN", "MX", "AR"]
        if let cc = name.countryCode, cc == homeCountryCode, big.contains(cc), let r = name.region {
            // Another city in your own state/province: "Texas -> Texas" says nothing, use the city.
            let homeName = homePlaceID.flatMap { places[$0].name }
            if let home = homePlaceID, placeID != home, homeName?.region == r, let city = name.city { return city }
            return r
        }
        return name.city ?? name.region ?? name.country ?? "Unknown"
    }

    /// The place that was home for the most months.
    public var homePlaceID: Int? {
        let counts = Dictionary(grouping: homeByMonth.values, by: { $0 }).mapValues(\.count)
        return counts.max(by: { $0.value < $1.value })?.key
    }

    public var homeCountryCode: String? {
        homePlaceID.flatMap { places[$0].name?.countryCode }
    }
}

extension TravelTimeline {
    /// Places that still have visits (places absorbed into home are left out).
    public var usedPlaceIDs: [Int] {
        var seen = Set<Int>(), out: [Int] = []
        for v in visits where seen.insert(v.placeID).inserted { out.append(v.placeID) }
        return out
    }

    /// Every separate stay at a place, in time order. Home gets one stay per stretch
    /// between trips (e.g. Jan 1–Feb 1, then Mar 2–…), so its photos can be sectioned.
    public func stays(at placeID: Int) -> [Visit] {
        visits.filter { $0.placeID == placeID }.sorted { $0.start < $1.start }
    }

    public func visits(in trip: Trip) -> [Visit] {
        trip.visitIDs.compactMap { visit($0) }
    }

    /// Every photo to set aside when the user says a trip isn't theirs: the photos of its
    /// away stops, plus any other photo from the time away (from leaving home to getting back)
    /// taken outside the local area, such as in-transit shots too few to make a stop. Without
    /// those, a smaller "ghost" trip could be left behind.
    public func photoIDsToRemove(trip: Trip, points: [PhotoPoint], homeRadiusKm: Double) -> [String] {
        var ids = visits(in: trip).filter { $0.placeID != homePlaceID }.flatMap(\.photoIDs)
        guard let home = homePlaceID else { return ids }
        let center = places[home].center
        let before = visits.filter { $0.end <= trip.start }.map(\.end).max() ?? trip.start
        let after = visits.filter { $0.start >= trip.end }.map(\.start).min() ?? trip.end
        let seen = Set(ids)
        ids += points.filter {
            $0.date > before && $0.date < after && !seen.contains($0.id)
                && $0.coordinate.distanceKm(to: center) > homeRadiusKm
                && !isExcluded($0.id)  // never part of the trip; restoring it must not bring it in
        }.map(\.id)
        return ids
    }

    private func isExcluded(_ id: String) -> Bool {
        if case .excluded = verdicts[id] { return true }
        return false
    }

    /// Doubtful stops at home in the middle of `trip` (a friend's photo from home, sent while
    /// you were away). They're left out of the trip, so they don't split it, until the user
    /// answers: "Not me" removes them (like a stop), "I was there" splits the trip around them.
    public func heldVisits(in trip: Trip) -> [Visit] {
        visits.filter {
            $0.needsReview && $0.start > trip.start && $0.end < trip.end && !trip.visitIDs.contains($0.id)
        }
    }

    /// The stay at home between `trip` and the next trip, when it's short enough (at most
    /// `maxDays` between the last stop of one and the first stop of the other) that the two
    /// may really be one trip split by stray photos. Removing its photos (the same "Not me" as
    /// a stop) joins the two trips; restoring them splits them again. nil otherwise.
    public func homeStay(after trip: Trip, maxDays: Double = 3) -> Visit? {
        guard let i = trips.firstIndex(where: { $0.id == trip.id }), i + 1 < trips.count,
              let last = trip.visitIDs.last.flatMap(visit), let first = trips[i + 1].visitIDs.first.flatMap(visit),
              first.start.timeIntervalSince(last.end) <= maxDays * 86_400 else { return nil }
        let between = visits.filter { $0.start > last.end && $0.end < first.start }
        return between.count == 1 ? between[0] : nil
    }
}
