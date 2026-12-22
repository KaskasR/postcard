import Foundation

// MARK: - Place detection
// Which exact venue (restaurant, shop, museum, hotel...) a group of photos was taken at.
// Everything here is pure: the app feeds in photos with their on-device signals (GPS
// accuracy, scene labels, text read from signs and menus) and nearby places from Apple
// Maps, and gets back a ranked list with probabilities it can show as "Were you at X?".

/// What kind of place a venue is. Also the category chips on the review screen.
public enum PlaceKind: String, Sendable, Codable, CaseIterable, Hashable {
    case food, cafe, night, shop, sight, stay, nature, transit, other
}

/// One photo with everything the phone learned about it, without leaving the phone.
public struct StopPhoto: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var date: Date
    public var coordinate: Coordinate
    /// GPS accuracy radius in metres (PHAsset location.horizontalAccuracy), if known.
    public var accuracy: Double?
    /// Scene labels with confidence 0...1 (Vision image classification).
    public var labels: [String: Double]
    /// Lines of text read from the photo (signs, menus, receipts), any language.
    public var text: [String]

    public init(id: String, date: Date, coordinate: Coordinate, accuracy: Double? = nil,
                labels: [String: Double] = [:], text: [String] = []) {
        self.id = id; self.date = date; self.coordinate = coordinate
        self.accuracy = accuracy; self.labels = labels; self.text = text
    }
}

/// A stop: photos taken close together in place and time.
public struct PhotoStop: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var photos: [StopPhoto]
    public var center: Coordinate
    public var start: Date
    public var end: Date
    /// True when the stop is where the user slept (late night and next morning nearby).
    public var isOvernight: Bool

    /// Time spent, estimated: first to last photo plus a little either side.
    public var dwellMinutes: Double { end.timeIntervalSince(start) / 60 + 10 }

    /// Typical GPS error of the stop's centre, in metres. Errors within a burst are
    /// correlated (tall buildings bend the signal the same way), so more photos help only a little.
    public var centerAccuracy: Double {
        let accs = photos.compactMap(\.accuracy).filter { $0 > 0 }.sorted()
        let median = accs.isEmpty ? 25 : accs[accs.count / 2]
        return max(12, median / pow(Double(photos.count), 0.1))
    }
}

/// A nearby venue that might be the place.
public struct PlaceCandidate: Sendable, Hashable, Codable, Identifiable {
    public var id: String
    public var name: String
    public var kind: PlaceKind
    public var coordinate: Coordinate
    /// Other names (romaji, English, local script) that also count as a match.
    public var altNames: [String]

    public init(id: String, name: String, kind: PlaceKind, coordinate: Coordinate, altNames: [String] = []) {
        self.id = id; self.name = name; self.kind = kind; self.coordinate = coordinate; self.altNames = altNames
    }
}

public struct RankedPlace: Sendable, Hashable, Codable {
    public var candidate: PlaceCandidate
    /// Chance it's this place, 0...1 (all candidates plus "somewhere else" add up to 1).
    public var probability: Double
    public var distanceMeters: Double
    /// Human-readable reasons, e.g. "Name seen in a photo".
    public var reasons: [String]
}

public struct PlaceRanking: Sendable, Hashable, Codable {
    public var places: [RankedPlace]
    /// Chance it's none of the candidates.
    public var elsewhere: Double

    public var best: RankedPlace? { places.first }
    /// Sure enough to fill in without asking.
    public var isConfident: Bool {
        guard let b = places.first else { return false }
        let second = places.count > 1 ? places[1].probability : 0
        return b.probability >= PlaceScorer.autoAcceptProbability && b.probability - second >= PlaceScorer.autoAcceptMargin
    }
}

// MARK: - Stops from photos

public enum StopFinder {
    /// Splits a trip's photos into stops: a new stop starts after a long gap, or when the
    /// next photo is too far from the stop so far. Then marks where the user slept.
    public static func stops(from photos: [StopPhoto], maxGapMinutes: Double = 40, maxRadiusMeters: Double = 90) -> [PhotoStop] {
        let sorted = photos.sorted { $0.date < $1.date }
        var groups: [[StopPhoto]] = []
        for p in sorted {
            if var g = groups.last, let last = g.last {
                let center = Coordinate.centroid(of: g.map(\.coordinate))
                let gap = p.date.timeIntervalSince(last.date) / 60
                let d = p.coordinate.distanceKm(to: center) * 1000
                let slack = max(maxRadiusMeters, (p.accuracy ?? 0) * 1.5)
                if gap <= maxGapMinutes && d <= slack {
                    g.append(p); groups[groups.count - 1] = g; continue
                }
            }
            groups.append([p])
        }
        var stops = groups.enumerated().map { i, g in makeStop(g, id: "\(i)") }
        markOvernight(&stops)
        return stops
    }

    static func makeStop(_ g: [StopPhoto], id: String) -> PhotoStop {
        PhotoStop(id: id, photos: g, center: weightedCenter(g), start: g.first!.date, end: g.last!.date, isOvernight: false)
    }

    /// Centre weighted towards the photos with the best GPS fix.
    public static func weightedCenter(_ g: [StopPhoto]) -> Coordinate {
        var lat = 0.0, lon = 0.0, w = 0.0
        for p in g {
            let a = max(5, p.accuracy ?? 25), wi = 1 / (a * a)
            lat += p.coordinate.latitude * wi; lon += p.coordinate.longitude * wi; w += wi
        }
        return Coordinate(lat / w, lon / w)
    }

    /// Local hour of day, from the photo's longitude (solar time): close enough to tell
    /// breakfast from dinner without a time-zone database.
    public static func localHour(_ date: Date, longitude: Double) -> Double {
        let secs = date.timeIntervalSince1970 + longitude / 15 * 3600
        let h = secs.truncatingRemainder(dividingBy: 86400) / 3600
        return h < 0 ? h + 24 : h
    }

    /// A stop is overnight if a late-evening photo (after 8 pm) and the next morning's
    /// first photo (before 11 am) are both within 250 m of it.
    static func markOvernight(_ stops: inout [PhotoStop]) {
        let all = stops.flatMap(\.photos).sorted { $0.date < $1.date }
        var anchors: [Coordinate] = []
        for (a, b) in zip(all, all.dropFirst()) {
            let ha = localHour(a.date, longitude: a.coordinate.longitude)
            let hb = localHour(b.date, longitude: b.coordinate.longitude)
            let gapH = b.date.timeIntervalSince(a.date) / 3600
            let lateEvening = ha >= 20 || ha < 4
            if lateEvening && hb >= 4 && hb < 11 && gapH >= 4 && gapH <= 16 &&
                a.coordinate.distanceKm(to: b.coordinate) * 1000 <= 250 {
                anchors.append(Coordinate.centroid(of: [a.coordinate, b.coordinate]))
            }
        }
        guard !anchors.isEmpty else { return }
        for i in stops.indices {
            let h = localHour(stops[i].start, longitude: stops[i].center.longitude)
            let atNightTime = h >= 20 || h < 11
            if atNightTime && anchors.contains(where: { $0.distanceKm(to: stops[i].center) * 1000 <= 150 }) {
                stops[i].isOvernight = true
            }
        }
    }
}

// MARK: - Name matching (any script)

public enum NameMatcher {
    /// Words that name a kind of place or dish rather than one place ("ramen", "すし", "hotel"):
    /// a menu saying ラーメン says nothing about which ramen shop.
    static let generic: Set<String> = Set(["ramen", "sushi", "cafe", "coffee", "bar", "restaurant", "hotel", "shop", "store",
        "the", "and", "kitchen", "grill", "izakaya", "tonkatsu", "gyukatsu", "yakitori", "udon", "soba", "tempura", "curry",
        "bakery", "pizza", "burger", "tea", "house", "inn", "hostel", "museum", "park", "station", "market", "shibuya", "tokyo",
        "ラーメン", "らーめん", "寿司", "すし", "鮨", "カフェ", "かふぇ", "珈琲", "コーヒー", "バー", "ばー", "店", "屋", "ホテル", "ほてる",
        "居酒屋", "とんかつ", "牛かつ", "焼肉", "焼き鳥", "うどん", "そば", "食堂", "本店", "駅"].map { normalize($0) })
    public static func isGeneric(_ word: String) -> Bool { generic.contains(word) || word.count < 2 }

    /// Lowercase, full-width to half-width, katakana to hiragana, no accents, punctuation or spaces.
    public static func normalize(_ s: String) -> String {
        var t = s.precomposedStringWithCompatibilityMapping   // NFKC: ｶﾌｪ -> カフェ, ＡＢＣ -> ABC
        t = t.applyingTransform(.hiraganaToKatakana, reverse: true) ?? t
        t = t.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        return String(t.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    /// Romanised form, so a sign in kana matches a name in Latin letters and back.
    public static func latin(_ s: String) -> String {
        let t = s.applyingTransform(.toLatin, reverse: false) ?? s
        return normalize(t)
    }

    /// Words of a name, normalised (kana/kanji runs count as one word).
    public static func words(_ s: String) -> [String] {
        s.split(whereSeparator: { $0.isWhitespace || $0.isPunctuation || $0 == "・" || $0 == "-" })
            .map { normalize(String($0)) }.filter { !$0.isEmpty }
    }

    static func bigrams(_ s: String) -> [String] {
        let c = Array(s)
        guard c.count > 1 else { return c.map(String.init) }
        return (0..<(c.count - 1)).map { String(c[$0...$0 + 1]) }
    }

    /// Dice similarity of letter pairs, 0...1.
    static func dice(_ a: String, _ b: String) -> Double {
        let x = bigrams(a), y = bigrams(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        var pool: [String: Int] = [:]
        for g in y { pool[g, default: 0] += 1 }
        var hit = 0
        for g in x where (pool[g] ?? 0) > 0 { hit += 1; pool[g]! -= 1 }
        return 2 * Double(hit) / Double(x.count + y.count)
    }

    static func isCJK(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) }
    }

    /// How well a name shows up in text read from photos, 0...1. A name found whole inside
    /// a line scores 1; otherwise the best fuzzy match of the name against any stretch of a line.
    public static func score(name: String, in lines: [String]) -> Double {
        let n = normalize(name), nl = latin(name)
        let minLen = isCJK(n) ? 2 : 3
        guard n.count >= minLen else { return 0 }
        var best = 0.0
        for line in lines {
            let l = normalize(line), ll = latin(line)
            if l.contains(n) || (nl.count >= 3 && ll.contains(nl)) { return 1 }
            // Slide a window the size of the name over the line (OCR misreads a letter or two).
            for (hay, needle) in [(l, n), (ll, nl)] where needle.count >= minLen && hay.count >= minLen {
                let h = Array(hay), w = needle.count
                if h.count <= w { best = max(best, dice(hay, needle)); continue }
                for i in 0...(h.count - w) { best = max(best, dice(String(h[i..<i + w]), needle)) }
            }
        }
        return best
    }
}

// MARK: - Scoring

/// Turns what a photo shows (labels) into how much it looks like each kind of place.
public enum SceneKinds {
    static let hints: [PlaceKind: [String]] = [
        .food: ["food", "meal", "dish", "sushi", "ramen", "noodle", "pizza", "burger", "dining", "restaurant", "bowl", "plate", "dessert", "sashimi", "tempura", "soup", "salad", "bread", "meat", "barbecue", "dumpling", "tableware", "chopsticks"],
        .cafe: ["coffee", "cafe", "latte", "cappuccino", "tea", "cake", "pastry", "cup", "espresso", "dessert"],
        .night: ["bar", "cocktail", "beer", "wine", "nightclub", "concert", "drink", "liquor", "night"],
        .shop: ["store", "shop", "retail", "clothing", "shelf", "supermarket", "mall", "shoe", "merchandise", "market"],
        .sight: ["museum", "temple", "shrine", "monument", "statue", "painting", "art", "architecture", "castle", "tower", "church", "sculpture", "exhibit", "gallery", "palace"],
        .stay: ["bedroom", "bed", "hotel", "room", "interior_room", "pillow", "lobby", "bathroom"],
        .nature: ["mountain", "beach", "forest", "lake", "park", "garden", "sky", "tree", "waterfall", "ocean", "flower", "river", "hiking"],
        .transit: ["train", "station", "airport", "airplane", "subway", "bus", "platform", "railway"],
    ]

    /// 0...1 per kind, from the strongest matching label across the stop's photos.
    public static func scores(_ photos: [StopPhoto]) -> [PlaceKind: Double] {
        var out: [PlaceKind: Double] = [:]
        for p in photos {
            for (label, conf) in p.labels {
                let l = label.lowercased()
                for (kind, words) in hints where words.contains(where: { l.contains($0) }) {
                    out[kind] = max(out[kind] ?? 0, conf)
                }
            }
        }
        return out
    }
}

public struct PlaceScorer: Sendable {
    public struct Weights: Sendable {
        public var distance = 1.0
        public var nameInPhoto = 9.0
        public var scene = 2.2
        public var timeOfDay = 0.8
        public var dwell = 0.5
        public var overnight = 4.0
        public var history = 1.5
        public var unlabelled = -1.2
        /// Logit of "somewhere else" (a place Apple Maps didn't list).
        public var elsewhere = -3.5
        public init() {}
    }

    public static let autoAcceptProbability = 0.72
    public static let autoAcceptMargin = 0.4

    public var weights: Weights
    public init(weights: Weights = Weights()) { self.weights = weights }

    /// How likely each kind of place is at a local hour (0...1, rough).
    static func timePrior(_ kind: PlaceKind, hour h: Double) -> Double {
        func bump(_ c: Double, _ w: Double) -> Double {
            let d = min(abs(h - c), 24 - abs(h - c)); return exp(-d * d / (2 * w * w))
        }
        switch kind {
        case .food: return 0.15 + 0.85 * max(bump(12.5, 1.5), bump(19, 1.8), 0.5 * bump(8, 1.2))
        case .cafe: return 0.15 + 0.85 * max(bump(10, 2.5), bump(15, 2))
        case .night: return 0.08 + 0.92 * bump(22, 2.5)
        case .shop: return 0.1 + 0.9 * bump(15, 4)
        case .sight, .nature: return 0.08 + 0.92 * bump(13.5, 3.5)
        case .stay: return 0.1 + 0.9 * max(bump(23, 3), bump(7.5, 2))
        case .transit, .other: return 0.5
        }
    }

    /// How usual a visit of this length is for the kind (0...1, rough).
    static func dwellPrior(_ kind: PlaceKind, minutes m: Double) -> Double {
        func around(_ lo: Double, _ hi: Double) -> Double {
            m < lo ? 0.3 + 0.7 * m / lo : m > hi ? max(0.2, hi / m) : 1
        }
        switch kind {
        case .food: return around(25, 120)
        case .cafe: return around(12, 90)
        case .night: return around(30, 240)
        case .shop: return around(5, 60)
        case .sight: return around(20, 240)
        case .nature: return around(20, 300)
        case .stay, .transit, .other: return 0.7
        }
    }

    /// Ranks the candidates for a stop.
    /// - Parameter confirmations: how many times the user (or friends) confirmed each candidate id before.
    public func rank(_ stop: PhotoStop, candidates: [PlaceCandidate], confirmations: [String: Int] = [:]) -> PlaceRanking {
        guard !candidates.isEmpty else { return PlaceRanking(places: [], elsewhere: 1) }
        let w = weights
        let scene = SceneKinds.scores(stop.photos)
        let lines = stop.photos.flatMap(\.text)
        let hour = StopFinder.localHour(stop.start.addingTimeInterval(stop.end.timeIntervalSince(stop.start) / 2),
                                        longitude: stop.center.longitude)
        let sigma = stop.centerAccuracy
        // Words shared by several nearby names ("ramen", "cafe", "store") prove nothing.
        var wordCount: [String: Int] = [:]
        for c in candidates { for word in Set(([c.name] + c.altNames).flatMap(NameMatcher.words)) { wordCount[word, default: 0] += 1 } }

        var logits: [(PlaceCandidate, Double, Double, [String])] = []
        for c in candidates {
            var reasons: [String] = []
            let d = c.coordinate.distanceKm(to: stop.center) * 1000
            // Venues have a size; a photo inside a big museum is far from its pin.
            let venue: Double = [.sight, .nature, .stay, .transit].contains(c.kind) ? 45 : 12
            let s = sqrt(sigma * sigma + venue * venue)
            var z = -w.distance * d * d / (2 * s * s)

            // Name seen in the photos: the strongest clue there is.
            if !lines.isEmpty {
                var best = 0.0
                for n in [c.name] + c.altNames {
                    // The name without its generic words ("Ramen Nagi" -> "Nagi").
                    let core = NameMatcher.words(n).filter { !NameMatcher.isGeneric($0) }.joined()
                    if !core.isEmpty { best = max(best, NameMatcher.score(name: core, in: lines)) }
                    let distinctive = NameMatcher.words(n).filter { (wordCount[$0] ?? 0) <= 1 && !NameMatcher.isGeneric($0) }
                    for word in distinctive { best = max(best, 0.95 * NameMatcher.score(name: word, in: lines)) }
                }
                if best >= 0.72 { z += w.nameInPhoto * (best - 0.5) * 2; reasons.append("Name seen in a photo") }
            }

            // What the photos show.
            if let s = scene[c.kind] { z += w.scene * s; if s > 0.5 { reasons.append("Photos look like a \(c.kind.rawValue) spot") } }
            if c.kind == .cafe, let f = scene[.food] { z += w.scene * 0.4 * f }
            if c.kind == .food, let f = scene[.cafe] { z += w.scene * 0.3 * f }

            // Unlabelled businesses (offices, builders) and stations are rarely what a trip remembers.
            if c.kind == .other { z += w.unlabelled } else if c.kind == .transit { z += w.unlabelled / 2 }
            z += w.timeOfDay * log(Self.timePrior(c.kind, hour: hour))
            if !stop.isOvernight { z += w.dwell * log(Self.dwellPrior(c.kind, minutes: stop.dwellMinutes)) }

            if stop.isOvernight {
                z += c.kind == .stay ? w.overnight : -w.overnight * 0.25
                if c.kind == .stay { reasons.append("You were here late and the next morning") }
            }
            if let n = confirmations[c.id], n > 0 { z += w.history * log(1 + Double(n)); reasons.append("Confirmed before") }
            if d < 25 { reasons.append("\(Int(d)) m from your photos") }
            logits.append((c, z, d, reasons))
        }
        let top = max(logits.map(\.1).max() ?? 0, w.elsewhere)
        let exps = logits.map { exp($0.1 - top) }
        let other = exp(w.elsewhere - top)
        let total = exps.reduce(other, +)
        let places = zip(logits, exps).map { l, e in
            RankedPlace(candidate: l.0, probability: e / total, distanceMeters: l.2, reasons: l.3)
        }.sorted { $0.probability > $1.probability }
        return PlaceRanking(places: places, elsewhere: other / total)
    }
}
