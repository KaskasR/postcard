import Foundation
import TripCore

/// The video script: an ordered list of legs with labels, plus pure timing math that both
/// the live preview and the video exporter use, so they always show the same frame for `t`.
struct Story {
    struct StoryLeg: Identifiable {
        let id: Int
        let from: Coordinate
        let to: Coordinate
        let fromLabel: String
        let toLabel: String
        let fromFlag: String
        let toCountry: String
        let toCountryCode: String?
        let toFlag: String
        let transport: Transport
        let distanceKm: Double
        /// Road polyline for drives/trains (nil = straight line).
        let route: [Coordinate]?
        let fromPlaceID: Int
        let toPlaceID: Int
        let toIsHome: Bool
        /// A photo from the destination stay, shown as a polaroid when we arrive.
        let heroPhotoID: String?
        let departure: Date
        let arrival: Date
        /// How many earlier legs of the same transport ran between the same two places
        /// (either way): 0 for the first.
        let trailIndex: Int
        /// First time the video enters this (foreign) country: its border lights up.
        let entersNewCountry: Bool
        let start: Double      // seconds into the video
        let duration: Double
        let hold: Double       // pause at the destination after arriving
        var end: Double { start + duration + hold }
        var arrivalTime: Double { start + duration }
    }

    /// Fresh for every build, so async work can tell which version of the video it was for.
    let id = UUID()
    let title: String
    let legs: [StoryLeg]
    let stats: YearStats
    let options: ReelOptions
    let homeCountryCode: String?
    /// Set for a single trip's reel: the finale shows this trip's numbers, not the year's.
    let trip: (stops: Int, days: Int, countries: Int, photos: Int)?
    let intro: Double
    let outro: Double
    /// The reel's cover photo, shown with the title as the video opens.
    let cover: String?

    var duration: Double { (legs.last?.end ?? intro) + outro }

    /// - Parameters:
    ///   - legIDs: only these legs (a single trip's reel); nil = the whole year.
    ///   - routes: road polylines by leg id.
    ///   - picks: photos the user chose to show at stops.
    ///   - label: place names as the app shows them (defaults to the timeline's own labels).
    init(timeline: TravelTimeline, title: String, legIDs: Set<Int>? = nil, routes: [Int: [Coordinate]] = [:],
         options: ReelOptions = ReelOptions(), picks: Set<String> = [], label: ((Int) -> String)? = nil,
         cover: String? = nil) {
        self.title = title
        self.cover = cover
        self.stats = timeline.stats
        self.options = options
        let speed = options.pace.speed
        // With a cover photo the video opens on it for a moment (it's also the thumbnail).
        intro = cover == nil ? max(1.8 / speed, 1.1) : max(2.8 / speed, 2.0)
        outro = 4.5
        if let legIDs, let trip = timeline.trips.first(where: { !legIDs.isDisjoint(with: $0.legIDs) }) {
            let away = timeline.visits(in: trip).filter { $0.placeID != timeline.homePlaceID }
            let places = Set(away.map(\.placeID))
            let countries = Set(places.compactMap { timeline.places.indices.contains($0) ? timeline.places[$0].name?.countryCode : nil })
            self.trip = (places.count, trip.daysAway, countries.count, away.reduce(0) { $0 + $1.photoIDs.count })
        } else {
            self.trip = nil
        }
        let home = timeline.homeCountryCode
        homeCountryCode = home
        let homePlace = timeline.homePlaceID
        var t = intro
        var out: [StoryLeg] = []
        var pairCounts: [String: Int] = [:]
        /// The first road taken between two places (per transport): repeats reuse it, so the
        /// way back lies exactly on the way out and the line brightens rather than doubling.
        var firstRoutes: [String: (fromPlace: Int, route: [Coordinate])] = [:]
        var seenCountries: Set<String> = home.map { [$0] } ?? []
        func name(_ id: Int) -> PlaceName? { timeline.places.indices.contains(id) ? timeline.places[id].name : nil }
        for leg in timeline.legs where legIDs?.contains(leg.id) ?? true {
            guard let a = timeline.visit(leg.fromVisitID), let b = timeline.visit(leg.toVisitID) else { continue }
            let toHome = b.placeID == homePlace
            // Base (relaxed) timing; the pace divides it. Going home is quicker.
            var dur = min(max(1.6 + leg.distanceKm / 5_000, 1.6), 3.0)
            if toHome { dur *= 0.75 }
            dur = max(dur / speed, 0.85)
            let hero = toHome ? nil : Self.heroPhoto(for: b, picks: picks)
            let photoHold = options.showPhotos && hero != nil
            let hold = toHome ? max(0.35 / speed, 0.25) : max((photoHold ? 1.45 : 0.9) / speed, photoHold ? 0.75 : 0.4)
            let toName = name(b.placeID)
            let pair = leg.transport.rawValue + ":" + [a.placeID, b.placeID].sorted().map(String.init).joined(separator: "-")
            let trailIndex = pairCounts[pair, default: 0]
            pairCounts[pair] = trailIndex + 1
            var route = (leg.transport == .drive || leg.transport == .train) ? routes[leg.id] : nil
            if let r = route {
                if let first = firstRoutes[pair] {
                    route = first.fromPlace == a.placeID ? first.route : first.route.reversed()
                } else {
                    firstRoutes[pair] = (a.placeID, r)
                }
            }
            var entersNew = false
            if let cc = toName?.countryCode, !seenCountries.contains(cc) {
                seenCountries.insert(cc); entersNew = true
            }
            out.append(StoryLeg(
                id: leg.id, from: leg.from, to: leg.to,
                fromLabel: label?(a.placeID) ?? timeline.label(for: a.placeID, homeCountryCode: home),
                toLabel: label?(b.placeID) ?? timeline.label(for: b.placeID, homeCountryCode: home),
                fromFlag: name(a.placeID)?.flag ?? "",
                toCountry: toName?.country ?? "", toCountryCode: toName?.countryCode, toFlag: toName?.flag ?? "",
                transport: leg.transport, distanceKm: leg.distanceKm,
                route: route,
                fromPlaceID: a.placeID, toPlaceID: b.placeID, toIsHome: toHome, heroPhotoID: hero,
                departure: leg.departure, arrival: leg.arrival,
                trailIndex: trailIndex, entersNewCountry: entersNew,
                start: t, duration: dur, hold: hold))
            t += dur + hold
        }
        legs = out
    }

    /// The user's pick for a stop, else a photo from the middle of the stay.
    static func heroPhoto(for visit: Visit, picks: Set<String>) -> String? {
        if let picked = visit.photoIDs.first(where: picks.contains) { return picked }
        return visit.photoIDs.isEmpty ? nil : visit.photoIDs[visit.photoIDs.count / 2]
    }

    struct Frame {
        /// Index of the active leg, or nil during the intro.
        var legIndex: Int?
        /// 0...1 progress along the active leg (eased).
        var progress: Double
        /// 0...1 progress along the active leg by time (not eased).
        var rawProgress: Double
        var isOutro: Bool
        var km: Int
        /// Destination photo polaroid (during the pause after arriving).
        var photoID: String?
        var photoAlpha: Double
        /// 0...1 fade for the outro card.
        var outroAlpha: Double
        var transport: Transport?
        /// The date the video is "at": runs from departure to arrival, then on through the stay.
        var date: Date?
        /// Arrival date of the current stop, for the polaroid caption.
        var arrival: Date?
    }

    /// Smooth start and stop (quintic smootherstep: zero velocity and acceleration at ends).
    static func ease(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * t * (t * (t * 6 - 15) + 10)
    }

    static func ramp(_ x: Double, _ a: Double, _ b: Double) -> Double {
        min(max((x - a) / (b - a), 0), 1)
    }

    func frame(at t: Double) -> Frame {
        let lastEnd = legs.last?.end ?? intro
        if t >= lastEnd || legs.isEmpty {
            return Frame(legIndex: legs.isEmpty ? nil : legs.count - 1, progress: 1, rawProgress: 1, isOutro: true,
                         km: Int(totalKm), photoID: nil, photoAlpha: 0,
                         outroAlpha: Self.ramp(t, lastEnd, lastEnd + 0.8), transport: nil,
                         date: legs.last?.arrival, arrival: nil)
        }
        if t < intro {
            return Frame(legIndex: nil, progress: 0, rawProgress: 0, isOutro: false, km: 0,
                         photoID: nil, photoAlpha: 0, outroAlpha: 0, transport: nil,
                         date: legs.first?.departure, arrival: nil)
        }
        let i = legs.lastIndex { $0.start <= t } ?? 0
        let leg = legs[i]
        let raw = min(max((t - leg.start) / leg.duration, 0), 1)
        let p = Self.ease(raw)
        let before = legs[..<i].reduce(0) { $0 + $1.distanceKm }
        let since = t - leg.arrivalTime
        let photoAlpha = (!options.showPhotos || leg.toIsHome || leg.heroPhotoID == nil) ? 0
            : min(Self.ramp(since, -0.12, 0.18), 1 - Self.ramp(since, leg.hold - 0.22, leg.hold))
        return Frame(legIndex: i, progress: p, rawProgress: raw, isOutro: false, km: Int(before + leg.distanceKm * p),
                     photoID: photoAlpha > 0 ? leg.heroPhotoID : nil, photoAlpha: photoAlpha,
                     outroAlpha: 0, transport: leg.transport, date: date(at: t), arrival: leg.arrival)
    }

    /// Continuous "story date" for the date ticker: departure → arrival while moving, then
    /// on through the stay until the next departure.
    func date(at t: Double) -> Date? {
        guard let first = legs.first else { return nil }
        if t < intro { return first.departure }
        let i = legs.lastIndex { $0.start <= t } ?? 0
        let leg = legs[i]
        if t < leg.arrivalTime {
            let p = Self.ease((t - leg.start) / leg.duration)
            return leg.departure.addingTimeInterval(leg.arrival.timeIntervalSince(leg.departure) * p)
        }
        let next = i + 1 < legs.count ? legs[i + 1].departure : leg.arrival
        let p = Self.ease((t - leg.arrivalTime) / max(leg.hold, 0.01))
        return leg.arrival.addingTimeInterval(max(next.timeIntervalSince(leg.arrival), 0) * p)
    }

    var totalKm: Double { legs.reduce(0) { $0 + $1.distanceKm } }

    var statLines: [(value: String, label: String)] {
        if let trip {
            var lines: [(String, String)] = [
                (Int(totalKm).formatted(), "km travelled"),
                ("\(trip.days)", trip.days == 1 ? "day" : "days"),
                ("\(trip.stops)", trip.stops == 1 ? "stop" : "stops"),
            ]
            if trip.countries > 1 { lines.append(("\(trip.countries)", "countries")) }
            lines.append(("\(trip.photos)", "photos"))
            return lines
        }
        var lines: [(String, String)] = [("\(stats.trips)", stats.trips == 1 ? "trip" : "trips")]
        if stats.flights > 0 { lines.append(("\(stats.flights)", stats.flights == 1 ? "flight" : "flights")) }
        if !stats.countries.isEmpty { lines.append(("\(stats.countries.count)", stats.countries.count == 1 ? "country" : "countries")) }
        lines.append((Int(totalKm).formatted(), "km travelled"))
        lines.append(("\(stats.daysAway)", "days away"))
        return lines
    }
}
