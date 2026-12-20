import Foundation
import Photos

/// Library-wide counts that don't need a trip scan: geotagged photos per year (for "Photos
/// over the years") and every day a photo was taken (for the photo streak). Read once in
/// the background from PhotoKit metadata only.
@MainActor
@Observable
final class PhotoStats {
    static let shared = PhotoStats()

    /// Geotagged photos and videos per year.
    private(set) var perYear: [Int: Int] = [:]
    /// Start of every day with at least one photo (any photo, with or without a location).
    private(set) var photoDays: Set<Date> = []
    private(set) var loaded = false

    /// Years that have geotagged photos, newest first.
    var years: [Int] { perYear.filter { $0.value > 0 }.keys.sorted(by: >) }

    func refresh() async {
        guard PHPhotoLibrary.authorizationStatus(for: .readWrite) == .authorized else { return }
        let result = await Task.detached(priority: .utility) { Self.read() }.value
        perYear = result.perYear
        photoDays = result.days
        loaded = true
    }

    /// The sample year has no library behind it: counts come from its made-up photos.
    func setDemo(_ dates: [Date], calendar: Calendar) {
        var py: [Int: Int] = [:]
        for d in dates { py[calendar.component(.year, from: d), default: 0] += 1 }
        // Earlier sample years, so the chart looks like a real library's.
        if let y = py.keys.max() {
            for (i, n) in [612, 834, 341, 127, 58].enumerated() { py[y - 1 - i] = n }
        }
        perYear = py
        photoDays = Set(dates.map { calendar.startOfDay(for: $0) })
        loaded = true
    }

    nonisolated private static func read() -> (perYear: [Int: Int], days: Set<Date>) {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d OR mediaType == %d",
                                        PHAssetMediaType.image.rawValue, PHAssetMediaType.video.rawValue)
        options.includeAssetSourceTypes = [.typeUserLibrary, .typeiTunesSynced]
        let cal = Calendar.current
        var perYear: [Int: Int] = [:]
        var days = Set<Date>()
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            guard let date = asset.creationDate else { return }
            if !asset.mediaSubtypes.contains(.photoScreenshot) { days.insert(cal.startOfDay(for: date)) }
            if let loc = asset.location, !(loc.coordinate.latitude == 0 && loc.coordinate.longitude == 0) {
                perYear[cal.component(.year, from: date), default: 0] += 1
            }
        }
        return (perYear, days)
    }

    // MARK: Streaks

    struct Streak: Equatable {
        var days: Int
        var start: Date
        var end: Date
    }

    /// The longest run of consecutive photo days inside `range` (nil = all time).
    func longestStreak(in range: ClosedRange<Date>? = nil, calendar: Calendar = .current) -> Streak? {
        Self.runs(photoDays.filter { range?.contains($0) ?? true }, calendar: calendar).max { $0.days < $1.days }
    }

    /// The streak still going: it ends today or yesterday (today isn't over yet).
    func currentStreak(now: Date = Date(), calendar: Calendar = .current) -> Streak? {
        let today = calendar.startOfDay(for: now)
        guard let yesterday = calendar.date(byAdding: .day, value: -1, to: today) else { return nil }
        return Self.runs(photoDays, calendar: calendar).first { $0.end == today || $0.end == yesterday }
    }

    nonisolated static func runs(_ days: Set<Date>, calendar: Calendar) -> [Streak] {
        let sorted = days.sorted()
        var out: [Streak] = []
        for d in sorted {
            if var last = out.last, let next = calendar.date(byAdding: .day, value: 1, to: last.end),
               calendar.isDate(next, inSameDayAs: d) {
                last.days += 1; last.end = d
                out[out.count - 1] = last
            } else {
                out.append(Streak(days: 1, start: d, end: d))
            }
        }
        return out
    }
}
