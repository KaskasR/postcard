import Foundation
import Observation
import TripCore

@MainActor
@Observable
final class AppModel {
    enum Phase: Equatable {
        case welcome
        case scanning(String)
        case denied
        case limited
        case empty
        case review
        case wrapped
    }

    var phase: Phase = .welcome
    var year = Calendar.current.component(.year, from: Date())
    private(set) var timeline: TravelTimeline?
    private(set) var names: [Int: PlaceName] = [:]
    private var points: [PhotoPoint] = []
    private(set) var rejected: Set<Int> = []
    private var rejectedPhotos: Set<String> = []
    private(set) var confirmed: Set<Int> = []

    private let scanner = PhotoScanner()
    private let namer = PlaceNamer()
    private let engine = TripEngine()

    var reviewQueue: [Visit] {
        timeline?.visits.filter { $0.needsReview && !confirmed.contains($0.id) && !rejected.contains($0.id) } ?? []
    }

    var story: Story? { timeline.map { Story(timeline: $0, year: year) } }

    func start() async {
        phase = .scanning("Asking for photo access…")
        switch await PhotoScanner.requestAccess() {
        case .denied: phase = .denied; return
        case .limited: phase = .limited; return
        case .full: break
        }

        phase = .scanning("Reading where your photos were taken…")
        let cal = Calendar.current
        let start = cal.date(from: DateComponents(year: year, month: 1, day: 1))!
        let end = cal.date(from: DateComponents(year: year + 1, month: 1, day: 1))!
        let scanner = self.scanner
        var pts = await Task.detached(priority: .userInitiated) { scanner.scan(from: start, to: end) }.value
        guard pts.count >= 5 else { phase = .empty; return }

        // First pass finds suspicious photos; read EXIF only for those plus an even sample.
        let engine = self.engine
        let first = await Task.detached { engine.analyze(pts) }.value
        phase = .scanning("Checking which photos are yours…")
        await scanner.enrich(&pts, ids: Self.enrichmentIDs(points: pts, timeline: first))
        points = pts

        await reanalyze()
        phase = reviewQueue.isEmpty ? .wrapped : .review
    }

    /// Skip the photo library and show a made-up year (launch with `-demo`).
    func loadDemo() {
        timeline = DemoData.timeline(year: year)
        phase = .wrapped
    }

    func confirm(_ visit: Visit) { confirmed.insert(visit.id); advanceIfDone() }

    func reject(_ visit: Visit) {
        rejected.insert(visit.id)
        rejectedPhotos.formUnion(visit.photoIDs)
        Task { await reanalyze(); advanceIfDone() }
    }

    private func advanceIfDone() { if reviewQueue.isEmpty && phase == .review { phase = .wrapped } }

    func reanalyze() async {
        let engine = self.engine, pts = points, rejected = self.rejectedPhotos
        var tl = await Task.detached { engine.analyze(pts, rejectedPhotoIDs: rejected) }.value
        phase = phase == .review ? .review : .scanning("Naming places…")
        names = await namer.names(for: tl.places)
        tl.applyNames(names)
        timeline = tl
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
}
