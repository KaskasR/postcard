import Foundation
import Testing
@testable import TripCore

/// Seeded random numbers, so the evaluation gives the same numbers every run.
struct SeededRNG: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func gauss() -> Double {
        let u = max(1e-9, Double.random(in: 0..<1, using: &self)), v = Double.random(in: 0..<1, using: &self)
        return sqrt(-2 * log(u)) * cos(2 * .pi * v)
    }
}

func offset(_ c: Coordinate, north: Double, east: Double) -> Coordinate {
    Coordinate(c.latitude + north / 111_320, c.longitude + east / (111_320 * cos(c.latitude * .pi / 180)))
}

/// A crowded Tokyo block: six restaurants within 40 m, plus a cafe, a bar, two shops and a hotel.
enum DenseBlock {
    static let origin = Coordinate(35.6595, 139.7005)   // Shibuya
    static let venues: [(PlaceCandidate, sign: String)] = {
        let list: [(String, String, PlaceKind, Double, Double, [String], String)] = [
            ("r1", "Ichiran Shibuya", .food, 0, 0, ["一蘭"], "一蘭"),
            ("r2", "Sushi Midori", .food, 14, 9, ["寿司 みどり"], "すし みどり"),
            ("r3", "Uobei Sushi", .food, -12, 18, ["魚べい"], "UOBEI"),
            ("r4", "Tonkatsu Maisen", .food, 22, -15, ["とんかつ まい泉"], "まい泉"),
            ("r5", "Gyukatsu Motomura", .food, -25, -10, ["牛かつ もと村"], "牛かつ もと村"),
            ("r6", "Ramen Nagi", .food, 5, 32, ["ラーメン 凪"], "NAGI"),
            ("c1", "Streamer Coffee Company", .cafe, 30, 25, [], "STREAMER COFFEE"),
            ("b1", "Bar Kokage", .night, -30, 28, ["バー 木陰"], "木陰"),
            ("s1", "Don Quijote Shibuya", .shop, 40, -35, ["ドン・キホーテ"], "ドン・キホーテ"),
            ("s2", "Tower Records Shibuya", .shop, -45, -30, [], "TOWER RECORDS"),
            ("h1", "Shibuya Stream Excel Hotel Tokyu", .stay, 50, 45, ["渋谷ストリームエクセルホテル東急"], "EXCEL HOTEL TOKYU"),
        ]
        return list.map { id, name, kind, n, e, alt, sign in
            (PlaceCandidate(id: id, name: name, kind: kind, coordinate: offset(origin, north: n, east: e), altNames: alt), sign)
        }
    }()
    static var candidates: [PlaceCandidate] { venues.map(\.0) }

    static let labels: [PlaceKind: [String]] = [
        .food: ["food", "ramen", "sushi", "tableware"], .cafe: ["coffee", "cup"], .night: ["cocktail", "bar"],
        .shop: ["retail", "shelf"], .stay: ["bedroom", "interior_room"],
    ]
    static let hours: [PlaceKind: [Double]] = [
        .food: [12, 13, 19, 20], .cafe: [9, 10, 15], .night: [22, 23], .shop: [14, 16, 18], .stay: [22, 23],
    ]
    static let dwell: [PlaceKind: ClosedRange<Double>] = [
        .food: 30...90, .cafe: 15...50, .night: 45...150, .shop: 8...40, .stay: 30...60,
    ]

    /// One synthetic visit to venue `truth`. `signRate`: chance a photo shows the name.
    static func visit(_ truth: Int, rng: inout SeededRNG, day: Int, signRate: Double, gpsBias: Double = 15) -> [StopPhoto] {
        let (venue, sign) = venues[truth]
        let kind = venue.kind
        let hour = hours[kind]!.randomElement(using: &rng)!
        let minutes = Double.random(in: dwell[kind]!, using: &rng)
        let n = Int.random(in: 1...5, using: &rng)
        // Shared error of the burst (urban canyon), then per-photo jitter.
        let bias = (rng.gauss() * gpsBias, rng.gauss() * gpsBias)
        let base = Date(timeIntervalSince1970: 1_790_000_000 + Double(day) * 86400)
        let utcStart = base.addingTimeInterval((hour - 139.7 / 15) * 3600 - base.timeIntervalSince1970.truncatingRemainder(dividingBy: 86400))
        var out: [StopPhoto] = []
        for i in 0..<n {
            let c = offset(venue.coordinate, north: bias.0 + rng.gauss() * 6, east: bias.1 + rng.gauss() * 6)
            var labels: [String: Double] = [:]
            if Double.random(in: 0..<1, using: &rng) < 0.8 {
                labels[DenseBlock.labelSet(kind).randomElement(using: &rng)!] = Double.random(in: 0.5...0.95, using: &rng)
            }
            var text: [String] = []
            if Double.random(in: 0..<1, using: &rng) < signRate { text.append(sign) }
            // Menus share generic words with the neighbours.
            if kind == .food && Double.random(in: 0..<1, using: &rng) < 0.3 { text.append("ラーメン 980円") }
            out.append(StopPhoto(id: "p\(day)-\(i)", date: utcStart.addingTimeInterval(minutes * Double(i) / Double(max(1, n - 1)) * 60),
                                 coordinate: c, accuracy: Double.random(in: 10...35, using: &rng), labels: labels, text: text))
        }
        return out
    }
    static func labelSet(_ k: PlaceKind) -> [String] { labels[k] ?? ["other"] }
}

struct EvalResult { var top1 = 0.0, top3 = 0.0, nearest = 0.0, autoRate = 0.0, autoPrecision = 0.0 }

func evaluate(trials: Int, signRate: Double, gpsBias: Double = 15, seed: UInt64, scorer: PlaceScorer = PlaceScorer()) -> EvalResult {
    var rng = SeededRNG(state: seed)
    var t1 = 0, t3 = 0, near = 0, auto = 0, autoRight = 0
    for day in 0..<trials {
        // Hotels only get evening visits that continue next morning in real life; keep to the rest here.
        let truth = Int.random(in: 0..<(DenseBlock.venues.count - 1), using: &rng)
        let photos = DenseBlock.visit(truth, rng: &rng, day: day, signRate: signRate, gpsBias: gpsBias)
        let stop = StopFinder.makeStop(photos, id: "\(day)")
        let r = scorer.rank(stop, candidates: DenseBlock.candidates)
        let id = DenseBlock.venues[truth].0.id
        if r.best?.candidate.id == id { t1 += 1 }
        if r.places.prefix(3).contains(where: { $0.candidate.id == id }) { t3 += 1 }
        let nearestID = DenseBlock.candidates.min { $0.coordinate.distanceKm(to: stop.center) < $1.coordinate.distanceKm(to: stop.center) }!.id
        if nearestID == id { near += 1 }
        if r.isConfident { auto += 1; if r.best?.candidate.id == id { autoRight += 1 } }
    }
    let n = Double(trials)
    return EvalResult(top1: Double(t1) / n, top3: Double(t3) / n, nearest: Double(near) / n,
                      autoRate: Double(auto) / n, autoPrecision: auto == 0 ? 1 : Double(autoRight) / Double(auto))
}

@Suite struct PlaceDetectionTests {
    @Test func normalizesJapaneseAndWidths() {
        #expect(NameMatcher.normalize("ｶﾌｪ") == NameMatcher.normalize("かふぇ"))
        #expect(NameMatcher.normalize("ＵＯＢＥＩ") == "uobei")
        #expect(NameMatcher.normalize("Café Kitsuné") == "cafekitsune")
    }

    @Test func findsNamesInSignsAcrossScripts() {
        #expect(NameMatcher.score(name: "一蘭", in: ["天然とんこつラーメン専門店 一蘭"]) == 1)
        #expect(NameMatcher.score(name: "Uobei", in: ["UOBEI 渋谷道玄坂店"]) == 1)
        #expect(NameMatcher.score(name: "Streamer Coffee", in: ["STREAMFR COFFEE"]) > 0.7)   // OCR misread
        #expect(NameMatcher.score(name: "なぎ", in: ["NAGI"]) == 1)                            // kana vs romaji
        #expect(NameMatcher.score(name: "Tower Records", in: ["Welcome"]) < 0.5)
    }

    @Test func groupsPhotosIntoStops() {
        let o = DenseBlock.origin, t = Date(timeIntervalSince1970: 1_790_000_000)
        let photos = [
            StopPhoto(id: "a", date: t, coordinate: o),
            StopPhoto(id: "b", date: t.addingTimeInterval(600), coordinate: offset(o, north: 10, east: 5)),
            StopPhoto(id: "c", date: t.addingTimeInterval(1200), coordinate: offset(o, north: 400, east: 0)),
            StopPhoto(id: "d", date: t.addingTimeInterval(9000), coordinate: offset(o, north: 400, east: 5)),
        ]
        let stops = StopFinder.stops(from: photos)
        #expect(stops.map { $0.photos.map(\.id) } == [["a", "b"], ["c"], ["d"]])
    }

    @Test func detectsWhereYouSlept() {
        let hotel = DenseBlock.venues[10].0
        // 23:00 and 08:00 local Tokyo time (solar), next to the hotel; lunch elsewhere.
        let day0 = Date(timeIntervalSince1970: 20_718 * 86400)   // 00:00 UTC
        func local(_ h: Double, dayOffset: Double = 0) -> Date { day0.addingTimeInterval((dayOffset * 24 + h - 139.7 / 15) * 3600) }
        let photos = [
            StopPhoto(id: "lunch", date: local(12.5), coordinate: offset(hotel.coordinate, north: 900, east: 0)),
            StopPhoto(id: "night", date: local(23), coordinate: offset(hotel.coordinate, north: 5, east: 3)),
            StopPhoto(id: "morning", date: local(8, dayOffset: 1), coordinate: offset(hotel.coordinate, north: -4, east: 6)),
        ]
        let stops = StopFinder.stops(from: photos)
        #expect(stops.filter(\.isOvernight).flatMap { $0.photos.map(\.id) }.sorted() == ["morning", "night"])
        let r = PlaceScorer().rank(stops.first { $0.isOvernight }!, candidates: DenseBlock.candidates)
        #expect(r.best?.candidate.id == "h1")
    }

    @Test func signInPhotoBeatsCloserNeighbour() {
        var rng = SeededRNG(state: 7)
        var photos = DenseBlock.visit(3, rng: &rng, day: 1, signRate: 0)
        // Put the photos right on top of a different restaurant, but a sign names the true one.
        for i in photos.indices { photos[i].coordinate = DenseBlock.venues[1].0.coordinate; photos[i].text = ["とんかつ まい泉 青山本店"] }
        let r = PlaceScorer().rank(StopFinder.makeStop(photos, id: "x"), candidates: DenseBlock.candidates)
        #expect(r.best?.candidate.id == "r4")
    }

    @Test func pastConfirmationsBreakTies() {
        var rng = SeededRNG(state: 11)
        var photos = DenseBlock.visit(0, rng: &rng, day: 2, signRate: 0)
        let mid = Coordinate.centroid(of: [DenseBlock.venues[0].0.coordinate, DenseBlock.venues[1].0.coordinate])
        for i in photos.indices { photos[i].coordinate = mid; photos[i].text = [] }
        let r = PlaceScorer().rank(StopFinder.makeStop(photos, id: "x"), candidates: DenseBlock.candidates, confirmations: ["r2": 3])
        #expect(r.best?.candidate.id == "r2")
    }

    /// The accuracy evaluation: 800 synthetic visits to a crowded Shibuya block.
    @Test func evaluationOnDenseBlock() {
        let typical = evaluate(trials: 800, signRate: 0.25, seed: 42)
        let noSigns = evaluate(trials: 800, signRate: 0, seed: 43)
        let badGPS = evaluate(trials: 800, signRate: 0.25, gpsBias: 30, seed: 44)
        func pct(_ x: Double) -> String { String(format: "%.0f%%", x * 100) }
        for (name, r) in [("typical (25% photos show a sign)", typical), ("no signs readable", noSigns), ("bad GPS, 30 m bias", badGPS)] {
            print("PLACE-EVAL \(name): top1 \(pct(r.top1)), top3 \(pct(r.top3)), nearest-pin baseline \(pct(r.nearest)), auto-filled \(pct(r.autoRate)) at \(pct(r.autoPrecision)) right")
        }
        #expect(typical.top1 > typical.nearest + 0.2)
        #expect(typical.top3 >= 0.85)
        #expect(typical.autoPrecision >= 0.95)
        #expect(noSigns.top1 > noSigns.nearest)
        #expect(badGPS.autoPrecision >= 0.9)
    }
}
