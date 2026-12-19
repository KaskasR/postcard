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
        let toCountry: String
        let toFlag: String
        let transport: Transport
        let distanceKm: Double
        /// Road polyline for drives/trains (nil = straight line).
        let route: [Coordinate]?
        let toPlaceID: Int
        let toIsHome: Bool
        /// A photo from the destination stay, shown as a polaroid when we arrive.
        let heroPhotoID: String?
        let arrival: Date
        let start: Double      // seconds into the video
        let duration: Double
        let hold: Double       // pause at the destination after arriving
    }

    let title: String
    let legs: [StoryLeg]
    let stats: YearStats
    /// Set for a single trip's reel: the finale shows this trip's numbers, not the year's.
    let trip: (stops: Int, days: Int, countries: Int, photos: Int)?
    let intro = 1.8
    let outro = 4.5

    var duration: Double { (legs.last.map { $0.start + $0.duration + $0.hold } ?? intro) + outro }

    /// - Parameters:
    ///   - legIDs: only these legs (a single trip's reel); nil = the whole year.
    ///   - routes: road polylines by leg id.
    init(timeline: TravelTimeline, title: String, legIDs: Set<Int>? = nil, routes: [Int: [Coordinate]] = [:]) {
        self.title = title
        self.stats = timeline.stats
        if let legIDs, let trip = timeline.trips.first(where: { !legIDs.isDisjoint(with: $0.legIDs) }) {
            let away = timeline.visits(in: trip).filter { $0.placeID != timeline.homePlaceID }
            let places = Set(away.map(\.placeID))
            let countries = Set(places.compactMap { timeline.places.indices.contains($0) ? timeline.places[$0].name?.countryCode : nil })
            self.trip = (places.count, trip.daysAway, countries.count, away.reduce(0) { $0 + $1.photoIDs.count })
        } else {
            self.trip = nil
        }
        let home = timeline.homeCountryCode
        let homePlace = timeline.homePlaceID
        var t = intro
        var out: [StoryLeg] = []
        for leg in timeline.legs where legIDs?.contains(leg.id) ?? true {
            guard let a = timeline.visit(leg.fromVisitID), let b = timeline.visit(leg.toVisitID) else { continue }
            let toHome = b.placeID == homePlace
            // Going home is the least interesting part: quicker, shorter pause.
            var dur = min(max(1.6 + leg.distanceKm / 5_000, 1.6), 3.0)
            if toHome { dur *= 0.75 }
            let hold = toHome ? 0.35 : 0.9
            let toName = timeline.places[b.placeID].name
            let hero = b.photoIDs.isEmpty ? nil : b.photoIDs[b.photoIDs.count / 2]
            out.append(StoryLeg(
                id: leg.id, from: leg.from, to: leg.to,
                fromLabel: timeline.label(for: a.placeID, homeCountryCode: home),
                toLabel: timeline.label(for: b.placeID, homeCountryCode: home),
                toCountry: toName?.country ?? "", toFlag: toName?.flag ?? "",
                transport: leg.transport, distanceKm: leg.distanceKm,
                route: leg.transport == .flight ? nil : routes[leg.id],
                toPlaceID: b.placeID, toIsHome: toHome, heroPhotoID: hero, arrival: leg.arrival,
                start: t, duration: dur, hold: hold))
            t += dur + hold
        }
        legs = out
    }

    struct Frame {
        /// Index of the active leg, or nil during the intro.
        var legIndex: Int?
        /// 0...1 progress along the active leg (eased).
        var progress: Double
        var isOutro: Bool
        var km: Int
        var title: String
        var subtitle: String
        /// 0...1 fade for the place label.
        var titleAlpha: Double
        /// Destination photo polaroid (during the pause after arriving).
        var photoID: String?
        var photoAlpha: Double
        /// 0...1 fade for the outro card.
        var outroAlpha: Double
        var transport: Transport?
        var date: Date?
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
        let lastEnd = legs.last.map { $0.start + $0.duration + $0.hold } ?? intro
        if t >= lastEnd || legs.isEmpty {
            return Frame(legIndex: legs.isEmpty ? nil : legs.count - 1, progress: 1, isOutro: true,
                         km: Int(totalKm), title: title, subtitle: "", titleAlpha: 0, photoID: nil, photoAlpha: 0,
                         outroAlpha: Self.ramp(t, lastEnd, lastEnd + 0.8), transport: nil, date: nil)
        }
        if t < intro {
            let first = legs[0]
            return Frame(legIndex: nil, progress: 0, isOutro: false, km: 0,
                         title: first.fromLabel, subtitle: "", titleAlpha: Self.ramp(t, 0.3, 0.9),
                         photoID: nil, photoAlpha: 0, outroAlpha: 0, transport: nil, date: nil)
        }
        let i = legs.lastIndex { $0.start <= t } ?? 0
        let leg = legs[i]
        let raw = (t - leg.start) / leg.duration
        let p = Self.ease(raw)
        let before = legs[..<i].reduce(0) { $0 + $1.distanceKm }
        let title = leg.toFlag.isEmpty ? leg.toLabel : "\(leg.toFlag) \(leg.toLabel)"
        // Label fades in as we leave, and out just before the next leg starts.
        let end = leg.start + leg.duration + leg.hold
        let titleAlpha = min(Self.ramp(t, leg.start, leg.start + 0.35), 1 - Self.ramp(t, end - 0.2, end))
        let since = t - (leg.start + leg.duration)
        let photoAlpha = leg.toIsHome || leg.heroPhotoID == nil ? 0
            : min(Self.ramp(since, -0.15, 0.2), 1 - Self.ramp(since, leg.hold - 0.25, leg.hold))
        return Frame(legIndex: i, progress: p, isOutro: false, km: Int(before + leg.distanceKm * p),
                     title: title, subtitle: leg.toCountry, titleAlpha: titleAlpha,
                     photoID: photoAlpha > 0 ? leg.heroPhotoID : nil, photoAlpha: photoAlpha,
                     outroAlpha: 0, transport: leg.transport, date: leg.arrival)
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
