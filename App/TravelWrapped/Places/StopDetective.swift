import Foundation
import TripCore

/// One stop of a trip and what the user said about it. Saved on the phone only.
struct StopEntry: Codable, Identifiable, Hashable {
    enum Rating: String, Codable, CaseIterable { case loved, fine, skip }
    enum State: String, Codable { case looking, auto, confirmed, needsAnswer, nothingNearby }

    var id: String
    var photoIDs: [String]
    var start: Date
    var end: Date
    var center: Coordinate
    var isOvernight: Bool
    var ranking: PlaceRanking?
    var state: State = .looking
    var place: PlaceCandidate?
    var kind: PlaceKind?
    var rating: Rating?
    var tip: String = ""

    var dwellMinutes: Double { end.timeIntervalSince(start) / 60 + 10 }
    var isSettled: Bool { state == .auto || state == .confirmed }
}

/// Runs place detection for one trip: photos -> stops -> on-device signals -> Apple Maps
/// venues nearby -> ranked guesses. Confident stops are filled in; the rest wait for the user.
@MainActor
@Observable
final class StopDetective {
    private(set) var entries: [StopEntry] = []
    private(set) var isWorking = false
    private(set) var done = 0
    let key: String
    private var run: Task<Void, Never>?

    init(key: String) {
        self.key = key
        entries = StopStore.load(key) ?? []
    }

    var autoCount: Int { entries.filter { $0.state == .auto }.count }
    var toCheck: Int { entries.filter { $0.state == .needsAnswer }.count }

    /// Starts detection unless results were saved earlier (or `fresh` asks to redo it).
    func start(points: [PhotoPoint], fresh: Bool = false) {
        guard fresh || entries.isEmpty || entries.contains(where: { $0.state == .looking }), !isWorking else { return }
        run?.cancel()
        // Keep the user's answers; when resuming an unfinished run, keep everything already found.
        let keep = entries.filter { fresh ? $0.state == .confirmed : $0.state != .looking }
        let previous = Dictionary(keep.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        run = Task { await detect(points: points, keep: previous) }
    }

    private func detect(points: [PhotoPoint], keep: [String: StopEntry]) async {
        isWorking = true
        done = 0
        defer { isWorking = false; save() }
        let acc = PhotoSignals.accuracies(ids: points.map(\.id))
        let photos = points.map { StopPhoto(id: $0.id, date: $0.date, coordinate: $0.coordinate, accuracy: acc[$0.id]) }
        let stops = StopFinder.stops(from: photos)
        entries = stops.map { s in
            keep[s.photos[0].id] ?? StopEntry(id: s.photos[0].id, photoIDs: s.photos.map(\.id), start: s.start, end: s.end,
                                              center: s.center, isOvernight: s.isOvernight)
        }
        let history = StopStore.confirmationCounts()
        for (i, var stop) in stops.enumerated() {
            if Task.isCancelled { return }
            guard entries.indices.contains(i), entries[i].state == .looking else { done += 1; continue }
            // A few photos per stop are enough to read signs and see the scene.
            let sample = [0, stop.photos.count / 2, stop.photos.count - 1].reduce(into: [Int]()) { if !$0.contains($1) { $0.append($1) } }
            for j in sample {
                if let r = await PhotoSignals.analyze(id: stop.photos[j].id) {
                    stop.photos[j].labels = r.labels
                    stop.photos[j].text = r.text
                }
            }
            let candidates = await PlaceLookup.shared.candidates(near: stop.center) ?? []
            let ranking = PlaceScorer().rank(stop, candidates: candidates, confirmations: history)
            var e = entries[i]
            e.ranking = ranking
            if ranking.places.isEmpty {
                e.state = .nothingNearby
            } else if ranking.isConfident, let best = ranking.best {
                e.state = .auto
                e.place = best.candidate
                e.kind = best.candidate.kind
            } else {
                e.state = .needsAnswer
                e.kind = ranking.best?.candidate.kind
            }
            entries[i] = e
            done += 1
            if done % 8 == 0 { save() }
        }
        await PlaceLookup.shared.save()
    }

    // MARK: Answers

    func update(_ id: String, _ change: (inout StopEntry) -> Void) {
        guard let i = entries.firstIndex(where: { $0.id == id }) else { return }
        change(&entries[i])
        save()
    }

    func confirm(_ id: String, place: PlaceCandidate) {
        update(id) { e in
            e.place = place
            e.state = .confirmed
            e.kind = place.kind == .other ? nil : place.kind
        }
    }

    func reopen(_ id: String) {
        update(id) { $0.state = .needsAnswer }
    }

    /// Stops work when the screen closes; what was found is saved and the rest resumes next time.
    func stop() { run?.cancel(); run = nil }

    func save() { StopStore.save(entries, key: key) }
}

/// Saved answers, one JSON file per trip in Application Support.
enum StopStore {
    static var folder: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("StopReviews", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func url(_ key: String) -> URL {
        folder.appendingPathComponent(key.replacingOccurrences(of: "/", with: "_") + ".json")
    }

    static func load(_ key: String) -> [StopEntry]? {
        guard let data = try? Data(contentsOf: url(key)) else { return nil }
        return try? JSONDecoder().decode([StopEntry].self, from: data)
    }

    static func save(_ entries: [StopEntry], key: String) {
        guard let data = try? JSONEncoder().encode(entries) else { return }
        try? data.write(to: url(key), options: .atomic)
    }

    /// Places the user confirmed on any trip, counted: a favourite café wins close calls next time.
    static func confirmationCounts() -> [String: Int] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        var out: [String: Int] = [:]
        for f in files where f.pathExtension == "json" {
            guard let data = try? Data(contentsOf: f), let list = try? JSONDecoder().decode([StopEntry].self, from: data) else { continue }
            for e in list where e.state == .confirmed { if let p = e.place { out[p.id, default: 0] += 1 } }
        }
        return out
    }
}
