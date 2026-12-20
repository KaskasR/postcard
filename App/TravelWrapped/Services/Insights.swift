import Foundation
import SwiftUI
import TripCore

/// Fun, shareable facts computed from the timeline (no network, no extra photo reads).
struct Insight: Identifiable {
    let id: String
    let icon: String
    let value: String
    let title: String
    let detail: String
    let tint: Color
}

struct TripSummary: Identifiable {
    let trip: Trip
    var id: Int { trip.id }
    let title: String
    let destinations: [Int]          // place ids, in order, excluding home
    let flags: [String]
    let heroPhotoID: String?
    let km: Double
    let transports: [Transport]
    let photoCount: Int
}

enum Insights {
    static let earthCircumferenceKm = 40_075.0
    static let moonKm = 384_400.0

    /// - Parameter picks: photos the user chose for the video. The trip's cover follows them,
    ///   so changing a stop's photo changes the trip's picture everywhere too.
    static func trips(_ tl: TravelTimeline, picks: Set<String> = [], label: (Int) -> String) -> [TripSummary] {
        tl.trips.map { trip in
            let visits = tl.visits(in: trip)
            var dest: [Int] = []
            for v in visits where v.placeID != tl.homePlaceID && !dest.contains(v.placeID) { dest.append(v.placeID) }
            let legs = trip.legIDs.compactMap { id in tl.legs.first { $0.id == id } }
            var transports: [Transport] = []
            for l in legs where !transports.contains(l.transport) { transports.append(l.transport) }
            var names = dest.map(label)
            // Two stops with the same label ("Hawaii · Hawaii"): use their city names.
            if Set(names).count < names.count {
                names = zip(dest, names).map { id, n in
                    names.filter { $0 == n }.count > 1 ? (tl.places[id].name?.city ?? n) : n
                }
            }
            let title = names.count <= 3 ? names.joined(separator: " · ") : "\(names[0]) + \(names.count - 1) more"
            let away = visits.filter { $0.placeID != tl.homePlaceID }
            let biggest = away.max { $0.photoIDs.count < $1.photoIDs.count }
            // The biggest stop's pick, else any stop's pick, else the biggest stop's middle photo.
            let picked = ([biggest].compactMap { $0 } + away).lazy
                .compactMap { v in v.photoIDs.first(where: picks.contains) }.first
            var flags: [String] = []
            for id in dest { if let f = tl.places[id].name?.flag, !flags.contains(f) { flags.append(f) } }
            return TripSummary(trip: trip, title: title.isEmpty ? "Trip" : title, destinations: dest, flags: flags,
                               heroPhotoID: picked ?? biggest.map { $0.photoIDs[$0.photoIDs.count / 2] },
                               km: legs.reduce(0) { $0 + $1.distanceKm }, transports: transports,
                               photoCount: visits.reduce(0) { $0 + $1.photoIDs.count })
        }
    }

    static func compute(_ tl: TravelTimeline, label: (Int) -> String) -> [Insight] {
        var out: [Insight] = []
        let totalKm = tl.legs.reduce(0) { $0 + $1.distanceKm }
        let home = tl.homePlaceID.map { tl.places[$0].center }

        if totalKm > 0 {
            let laps = totalKm / earthCircumferenceKm
            out.append(Insight(id: "earth", icon: "globe", value: laps >= 1 ? String(format: "%.1f×", laps) : "\(Int(laps * 100))%",
                               title: laps >= 1 ? "around the Earth" : "of the way around the Earth",
                               detail: "\(Int(totalKm).formatted()) km in total", tint: .pcLilac))
            out.append(Insight(id: "moon", icon: "moon.stars.fill", value: String(format: "%.1f%%", totalKm / moonKm * 100),
                               title: "of the way to the Moon", detail: "It's 384,400 km away. Keep going.", tint: .pcSky))
        }
        if tl.stats.kmFlown > 0 {
            let hours = tl.stats.kmFlown / 800 + Double(tl.stats.flights) * 0.5
            out.append(Insight(id: "air", icon: "airplane", value: "\(Int(hours.rounded())) h",
                               title: "in the air", detail: "\(tl.stats.flights) flights, longest \(Int(tl.stats.longestFlightKm).formatted()) km",
                               tint: .pcPink))
        }
        if let home {
            let far = tl.usedPlaceIDs.max { tl.places[$0].center.distanceKm(to: home) < tl.places[$1].center.distanceKm(to: home) }
            if let far, tl.places[far].center.distanceKm(to: home) > 100 {
                out.append(Insight(id: "far", icon: "location.north.line.fill",
                                   value: "\(Int(tl.places[far].center.distanceKm(to: home)).formatted()) km",
                                   title: "furthest from home", detail: "\(tl.places[far].name?.flag ?? "") \(label(far))", tint: .pcLime))
                // Time difference, from longitude (close enough for a fun fact).
                let hours = Int((abs(Self.lonDelta(tl.places[far].center.longitude, home.longitude)) / 15).rounded())
                if hours >= 2 {
                    out.append(Insight(id: "tz", icon: "clock.arrow.2.circlepath", value: "±\(hours) h",
                                       title: "biggest time jump", detail: "Jet lag, earned", tint: .pcSky))
                }
            }
        }
        if let longest = tl.trips.max(by: { $0.daysAway < $1.daysAway }) {
            let dest = tl.visits(in: longest).first { $0.placeID != tl.homePlaceID }.map { label($0.placeID) } ?? "Trip"
            out.append(Insight(id: "long", icon: "suitcase.rolling.fill", value: "\(longest.daysAway) days",
                               title: "longest trip", detail: dest, tint: .pcLilac))
        }
        let byPlace = Dictionary(grouping: tl.visits.filter { $0.placeID != tl.homePlaceID }, by: \.placeID)
            .mapValues { $0.reduce(0) { $0 + $1.photoIDs.count } }
        if let top = byPlace.max(by: { $0.value < $1.value }) {
            out.append(Insight(id: "photos", icon: "camera.fill", value: "\(top.value)",
                               title: "photos in one place", detail: "Most snapped: \(label(top.key))", tint: .pcPink))
        }
        if let month = busiestMonth(tl) {
            out.append(Insight(id: "month", icon: "calendar", value: month.name, title: "most travelled month",
                               detail: "\(month.days) days away", tint: .pcLime))
        }
        if tl.stats.kmDriven > 0 {
            out.append(Insight(id: "road", icon: "car.fill", value: "\(Int(tl.stats.kmDriven).formatted()) km",
                               title: "on the road", detail: "≈ \(Int(tl.stats.kmDriven / 90)) h behind the wheel", tint: .pcLime))
        }
        return out
    }

    static func lonDelta(_ a: Double, _ b: Double) -> Double {
        var d = a - b
        while d > 180 { d -= 360 }
        while d < -180 { d += 360 }
        return d
    }

    static func busiestMonth(_ tl: TravelTimeline) -> (name: String, days: Int)? {
        let cal = Calendar.current
        var counts: [Int: Int] = [:]
        for trip in tl.trips {
            for v in tl.visits(in: trip) where v.placeID != tl.homePlaceID {
                var d = cal.startOfDay(for: v.start)
                while d <= v.end {
                    counts[cal.component(.month, from: d), default: 0] += 1
                    d = cal.date(byAdding: .day, value: 1, to: d)!
                }
            }
        }
        guard let best = counts.max(by: { $0.value < $1.value }) else { return nil }
        return (cal.monthSymbols[best.key - 1], best.value)
    }

    // MARK: Travel personality

    struct Personality { let name: String; let emoji: String; let blurb: String }

    static func personality(_ tl: TravelTimeline) -> Personality {
        let s = tl.stats
        let trips = max(s.trips, 1)
        let avgDays = Double(s.daysAway) / Double(trips)
        let flightShare = s.kmFlown / max(s.kmFlown + s.kmDriven + s.kmByTrain, 1)
        let countries = s.countries.count
        if s.trips == 0 { return Personality(name: "The Homebody", emoji: "🏡", blurb: "Home is where the photos are.") }
        if countries >= 6 { return Personality(name: "The Globetrotter", emoji: "🌍", blurb: "\(countries) countries. Your passport needs a nap.") }
        if s.kmByTrain > 300 && s.kmByTrain >= s.kmDriven { return Personality(name: "The Rail Romantic", emoji: "🚄", blurb: "Window seat, scenery, no security lines.") }
        if flightShare < 0.35 && s.kmDriven > 500 { return Personality(name: "The Road Tripper", emoji: "🚗", blurb: "Snacks, playlists and \(Int(s.kmDriven).formatted()) km of asphalt.") }
        if s.trips >= 5 && avgDays <= 4 { return Personality(name: "The Weekend Escaper", emoji: "🎒", blurb: "Short, sweet and often: \(s.trips) getaways.") }
        if s.longestFlightKm > 7_000 { return Personality(name: "The Long-Hauler", emoji: "✈️", blurb: "Long flights, big jumps, \(Int(s.longestFlightKm).formatted()) km in one go.") }
        if avgDays >= 9 { return Personality(name: "The Slow Traveller", emoji: "🐢", blurb: "Why rush? \(Int(avgDays)) days per trip on average.") }
        return Personality(name: "The Explorer", emoji: "🧭", blurb: "\(s.placesVisited) places on your map this year.")
    }
}
