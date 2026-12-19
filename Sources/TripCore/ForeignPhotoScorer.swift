import Foundation

/// Decides which photos the user probably did not take themselves
/// (AirDropped, iMessaged, saved from a chat, shared-album photos...).
///
/// No single signal is reliable, so each photo collects weighted "doubt" and
/// lands in own / needsReview / excluded. The review screen is the safety net.
public struct ForeignPhotoScorer: Sendable {
    public struct Config: Sendable {
        /// A device counts as the user's if it took this share of photos within some window.
        public var ownerDeviceShare = 0.3
        public var ownerDeviceWindowDays = 45.0
        public var ownerDeviceMinPhotosInWindow = 8
        /// Faster than an airliner can plausibly go between two photos.
        public var impossibleSpeedKmh = 1100.0
        public var reviewThreshold = 0.35
        public var excludeThreshold = 0.75
        public var messagingAlbumKeywords = ["whatsapp", "telegram", "messenger", "signal", "wechat", "line", "viber", "snapchat", "instagram", "downloads", "saved"]
        public init() {}
    }

    public var config: Config
    public init(config: Config = Config()) { self.config = config }

    /// Learns which camera models belong to the user. Time-local, so a mid-year
    /// phone upgrade or a camera used heavily on one trip both count as "own".
    public func ownerDevices(in points: [PhotoPoint]) -> Set<String> {
        let withDevice = points.filter { $0.deviceKey != nil }.sorted { $0.date < $1.date }
        guard !withDevice.isEmpty else { return [] }
        var owners = Set<String>()
        let window = config.ownerDeviceWindowDays * 86_400
        var lo = 0
        var counts: [String: Int] = [:]
        for hi in withDevice.indices {
            counts[withDevice[hi].deviceKey!, default: 0] += 1
            while withDevice[hi].date.timeIntervalSince(withDevice[lo].date) > window {
                let k = withDevice[lo].deviceKey!
                counts[k]! -= 1
                if counts[k] == 0 { counts[k] = nil }
                lo += 1
            }
            let total = hi - lo + 1
            guard total >= config.ownerDeviceMinPhotosInWindow else { continue }
            for (k, c) in counts where Double(c) / Double(total) >= config.ownerDeviceShare {
                owners.insert(k)
            }
        }
        // Small libraries: fall back to the single most common device.
        if owners.isEmpty {
            let all = Dictionary(grouping: withDevice, by: { $0.deviceKey! }).mapValues(\.count)
            if let top = all.max(by: { $0.value < $1.value })?.key { owners.insert(top) }
        }
        return owners
    }

    public func score(_ input: [PhotoPoint]) -> [String: PhotoVerdict] {
        let points = input.sorted { $0.date < $1.date }
        let owners = ownerDevices(in: points)
        var doubt: [String: (Double, [String])] = [:]

        func add(_ id: String, _ amount: Double, _ reason: String) {
            var entry = doubt[id] ?? (0, [])
            entry.0 += amount
            entry.1.append(reason)
            doubt[id] = entry
        }

        for p in points {
            if p.isScreenshot { add(p.id, 1.0, "screenshot") }
            if p.isFromSharedSource { add(p.id, 0.5, "from a shared album or library") }
            if let key = p.deviceKey, !owners.isEmpty, !owners.contains(key) {
                add(p.id, 0.45, "taken on another device (\(p.cameraModel ?? "unknown"))")
            }
            let albums = p.albumNames.map { $0.lowercased() }
            if let hit = config.messagingAlbumKeywords.first(where: { kw in albums.contains { $0.contains(kw) } }) {
                add(p.id, 0.35, "in a \(hit) album")
            }
            if let name = p.originalFilename, Self.looksLikeMessagingFilename(name) {
                add(p.id, 0.3, "filename looks saved from a chat app")
            }
        }

        // Impossible jumps: compare each photo with its nearest believable neighbours.
        for (i, p) in points.enumerated() {
            guard let prev = neighbour(of: i, in: points, step: -1, doubt: doubt),
                  let next = neighbour(of: i, in: points, step: 1, doubt: doubt) else { continue }
            let inSpeed = speedKmh(prev, p), outSpeed = speedKmh(p, next)
            let anchorsAgree = prev.coordinate.distanceKm(to: next.coordinate) < 100
            if inSpeed > config.impossibleSpeedKmh && outSpeed > config.impossibleSpeedKmh && anchorsAgree {
                add(p.id, 0.8, "impossible jump: you were near \(fmt(prev.coordinate)) just before and after")
            }
        }

        var verdicts: [String: PhotoVerdict] = [:]
        for p in points {
            let (d, reasons) = doubt[p.id] ?? (0, [])
            if d >= config.excludeThreshold { verdicts[p.id] = .excluded(reasons: reasons) }
            else if d >= config.reviewThreshold { verdicts[p.id] = .needsReview(reasons: reasons) }
            else { verdicts[p.id] = .own }
        }
        return verdicts
    }

    private func neighbour(of i: Int, in points: [PhotoPoint], step: Int, doubt: [String: (Double, [String])]) -> PhotoPoint? {
        var j = i + step
        while j >= 0 && j < points.count {
            if (doubt[points[j].id]?.0 ?? 0) < config.reviewThreshold { return points[j] }
            j += step
        }
        return nil
    }

    private func speedKmh(_ a: PhotoPoint, _ b: PhotoPoint) -> Double {
        let hours = max(abs(b.date.timeIntervalSince(a.date)) / 3600, 1.0 / 60)  // floor at 1 minute
        return a.coordinate.distanceKm(to: b.coordinate) / hours
    }

    private func fmt(_ c: Coordinate) -> String { String(format: "%.2f, %.2f", c.latitude, c.longitude) }

    /// Weak hint only: WhatsApp-on-Android style "IMG-20240101-WA0001", Telegram "photo_2024-..",
    /// bare UUID names that iOS gives some saved images.
    public static func looksLikeMessagingFilename(_ name: String) -> Bool {
        let n = name.lowercased()
        if n.range(of: #"-wa\d{3,}"#, options: .regularExpression) != nil { return true }
        if n.hasPrefix("photo_") && n.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) != nil { return true }
        if n.range(of: #"^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}"#, options: .regularExpression) != nil { return true }
        return false
    }
}
