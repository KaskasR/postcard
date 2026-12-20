import Foundation

/// Gathers photo pins that would overlap on screen into one stack, for a given zoom.
///
/// MapKit's own clustering re-forms clusters on every frame of a pan or pinch and builds a
/// new annotation view for each one, which made the map stutter (two thirds of the main
/// thread in a profile). Here stacks are worked out once per zoom level (each level is half
/// the radius of the one before) and cached, so panning changes nothing and zooming only
/// swaps pins when it crosses a level.
///
/// Greedy and stable: the pin with the most photos seeds a stack, and every pin within the
/// radius of a seed joins the nearest one. A stack sits where its seed's photos were taken.
public struct PhotoClusters: Sendable {
    public struct Pin: Sendable, Hashable {
        public var latitude: Double
        public var longitude: Double
        public var count: Int
        public init(latitude: Double, longitude: Double, count: Int) {
            self.latitude = latitude; self.longitude = longitude; self.count = count
        }
    }
    /// A stack: the index of the pin it sits on, and every pin in it (seed included).
    public struct Stack: Sendable, Hashable {
        public var seed: Int
        public var members: [Int]
    }

    public let pins: [Pin]
    /// Web Mercator position of each pin, in 0...1 world units.
    private let xy: [(Double, Double)]
    /// Pins by photo count, most first (ties by index), the order seeds are picked in.
    private let order: [Int]

    public init(_ pins: [Pin]) {
        self.pins = pins
        xy = pins.map { Self.mercator(latitude: $0.latitude, longitude: $0.longitude) }
        order = pins.indices.sorted { (pins[$0].count, -$0) > (pins[$1].count, -$1) }
    }

    /// Zoom levels: level 0 is a radius of a quarter of the world, each level halves it.
    public static func level(forRadius radius: Double) -> Int {
        guard radius > 0, radius.isFinite else { return 30 }
        return max(0, min(30, Int((log2(0.25 / radius)).rounded(.up))))
    }
    public static func radius(level: Int) -> Double { 0.25 / pow(2, Double(level)) }

    public static func mercator(latitude: Double, longitude: Double) -> (Double, Double) {
        let lat = max(-85, min(85, latitude)) * .pi / 180
        let x = (longitude + 180) / 360
        let y = (1 - log(tan(lat) + 1 / cos(lat)) / .pi) / 2
        return (x, y)
    }

    /// The stacks at a zoom level.
    public func stacks(level: Int) -> [Stack] {
        let r = Self.radius(level: level), r2 = r * r
        let cells = max(1, Int((1 / r).rounded(.down)))
        func cell(_ p: (Double, Double)) -> (Int, Int) {
            (min(cells - 1, max(0, Int(p.0 * Double(cells)))), min(cells - 1, max(0, Int(p.1 * Double(cells)))))
        }
        var seedsByCell: [Int: [Int]] = [:]   // cell key -> stack indices
        var stacks: [Stack] = []
        func key(_ cx: Int, _ cy: Int) -> Int { ((cx % cells + cells) % cells) &* 1_000_003 &+ cy }
        for i in order {
            let p = xy[i], (cx, cy) = cell(p)
            var best: Int?, bestD = r2
            for dx in -1...1 {
                for dy in -1...1 where cy + dy >= 0 && cy + dy < cells {
                    for s in seedsByCell[key(cx + dx, cy + dy)] ?? [] {
                        let q = xy[stacks[s].seed]
                        // Across the date line the short way round.
                        var ddx = abs(p.0 - q.0); if ddx > 0.5 { ddx = 1 - ddx }
                        let d = ddx * ddx + (p.1 - q.1) * (p.1 - q.1)
                        if d <= bestD { bestD = d; best = s }
                    }
                }
            }
            if let best {
                stacks[best].members.append(i)
            } else {
                seedsByCell[key(cx, cy), default: []].append(stacks.count)
                stacks.append(Stack(seed: i, members: [i]))
            }
        }
        return stacks
    }
}
