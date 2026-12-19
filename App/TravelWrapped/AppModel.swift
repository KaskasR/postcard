import Foundation
import Observation
import SwiftUI
import TripCore

@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case onboarding
        case scanning(String, Double?)
        case denied
        case limited
        case empty
        case ready
    }

    enum Tab: Hashable { case home, explore, trips, passport, settings }

    var phase: Phase = .onboarding
    var tab: Tab = .home
    var year = Calendar.current.component(.year, from: Date())
    var isDemo = false
    /// Shows the review sheet (photos that may not be yours).
    var showReview = false
    var showReel = false

    private(set) var timeline: TravelTimeline?
    private(set) var routes: [Int: [Coordinate]] = [:]
    private(set) var names: [Int: PlaceName] = [:]
    private var points: [PhotoPoint] = []
    private(set) var rejectedPhotos: Set<String> = []
    private(set) var confirmedPhotos: Set<String> = []

    private let scanner = PhotoScanner()
    private let namer = PlaceNamer()

    /// Local-area radius (km): stays within it count as home. Settings slider.
    var homeRadiusKm: Double = UserDefaults.standard.object(forKey: "homeRadiusKm") as? Double ?? 200 {
        didSet { UserDefaults.standard.set(homeRadiusKm, forKey: "homeRadiusKm") }
    }

    var engine: TripEngine {
        var e = TripEngine()
        e.config.homeRadiusKm = homeRadiusKm
        return e
    }

    init() {
        if let saved = Self.loadSaved() {
            points = saved.points; year = saved.year
            rejectedPhotos = saved.rejected; confirmedPhotos = saved.confirmed
            phase = .ready
            Task { await reanalyze() }
        }
    }

    // MARK: Derived

    var reviewQueue: [Visit] {
        timeline?.visits.filter { v in
            v.needsReview && !v.photoIDs.allSatisfy { confirmedPhotos.contains($0) }
        } ?? []
    }

    var story: Story? { timeline.map { Story(timeline: $0, title: "\(String(year)) in travel", routes: routes) } }

    func tripStory(_ trip: Trip) -> Story? {
        guard let tl = timeline else { return nil }
        let main = trip.visitIDs.compactMap { tl.visit($0) }.filter { $0.placeID != tl.homePlaceID }
        var name = main.first.map { tl.label(for: $0.placeID, homeCountryCode: tl.homeCountryCode) } ?? "Trip"
        // Several cities in one foreign country: "Japan" says it better than the first city.
        let places = Set(main.map(\.placeID)).compactMap { place($0)?.name }
        let countries = Set(places.compactMap(\.countryCode))
        if Set(main.map(\.placeID)).count > 1, countries.count == 1, countries.first != tl.homeCountryCode,
           let country = places.first?.country {
            name = country
        }
        return Story(timeline: tl, title: name, legIDs: Set(trip.legIDs), routes: routes)
    }

    func label(_ placeID: Int) -> String {
        guard let tl = timeline else { return "" }
        return tl.label(for: placeID, homeCountryCode: tl.homeCountryCode)
    }

    func place(_ id: Int) -> Place? { timeline.flatMap { id < $0.places.count ? $0.places[id] : nil } }

    // MARK: Actions

    func start() async {
        isDemo = false
        phase = .scanning("Asking for photo access…", nil)
        switch await PhotoScanner.requestAccess() {
        case .denied: phase = .denied; return
        case .limited: phase = .limited; return
        case .full: break
        }

        phase = .scanning("Reading where your photos were taken…", 0.15)
        let cal = Calendar.current
        let start = cal.date(from: DateComponents(year: year, month: 1, day: 1))!
        let end = cal.date(from: DateComponents(year: year + 1, month: 1, day: 1))!
        let scanner = self.scanner
        var pts = await Task.detached(priority: .userInitiated) { scanner.scan(from: start, to: end) }.value
        guard pts.count >= 5 else { phase = .empty; return }

        // First pass finds suspicious photos; read EXIF only for those plus an even sample.
        let engine = self.engine
        let first = await Task.detached { engine.analyze(pts) }.value
        phase = .scanning("Checking which photos are yours…", 0.4)
        await scanner.enrich(&pts, ids: Self.enrichmentIDs(points: pts, timeline: first))
        points = pts
        rejectedPhotos = []; confirmedPhotos = []

        phase = .scanning("Naming places…", 0.6)
        await reanalyze()
        save()
        phase = .ready
        tab = .home
        if !reviewQueue.isEmpty { showReview = true }
    }

    /// Skip the photo library and show a made-up year.
    func loadDemo() async {
        isDemo = true
        year = 2026
        points = DemoData.points(year: year)
        rejectedPhotos = []; confirmedPhotos = []
        await reanalyze()
        phase = .ready
        tab = .home
    }

    func confirm(_ visit: Visit) {
        confirmedPhotos.formUnion(visit.photoIDs)
        save()
    }

    func reject(_ visit: Visit) {
        rejectedPhotos.formUnion(visit.photoIDs)
        save()
        Task { await reanalyze() }
    }

    func setRadius(_ km: Double) {
        homeRadiusKm = km
        Task { await reanalyze() }
    }

    func reanalyze() async {
        guard !points.isEmpty else { return }
        let engine = isDemo ? TripEngine(config: self.engine.config, calendar: DemoData.utc) : self.engine
        let pts = points, rejected = self.rejectedPhotos
        var tl = await Task.detached { engine.analyze(pts, rejectedPhotoIDs: rejected) }.value
        if isDemo {
            names = DemoData.names(for: tl)
        } else {
            // Name each place where most of its photos were taken, not at the average of
            // its visits (two nearby cities merged into one place average to a town between them).
            let used = Set(tl.usedPlaceIDs)
            let anchors: [Place] = tl.places.filter { used.contains($0.id) }.map { p in
                var p = p
                if let v = tl.visits.filter({ $0.placeID == p.id }).max(by: { $0.photoIDs.count < $1.photoIDs.count }) {
                    p.center = v.center
                }
                return p
            }
            names = await namer.names(for: anchors)
        }
        tl.applyNames(names)
        timeline = tl
        routes = await Self.loadRoutes(for: tl)
    }

    func reset() {
        timeline = nil; points = []; routes = [:]; isDemo = false
        rejectedPhotos = []; confirmedPhotos = []
        try? FileManager.default.removeItem(at: Self.saveURL)
        phase = .onboarding
    }

    /// Road geometry for every drive/train leg (cached after the first time).
    static func loadRoutes(for tl: TravelTimeline) async -> [Int: [Coordinate]] {
        var out: [Int: [Coordinate]] = [:]
        await withTaskGroup(of: (Int, [Coordinate]?).self) { group in
            for leg in tl.legs where leg.transport != .flight {
                group.addTask { (leg.id, await RouteService.shared.route(from: leg.from, to: leg.to)) }
            }
            for await (id, r) in group { if let r { out[id] = r } }
        }
        return out
    }

    /// ~150 evenly spaced photos (to learn the user's own camera models) plus every photo
    /// in a visit that already looks doubtful.
    nonisolated static func enrichmentIDs(points: [PhotoPoint], timeline: TravelTimeline) -> Set<String> {
        var ids = Set<String>()
        let step = max(points.count / 150, 1)
        for i in stride(from: 0, to: points.count, by: step) { ids.insert(points[i].id) }
        let visitCounts = Dictionary(grouping: timeline.visits, by: \.placeID).mapValues(\.count)
        for v in timeline.visits where v.needsReview || (visitCounts[v.placeID] == 1 && v.photoIDs.count <= 3) {
            ids.formUnion(v.photoIDs)
        }
        for (id, verdict) in timeline.verdicts {
            if case .needsReview = verdict { ids.insert(id) }
        }
        return Set(ids.prefix(600))
    }

    // MARK: Persistence (metadata only: ids, dates, coordinates — never pixels)

    private struct Saved: Codable {
        var year: Int
        var points: [PhotoPoint]
        var rejected: Set<String>
        var confirmed: Set<String>
    }

    private static var saveURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("scan.v1.json")
    }

    private func save() {
        guard !isDemo else { return }
        let saved = Saved(year: year, points: points, rejected: rejectedPhotos, confirmed: confirmedPhotos)
        if let data = try? JSONEncoder().encode(saved) { try? data.write(to: Self.saveURL, options: .atomic) }
    }

    private static func loadSaved() -> Saved? {
        guard let data = try? Data(contentsOf: saveURL) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }
}
