import Foundation
import simd

/// A model of Apple Maps' 3D globe camera, to draw things MapKit can't: flight arcs that
/// rise off the globe. Built from the map's camera (where it looks, from how far, its pitch
/// and heading); the map view itself supplies the screen scale (see `scale(sample:at:)`).
///
/// Coordinates are Earth-centred (metres): x towards 0°E on the equator, y towards 90°E,
/// z towards the North Pole. Projections are on an image plane one unit from the eye:
/// +x is screen right, +y is screen up.
public struct GlobeCamera: Sendable {
    public static let earthRadius = 6_371_008.8

    public let eye: SIMD3<Double>
    public let forward: SIMD3<Double>
    public let right: SIMD3<Double>
    public let up: SIMD3<Double>

    /// `distance`: metres from the eye to the point it looks at. `pitch` 0 looks straight down;
    /// `heading` is the compass direction the top of the screen faces.
    public init(latitude: Double, longitude: Double, distance: Double, pitch: Double, heading: Double) {
        let c = Self.point(latitude: latitude, longitude: longitude)
        let n = simd_normalize(c)
        let lo = longitude * .pi / 180, la = latitude * .pi / 180
        let east = SIMD3(-sin(lo), cos(lo), 0)
        let north = SIMD3(-sin(la) * cos(lo), -sin(la) * sin(lo), cos(la))
        let h = heading * .pi / 180, p = pitch * .pi / 180
        let ahead = cos(h) * north + sin(h) * east          // the top of the screen, on the ground
        let side = cos(h) * east - sin(h) * north           // screen right, on the ground
        eye = c + distance * (cos(p) * n - sin(p) * ahead)
        forward = simd_normalize(c - eye)
        up = sin(p) * n + cos(p) * ahead
        right = side
    }

    public static func point(latitude: Double, longitude: Double, height: Double = 0) -> SIMD3<Double> {
        let la = latitude * .pi / 180, lo = longitude * .pi / 180, r = earthRadius + height
        return SIMD3(r * cos(la) * cos(lo), r * cos(la) * sin(lo), r * sin(la))
    }

    public static func coordinate(_ p: SIMD3<Double>) -> (latitude: Double, longitude: Double) {
        let n = simd_normalize(p)
        return (asin(max(-1, min(1, n.z))) * 180 / .pi, atan2(n.y, n.x) * 180 / .pi)
    }

    /// Where `p` lands on the image plane, or nil if it is behind (or level with) the eye.
    public func project(_ p: SIMD3<Double>) -> SIMD2<Double>? {
        let v = p - eye
        let z = simd_dot(v, forward)
        guard z > 1 else { return nil }
        return SIMD2(simd_dot(v, right) / z, simd_dot(v, up) / z)
    }

    /// True when the Earth is in the way between the eye and `p`.
    public func isHidden(_ p: SIMD3<Double>) -> Bool {
        let d = p - eye
        let a = simd_dot(d, d), b = 2 * simd_dot(eye, d), c = simd_dot(eye, eye) - Self.earthRadius * Self.earthRadius
        let disc = b * b - 4 * a * c
        guard disc > 0 else { return false }
        let t = (-b - disc.squareRoot()) / (2 * a)
        return t > 0 && t < 0.999
    }

    /// A point on the ground near the centre of the view, `fraction` of the view distance to
    /// the right: the map view reports where it really is on screen, which gives the scale
    /// from image plane to screen points.
    public func sample(fraction: Double = 0.12) -> (latitude: Double, longitude: Double) {
        let c = eye + forward * simd_length(eye - Self.groundPoint(of: self))
        return Self.coordinate(c + right * (simd_length(c - eye) * fraction))
    }

    private static func groundPoint(of cam: GlobeCamera) -> SIMD3<Double> {
        // Where the view's centre line meets the Earth.
        let a = simd_dot(cam.forward, cam.forward), b = 2 * simd_dot(cam.eye, cam.forward)
        let c = simd_dot(cam.eye, cam.eye) - earthRadius * earthRadius
        let disc = max(0, b * b - 4 * a * c)
        return cam.eye + cam.forward * ((-b - disc.squareRoot()) / (2 * a))
    }

    /// Screen points per image-plane unit, from one ground point's real position on screen
    /// (`screen`, relative to the screen position of the point the camera looks at).
    public func scale(sample: (latitude: Double, longitude: Double), at screen: SIMD2<Double>) -> Double? {
        guard let q = project(Self.point(latitude: sample.latitude, longitude: sample.longitude)) else { return nil }
        let len = simd_length(q)
        guard len > 1e-9 else { return nil }
        return simd_length(screen) / len
    }
}

/// A flight's path through the air: a great circle (pushed sideways by `bow` for repeat
/// flights), lifted off the ground in the middle like the video globe's arcs.
public enum FlightArc {
    /// Peak height in metres for a flight of `km`: the video globe's lift, in metres.
    public static func peak(km: Double) -> Double {
        min(0.012 + km / 42_000, 0.19) * GlobeCamera.earthRadius
    }

    /// `lift` scales the height (the map, seen from straight above, needs taller arcs than the
    /// videos' tilted camera to look raised).
    public static func points(from a: Coordinate, to b: Coordinate, bow: Double = 0, lift: Double = 1, samples: Int = 48) -> [SIMD3<Double>] {
        let p = simd_normalize(GlobeCamera.point(latitude: a.latitude, longitude: a.longitude))
        let q = simd_normalize(GlobeCamera.point(latitude: b.latitude, longitude: b.longitude))
        let angle = acos(max(-1, min(1, simd_dot(p, q))))
        guard angle > 1e-6 else { return [] }
        let n = simd_normalize(simd_cross(p, q))
        let top = peak(km: angle * GlobeCamera.earthRadius / 1000) * lift
        return (0...samples).map { i in
            let f = Double(i) / Double(samples)
            let s = (sin((1 - f) * angle) * p + sin(f * angle) * q) / sin(angle)
            let ground = simd_normalize(s + n * (bow * angle * sin(.pi * f)))
            return ground * (GlobeCamera.earthRadius + top * sin(.pi * f))
        }
    }
}
