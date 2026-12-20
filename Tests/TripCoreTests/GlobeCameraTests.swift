import Foundation
import Testing
import simd
@testable import TripCore

@Suite struct GlobeCameraTests {
    let sf = Coordinate(37.77, -122.42), ny = Coordinate(40.71, -74.0), tokyo = Coordinate(35.68, 139.7)

    @Test func centreIsTheMiddleOfTheScreen() {
        for (pitch, heading) in [(0.0, 0.0), (40, 0), (30, 120), (60, 300)] {
            let cam = GlobeCamera(latitude: 37, longitude: -100, distance: 5_000_000, pitch: pitch, heading: heading)
            let p = cam.project(GlobeCamera.point(latitude: 37, longitude: -100))!
            #expect(simd_length(p) < 1e-9)
        }
    }

    @Test func northIsUpAndEastIsRightWhenFacingNorth() {
        let cam = GlobeCamera(latitude: 0, longitude: 0, distance: 10_000_000, pitch: 0, heading: 0)
        let east = cam.project(GlobeCamera.point(latitude: 0, longitude: 5))!
        let north = cam.project(GlobeCamera.point(latitude: 5, longitude: 0))!
        #expect(east.x > 0 && abs(east.y) < 1e-9)
        #expect(north.y > 0 && abs(north.x) < 1e-9)
    }

    @Test func facingEastPutsEastAtTheTop() {
        let cam = GlobeCamera(latitude: 0, longitude: 0, distance: 10_000_000, pitch: 0, heading: 90)
        let east = cam.project(GlobeCamera.point(latitude: 0, longitude: 5))!
        let south = cam.project(GlobeCamera.point(latitude: -5, longitude: 0))!
        #expect(east.y > 0 && abs(east.x) < 1e-9)
        #expect(south.x > 0)
    }

    @Test func theFarSideIsHidden() {
        let cam = GlobeCamera(latitude: 0, longitude: 0, distance: 16_000_000, pitch: 0, heading: 0)
        #expect(!cam.isHidden(GlobeCamera.point(latitude: 0, longitude: 0)))
        #expect(!cam.isHidden(GlobeCamera.point(latitude: 0, longitude: 60)))
        #expect(cam.isHidden(GlobeCamera.point(latitude: 0, longitude: 180)))
        #expect(cam.isHidden(GlobeCamera.point(latitude: 10, longitude: 120)))
        // High enough above the far side, a plane is seen over the horizon.
        #expect(!cam.isHidden(GlobeCamera.point(latitude: 0, longitude: 95, height: 3_000_000)))
    }

    @Test func scaleRecoversTheScreenScale() {
        let cam = GlobeCamera(latitude: 40, longitude: -90, distance: 8_000_000, pitch: 20, heading: 15)
        let s = cam.sample()
        let truth = 1400.0   // pretend the view has 1400 points per image-plane unit
        let onScreen = cam.project(GlobeCamera.point(latitude: s.latitude, longitude: s.longitude))! * truth
        #expect(abs(cam.scale(sample: s, at: onScreen)! - truth) < 1e-6)
        #expect(onScreen.x > 0)   // the sample is to the right of the centre
    }

    @Test func arcsLeaveAndReturnToTheGround() {
        let arc = FlightArc.points(from: sf, to: tokyo)
        #expect(arc.count == 49)
        let heights = arc.map { simd_length($0) - GlobeCamera.earthRadius }
        #expect(abs(heights.first!) < 1 && abs(heights.last!) < 1)
        #expect(abs(heights[24] - FlightArc.peak(km: 8270)) < 20_000)
        #expect(heights.max()! == heights[24])
        let end = GlobeCamera.coordinate(arc.last!)
        #expect(abs(end.latitude - tokyo.latitude) < 1e-6 && abs(end.longitude - tokyo.longitude) < 1e-6)
        // A short hop stays low; a long one is capped.
        #expect(FlightArc.peak(km: 300) < 130_000)
        #expect(FlightArc.peak(km: 15_000) == 0.19 * GlobeCamera.earthRadius)
    }

    @Test func bowedArcsPartWays() {
        let a = FlightArc.points(from: sf, to: ny, bow: 0), b = FlightArc.points(from: sf, to: ny, bow: 0.1)
        #expect(simd_length(a[24] - b[24]) > 50_000)
        #expect(simd_length(a[0] - b[0]) < 1)
    }
}
