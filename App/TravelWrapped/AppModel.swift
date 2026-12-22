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

    enum Tab: Hashable { case arrivals, explore, you, settings }

    var phase: Phase = .onboarding
    var tab: Tab = .arrivals
    /// The year on show, or `AppModel.allYears` (0) for every photo ever.
    var year = Calendar.current.component(.year, from: Date()) {
        didSet { Date.pcRangeShowsYear = year == Self.allYears }
    }
    static let allYears = 0
    var isAllYears: Bool { year == Self.allYears }
    /// "2026", or "All years".
    var yearTitle: String { isAllYears ? "All years" : String(year) }
    /// The reel's title: "2026 in travel", or "All my travels".
    var reelTitle: String { isAllYears ? "All my travels" : "\(String(year)) in travel" }
    var isDemo = false
    /// Shows the review sheet (photos that may not be yours).
    var showReview = false
    var showReel = false

    private(set) var timeline: TravelTimeline? {
        didSet { revision += 1; sharedLabels = timeline.map(Self.sharedLabels) ?? [] }
    }
    /// Labels two or more places would share ("Hawaii" for Honolulu and Kula): those
    /// places go by their city name instead, so no two pins or stops read the same.
    private var sharedLabels: Set<String> = []
    private(set) var routes: [Int: [Coordinate]] = [:] { didSet { revision += 1 } }
    /// Bumped whenever the trips or routes change (the video rebuilds itself).
    private(set) var revision = 0
    private(set) var names: [Int: PlaceName] = [:]
    private var points: [PhotoPoint] = []
    /// Photos rejected before the removed-items bin existed (kept for old saves).
    private var legacyRejected: Set<String> = []
    private(set) var confirmedPhotos: Set<String> = []
    /// The look of the globe and the videos (map style is stored separately). Shared by the
    /// Globe tab and the video player, so a change in one shows in the other.
    var reelOptions: ReelOptions = .current {
        didSet { if reelOptions != oldValue { ReelOptions.current = reelOptions } }
    }
    /// Trips and stops the user removed ("Not my trip", "Not me"). Restorable.
    private(set) var removed: [RemovedItem] = []
    /// The user's own choice of transport per leg (keyed by `Leg.key`).
    private(set) var transportOverrides: [String: Transport] = [:]
    /// Transport the app worked out itself: a "drive" with no road (an island hop) becomes a
    /// flight, or a boat for a short crossing. Never saved; the user's own choice wins.
    private var autoTransport: [String: Transport] = [:]
    /// Photos the user picked to show when the video arrives at a stop.
    private(set) var pickedPhotos: Set<String> = []
    /// The latest removal, for the Undo toast.
    var lastRemoved: RemovedItem?
    /// Bumped on every re-analysis; results from an older one are thrown away.
    private var analysisGeneration = 0

    /// Every photo that's out: the bin plus old rejections.
    var rejectedPhotos: Set<String> {
        removed.reduce(into: legacyRejected) { $0.formUnion($1.photoIDs) }
    }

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
            legacyRejected = saved.rejected; confirmedPhotos = saved.confirmed
            removed = saved.removed ?? []
            transportOverrides = (saved.transport ?? [:]).compactMapValues(Transport.init(rawValue:))
            pickedPhotos = saved.picked ?? []
            editsByYear = Self.loadEdits()
            // Saves from before edits were kept per year: this year's edits are the ones above.
            if editsByYear[year] == nil { editsByYear[year] = currentEdits }
            phase = .ready
            Task { await reanalyze() }
        }
    }

    // MARK: Derived

    /// Doubtful stops still to check. A stop leaves the queue the moment any of its photos is
    /// confirmed or removed (before re-analysis finishes), and the engine never flags a
    /// confirmed photo again, so an answered card can't come back.
    var reviewQueue: [Visit] {
        let rejected = rejectedPhotos
        return timeline?.visits.filter { v in
            v.needsReview && !v.photoIDs.contains(where: { confirmedPhotos.contains($0) || rejected.contains($0) })
        } ?? []
    }

    /// Every photo on show (removed ones left out), each where it was really taken.
    var visiblePoints: [PhotoPoint] {
        let r = rejectedPhotos
        return r.isEmpty ? points : points.filter { !r.contains($0.id) }
    }

    /// Identifies what's on show, for caches keyed by scope ("2026", "all", "demo").
    /// A trip's photos away from home, for stop detection (Review stops).
    func tripPoints(_ trip: Trip) -> [PhotoPoint] {
        guard let tl = timeline else { return [] }
        let ids = Set(tl.visits(in: trip).filter { $0.placeID != tl.homePlaceID }.flatMap(\.photoIDs))
        return points.filter { ids.contains($0.id) }
    }

    var scopeKey: String { isDemo ? "demo" : isAllYears ? "all" : String(year) }

    var story: Story? { story(options: ReelOptions.current) }

    func story(options: ReelOptions) -> Story? {
        timeline.map { Story(timeline: $0, title: reelTitle, routes: routes, options: options, picks: pickedPhotos,
                              label: { self.label($0) }, cover: coverPhoto) }
    }

    func tripStory(_ trip: Trip, options: ReelOptions = .current) -> Story? {
        guard let tl = timeline else { return nil }
        let main = trip.visitIDs.compactMap { tl.visit($0) }.filter { $0.placeID != tl.homePlaceID }
        var name = main.first.map { label($0.placeID) } ?? "Trip"
        // Several cities in one foreign country: "Japan" says it better than the first city.
        let places = Set(main.map(\.placeID)).compactMap { place($0)?.name }
        let countries = Set(places.compactMap(\.countryCode))
        if Set(main.map(\.placeID)).count > 1, countries.count == 1, countries.first != tl.homeCountryCode,
           let country = places.first?.country {
            name = country
        } else if Set(main.map(\.placeID)).count > 1,
                  let summary = Insights.trips(tl, picks: pickedPhotos, label: { label($0) }).first(where: { $0.trip.id == trip.id }) {
            // Several countries: the same "London · Paris · Rome" title as the trips list.
            name = summary.title
        }
        let cover = Insights.trips(tl, picks: pickedPhotos, label: { label($0) }).first(where: { $0.trip.id == trip.id })?.heroPhotoID
        return Story(timeline: tl, title: name, legIDs: Set(trip.legIDs), routes: routes, options: options, picks: pickedPhotos,
                     label: { self.label($0) }, cover: cover)
    }

    /// The trip that was happening on `date` (trip ids change when trips are edited).
    func trip(on date: Date) -> Trip? {
        timeline?.trips.first { $0.start <= date && date <= $0.end }
    }

    func story(for source: ReelSource, options: ReelOptions) -> Story? {
        switch source {
        case .year: return story(options: options)
        case .trip(let date): return trip(on: date).flatMap { tripStory($0, options: options) }
        }
    }

    func label(_ placeID: Int) -> String {
        guard let tl = timeline else { return "" }
        let l = tl.label(for: placeID, homeCountryCode: tl.homeCountryCode)
        if sharedLabels.contains(l), let city = place(placeID)?.name?.city { return city }
        return l
    }

    private static func sharedLabels(_ tl: TravelTimeline) -> Set<String> {
        var seen = Set<String>(), shared = Set<String>()
        for id in tl.usedPlaceIDs {
            let l = tl.label(for: id, homeCountryCode: tl.homeCountryCode)
            if !seen.insert(l).inserted { shared.insert(l) }
        }
        return shared
    }

    // MARK: Reel cover

    /// Cover photos the user chose from their camera roll, per year (0 = All years).
    private(set) var covers: [Int: String] = (UserDefaults.standard.dictionary(forKey: "reelCovers") as? [String: String] ?? [:])
        .reduce(into: [:]) { if let y = Int($1.key) { $0[y] = $1.value } }

    /// The reel's cover: your pick, else the first trip's photo.
    var coverPhoto: String? {
        if let c = covers[year] { return c }
        guard let tl = timeline else { return nil }
        return Insights.trips(tl, picks: pickedPhotos) { self.label($0) }.first(where: { $0.heroPhotoID != nil })?.heroPhotoID
    }

    var hasCustomCover: Bool { covers[year] != nil }

    func setCover(_ id: String?) {
        covers[year] = id
        UserDefaults.standard.set(Dictionary(uniqueKeysWithValues: covers.map { (String($0.key), $0.value) }), forKey: "reelCovers")
        revision += 1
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
        let start = isAllYears ? .distantPast : cal.date(from: DateComponents(year: year, month: 1, day: 1))!
        let end = isAllYears ? .distantFuture : cal.date(from: DateComponents(year: year + 1, month: 1, day: 1))!
        Task { await PhotoStats.shared.refresh() }
        let scanner = self.scanner
        var pts = await Task.detached(priority: .userInitiated) { scanner.scan(from: start, to: end) }.value
        guard pts.count >= 5 else { phase = .empty; return }

        // First pass finds suspicious photos; read EXIF only for those plus an even sample.
        let engine = self.engine
        let first = await Task.detached { engine.analyze(pts) }.value
        phase = .scanning("Checking which photos are yours…", 0.4)
        await scanner.enrich(&pts, ids: Self.enrichmentIDs(points: pts, timeline: first))
        points = pts
        // Each year keeps its own edits: coming back to a year brings them all back.
        loadEdits(for: year)

        phase = .scanning("Naming places…", 0.6)
        await reanalyze()
        save()
        phase = .ready
        tab = .arrivals
        if !reviewQueue.isEmpty { showReview = true }
    }

    /// Skip the photo library and show a made-up year.
    func loadDemo() async {
        isDemo = true
        year = 2026
        points = DemoData.points(year: year, strays: ProcessInfo.processInfo.arguments.contains("-demoStrays"))
        PhotoStats.shared.setDemo(points.map(\.date), calendar: DemoData.utc)
        clearEdits()
        await reanalyze()
        phase = .ready
        tab = .arrivals
    }

    private func clearEdits() {
        legacyRejected = []; confirmedPhotos = []; removed = []; transportOverrides = [:]; pickedPhotos = []
        autoTransport = [:]
        lastRemoved = nil
    }

    // MARK: Edits per year

    /// Everything the user changed about one year: removed trips and stops, confirmed
    /// photos, transport choices and the photos picked for the video.
    struct YearEdits: Codable, Equatable {
        var rejected: Set<String> = []
        var confirmed: Set<String> = []
        var removed: [RemovedItem] = []
        var transport: [String: String] = [:]
        var picked: Set<String> = []
    }

    /// Edits for every year the user has worked on (the current year's live copy is in the
    /// properties above, and is written back here on every save).
    private var editsByYear: [Int: YearEdits] = [:]

    private var currentEdits: YearEdits {
        YearEdits(rejected: legacyRejected, confirmed: confirmedPhotos, removed: removed,
                  transport: transportOverrides.mapValues(\.rawValue), picked: pickedPhotos)
    }

    private func loadEdits(for year: Int) {
        clearEdits()
        guard let e = year == Self.allYears ? mergedEdits : editsByYear[year] else { return }
        legacyRejected = e.rejected; confirmedPhotos = e.confirmed; removed = e.removed
        transportOverrides = e.transport.compactMapValues(Transport.init(rawValue:))
        pickedPhotos = e.picked
    }

    /// Every year's edits together (for All years).
    private var mergedEdits: YearEdits? {
        let years = editsByYear.filter { $0.key != Self.allYears }.values
        guard !years.isEmpty else { return nil }
        var m = YearEdits()
        var seen = Set<UUID>()
        for e in years {
            m.rejected.formUnion(e.rejected); m.confirmed.formUnion(e.confirmed); m.picked.formUnion(e.picked)
            m.transport.merge(e.transport) { a, _ in a }
            for item in e.removed where seen.insert(item.id).inserted { m.removed.append(item) }
        }
        m.removed.sort { $0.removedAt > $1.removedAt }
        return m
    }

    /// All years' edits go back to the years they belong to (by each photo's date), so a
    /// change made while looking at every year shows in that single year too, and back.
    private func splitEditsByYear() {
        let cal = Calendar.current
        var yearOf: [String: Int] = [:]
        for p in points { yearOf[p.id] = cal.component(.year, from: p.date) }
        var out: [Int: YearEdits] = [:]
        func add(_ ids: Set<String>, _ kp: WritableKeyPath<YearEdits, Set<String>>) {
            for id in ids { if let y = yearOf[id] { out[y, default: YearEdits()][keyPath: kp].insert(id) } }
        }
        add(legacyRejected, \.rejected); add(confirmedPhotos, \.confirmed); add(pickedPhotos, \.picked)
        for item in removed {
            let ys = Set(item.photoIDs.compactMap { yearOf[$0] })
            for y in ys.isEmpty ? [cal.component(.year, from: item.start)] : Array(ys) { out[y, default: YearEdits()].removed.append(item) }
        }
        for (key, t) in transportOverrides {
            let first = String(key.split(separator: ">").first ?? "")
            if let y = yearOf[first] { out[y, default: YearEdits()].transport[key] = t.rawValue }
        }
        // Years with photos in this scan are replaced; other years (none, when scanning all) stay.
        for y in Set(yearOf.values) { editsByYear[y] = out[y] ?? YearEdits() }
    }

    func confirm(_ visit: Visit) {
        confirmedPhotos.formUnion(visit.photoIDs)
        save()
        Task { await reanalyze() }
    }

    /// "Not me" on a doubtful stop: it goes to the bin, so it can be restored.
    func reject(_ visit: Visit) {
        remove(kind: .stop, title: label(visit.placeID), flag: place(visit.placeID)?.name?.flag,
               start: visit.start, end: visit.end, photoIDs: visit.photoIDs, wasDoubtful: visit.needsReview)
    }

    /// Two trips split by a short stay at home (a friend's photos, or a stray of your own):
    /// those home photos go to the bin, so the trips join into one. Undo splits them again.
    func joinWithNextTrip(_ trip: Trip) {
        guard let stay = timeline?.homeStay(after: trip) else { return }
        reject(stay)
    }

    /// The home stay that splits `trip` from the next one, if it's short and has only a few
    /// photos (more than that and it was a real visit home).
    func joinableStay(after trip: Trip) -> Visit? {
        timeline?.homeStay(after: trip).flatMap { $0.photoIDs.count <= 5 ? $0 : nil }
    }

    /// "Not my trip": every photo of the trip's away stops goes to the bin.
    func removeTrip(_ trip: Trip) {
        guard let tl = timeline else { return }
        let away = tl.visits(in: trip).filter { $0.placeID != tl.homePlaceID }
        let summary = Insights.trips(tl, picks: pickedPhotos) { label($0) }.first { $0.trip.id == trip.id }
        let ids = tl.photoIDsToRemove(trip: trip, points: points, homeRadiusKm: homeRadiusKm)
        remove(kind: .trip, title: summary?.title ?? away.first.map { label($0.placeID) } ?? "Trip",
               flag: summary?.flags.first, start: trip.start, end: trip.end, photoIDs: ids)
    }

    /// Takes one stop out of a trip.
    func removeStop(_ visit: Visit) { reject(visit) }

    private func remove(kind: RemovedItem.Kind, title: String, flag: String?, start: Date, end: Date, photoIDs: [String],
                        wasDoubtful: Bool = false) {
        guard !photoIDs.isEmpty else { return }
        let item = RemovedItem(id: UUID(), kind: kind, title: title, flag: flag, start: start, end: end,
                               photoIDs: photoIDs, removedAt: Date(), wasDoubtful: wasDoubtful ? true : nil)
        removed.insert(item, at: 0)
        lastRemoved = item
        save()
        Task { await reanalyze() }
    }

    func restore(_ item: RemovedItem) {
        removed.removeAll { $0.id == item.id }
        // Photos you bring back are yours: don't ask about them again. Undoing a "Not me" on a
        // doubtful stop instead puts it back exactly as it was: still waiting for an answer
        // (so a held stray doesn't suddenly split its trip).
        if item.wasDoubtful != true { confirmedPhotos.formUnion(item.photoIDs) }
        if lastRemoved?.id == item.id { lastRemoved = nil }
        save()
        Task { await reanalyze() }
    }

    func setTransport(_ leg: Leg, to transport: Transport) {
        guard !leg.key.isEmpty else { return }
        transportOverrides[leg.key] = transport
        save()
        Task { await reanalyze() }
    }

    /// The photo shown when the video arrives at this stop (`nil` = let the app choose).
    func pickPhoto(_ id: String?, for visit: Visit) {
        pickedPhotos.subtract(visit.photoIDs)
        if let id { pickedPhotos.insert(id) }
        save()
    }

    func heroPhoto(for visit: Visit) -> String? {
        Story.heroPhoto(for: visit, picks: pickedPhotos)
    }

    func setRadius(_ km: Double) {
        homeRadiusKm = km
        Task { await reanalyze() }
    }

    func reanalyze() async {
        guard !points.isEmpty else { return }
        analysisGeneration += 1
        let generation = analysisGeneration
        let engine = isDemo ? TripEngine(config: self.engine.config, calendar: DemoData.utc) : self.engine
        let pts = points, rejected = self.rejectedPhotos, confirmed = self.confirmedPhotos
        let overrides = autoTransport.merging(transportOverrides) { _, user in user }
        var tl = await Task.detached {
            engine.analyze(pts, rejectedPhotoIDs: rejected, confirmedPhotoIDs: confirmed, transportOverrides: overrides)
        }.value
        guard generation == analysisGeneration else { return }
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
        guard generation == analysisGeneration else { return }
        tl.applyNames(names)
        timeline = tl
        let r = await Self.loadRoutes(for: tl)
        guard generation == analysisGeneration else { return }
        routes = r
        // Drives Apple Maps can't route because there's no road: fly (or sail) them instead.
        var auto = autoTransport
        for leg in tl.legs where leg.transport == .drive && !leg.key.isEmpty && transportOverrides[leg.key] == nil {
            if await RouteService.shared.hasNoRoad(from: leg.from, to: leg.to) {
                auto[leg.key] = leg.distanceKm >= 120 ? .flight : .boat
            }
        }
        if auto != autoTransport, generation == analysisGeneration {
            autoTransport = auto
            await reanalyze()
        }
    }

    func reset() {
        timeline = nil; points = []; routes = [:]; isDemo = false
        clearEdits()
        editsByYear = [:]
        try? FileManager.default.removeItem(at: Self.saveURL)
        try? FileManager.default.removeItem(at: Self.editsURL)
        phase = .onboarding
    }

    /// Road geometry for every drive/train leg (cached after the first time).
    static func loadRoutes(for tl: TravelTimeline) async -> [Int: [Coordinate]] {
        var out: [Int: [Coordinate]] = [:]
        await withTaskGroup(of: (Int, [Coordinate]?).self) { group in
            for leg in tl.legs where leg.transport == .drive || leg.transport == .train {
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
        var removed: [RemovedItem]?
        var transport: [String: String]?
        var picked: Set<String>?
    }

    private static var saveURL: URL { supportURL("scan.v1.json") }
    private static var editsURL: URL { supportURL("edits.v1.json") }

    private static func supportURL(_ name: String) -> URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent(name)
    }

    private static func loadEdits() -> [Int: YearEdits] {
        guard let data = try? Data(contentsOf: editsURL) else { return [:] }
        return (try? JSONDecoder().decode([Int: YearEdits].self, from: data)) ?? [:]
    }

    private func save() {
        guard !isDemo else { return }
        if isAllYears { splitEditsByYear() } else { editsByYear[year] = currentEdits }
        if let data = try? JSONEncoder().encode(editsByYear) { try? data.write(to: Self.editsURL, options: .atomic) }
        let saved = Saved(year: year, points: points, rejected: legacyRejected, confirmed: confirmedPhotos,
                          removed: removed, transport: transportOverrides.mapValues(\.rawValue), picked: pickedPhotos)
        if let data = try? JSONEncoder().encode(saved) { try? data.write(to: Self.saveURL, options: .atomic) }
    }

    private static func loadSaved() -> Saved? {
        guard let data = try? Data(contentsOf: saveURL) else { return nil }
        return try? JSONDecoder().decode(Saved.self, from: data)
    }
}

/// Something the user took out of their year. The photos themselves are never touched.
struct RemovedItem: Codable, Identifiable, Hashable, Sendable {
    enum Kind: String, Codable, Sendable { case trip, stop }
    var id: UUID
    var kind: Kind
    var title: String
    var flag: String?
    var start: Date
    var end: Date
    var photoIDs: [String]
    var removedAt: Date
    /// Removed with "Not me" while still marked doubtful (restoring it asks again).
    var wasDoubtful: Bool? = nil
}

/// What a video shows: the whole year, or the trip that was happening on a date.
enum ReelSource: Hashable, Identifiable {
    case year
    case trip(Date)
    var id: String {
        switch self { case .year: return "year"; case .trip(let d): return "trip-\(d.timeIntervalSince1970)" }
    }
}
