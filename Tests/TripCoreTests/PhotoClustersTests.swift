import Foundation
import Testing
@testable import TripCore

@Suite struct PhotoClustersTests {
    /// A few hundred pins around the Bay Area, Tokyo and either side of the date line.
    static func pins() -> [PhotoClusters.Pin] {
        var rng = SystemRandomNumberGenerator()
        var out: [PhotoClusters.Pin] = []
        for (lat, lon, spread, n) in [(37.4, -122.1, 0.4, 300), (35.68, 139.7, 0.2, 120), (-17.7, 179.95, 0.1, 30), (-17.7, -179.95, 0.1, 30)] {
            for _ in 0..<n {
                out.append(.init(latitude: lat + Double.random(in: -spread...spread, using: &rng),
                                 longitude: lon + Double.random(in: -spread...spread, using: &rng),
                                 count: Int.random(in: 1...40, using: &rng)))
            }
        }
        return out
    }

    @Test func everyPinIsInExactlyOneStackAtEveryLevel() {
        let pins = Self.pins(), c = PhotoClusters(pins)
        for level in 0...22 {
            let stacks = c.stacks(level: level)
            let all = stacks.flatMap(\.members).sorted()
            #expect(all == Array(pins.indices), "level \(level)")
            for s in stacks { #expect(s.members.contains(s.seed)) }
        }
    }

    @Test func membersAreWithinTheRadiusOfTheirSeed() {
        let pins = Self.pins(), c = PhotoClusters(pins)
        for level in [4, 8, 12, 16] {
            let r = PhotoClusters.radius(level: level)
            for s in c.stacks(level: level) {
                let q = PhotoClusters.mercator(latitude: pins[s.seed].latitude, longitude: pins[s.seed].longitude)
                for m in s.members {
                    let p = PhotoClusters.mercator(latitude: pins[m].latitude, longitude: pins[m].longitude)
                    var dx = abs(p.0 - q.0); if dx > 0.5 { dx = 1 - dx }
                    #expect((dx * dx + (p.1 - q.1) * (p.1 - q.1)).squareRoot() <= r * 1.000001)
                }
            }
        }
    }

    @Test func zoomedOutIsFewStacksZoomedInIsEveryPin() {
        let pins = Self.pins(), c = PhotoClusters(pins)
        #expect(c.stacks(level: 2).count <= 3)
        #expect(c.stacks(level: 30).count == pins.count)
        // More stacks as you zoom in, never fewer.
        var last = 0
        for level in 0...30 { let n = c.stacks(level: level).count; #expect(n >= last); last = n }
    }

    @Test func theBiggestPinSeedsAndStacksAreStable() {
        let pins: [PhotoClusters.Pin] = [.init(latitude: 40.7, longitude: -74.0, count: 3),
                                         .init(latitude: 40.71, longitude: -74.01, count: 50),
                                         .init(latitude: 40.72, longitude: -74.0, count: 9)]
        let c = PhotoClusters(pins)
        let s = c.stacks(level: 6)
        #expect(s.count == 1)
        #expect(s[0].seed == 1)
        #expect(c.stacks(level: 6) == s)
    }

    @Test func dateLineNeighboursStackTogether() {
        let c = PhotoClusters([.init(latitude: -17.7, longitude: 179.99, count: 5), .init(latitude: -17.7, longitude: -179.99, count: 4)])
        #expect(c.stacks(level: 8).count == 1)
    }

    @Test func levelForRadius() {
        #expect(PhotoClusters.level(forRadius: 0.25) == 0)
        #expect(PhotoClusters.level(forRadius: 0.1) == 2)   // rounds up: never a bigger radius than asked
        #expect(PhotoClusters.radius(level: PhotoClusters.level(forRadius: 0.001)) <= 0.001)
        #expect(PhotoClusters.level(forRadius: 0) == 30)
    }
}
