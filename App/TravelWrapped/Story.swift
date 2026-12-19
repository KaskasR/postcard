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
        let start: Double      // seconds into the video
        let duration: Double
    }

    let year: Int
    let legs: [StoryLeg]
    let stats: YearStats
    let intro = 1.4
    let hold = 0.35
    let outro = 3.5

    var duration: Double { (legs.last.map { $0.start + $0.duration + hold } ?? intro) + outro }

    init(timeline: TravelTimeline, year: Int) {
        self.year = year
        self.stats = timeline.stats
        let home = timeline.homeCountryCode
        var t = intro
        var out: [StoryLeg] = []
        for leg in timeline.legs {
            guard let a = timeline.visit(leg.fromVisitID), let b = timeline.visit(leg.toVisitID) else { continue }
            let dur = min(max(1.5 + leg.distanceKm / 4000, 1.5), 3.2)
            let toName = timeline.places[b.placeID].name
            out.append(StoryLeg(
                id: leg.id, from: leg.from, to: leg.to,
                fromLabel: timeline.label(for: a.placeID, homeCountryCode: home),
                toLabel: timeline.label(for: b.placeID, homeCountryCode: home),
                toCountry: toName?.country ?? "", toFlag: toName?.flag ?? "",
                transport: leg.transport, distanceKm: leg.distanceKm, start: t, duration: dur))
            t += dur + hold
        }
        legs = out
    }

    struct Frame {
        /// Index of the active leg, or nil during intro/outro.
        var legIndex: Int?
        /// 0...1 progress along the active leg (eased).
        var progress: Double
        var isOutro: Bool
        var km: Int
        var title: String
        var subtitle: String
    }

    static func ease(_ x: Double) -> Double { x < 0.5 ? 4 * x * x * x : 1 - pow(-2 * x + 2, 3) / 2 }

    func frame(at t: Double) -> Frame {
        let lastEnd = legs.last.map { $0.start + $0.duration + hold } ?? intro
        if t >= lastEnd || legs.isEmpty {
            return Frame(legIndex: legs.isEmpty ? nil : legs.count - 1, progress: 1, isOutro: true,
                         km: Int(totalKm), title: "\(year) in travel", subtitle: "")
        }
        if t < intro {
            return Frame(legIndex: nil, progress: 0, isOutro: false, km: 0,
                         title: legs.first?.fromLabel ?? "", subtitle: "")
        }
        let i = legs.lastIndex { $0.start <= t } ?? 0
        let leg = legs[i]
        let p = Self.ease(min(max((t - leg.start) / leg.duration, 0), 1))
        let before = legs[..<i].reduce(0) { $0 + $1.distanceKm }
        let title = leg.toFlag.isEmpty ? leg.toLabel : "\(leg.toFlag) \(leg.toLabel)"
        return Frame(legIndex: i, progress: p, isOutro: false, km: Int(before + leg.distanceKm * p),
                     title: title, subtitle: leg.toCountry)
    }

    var totalKm: Double { legs.reduce(0) { $0 + $1.distanceKm } }

    var statLines: [String] {
        var lines = ["\(stats.trips) trips", "\(stats.flights) flights", "\(Int(stats.kmFlown).formatted()) km flown"]
        if stats.kmDriven > 0 { lines.append("\(Int(stats.kmDriven).formatted()) km on the road") }
        if !stats.countries.isEmpty { lines.append("\(stats.countries.count) countries") }
        lines.append("\(stats.daysAway) days away")
        return lines
    }
}
