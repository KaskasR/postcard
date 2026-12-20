import CoreGraphics
import Foundation
import simd
import TripCore

/// Everything about the video that is pure math: route paths, the camera track, and where
/// the pinned place labels and dots sit on screen. The SceneKit scene (`GlobeAnimator`) and
/// the overlay (`ReelHUD`) both read from one director, in the preview and in the exporter,
/// so labels are always glued to the same spot on the globe.
final class ReelDirector {
    let story: Story
    let paths: [GlobePath]
    let track: CameraTrack
    /// The video frame's width / height (9:16).
    static let aspect: Float = 9.0 / 16.0
    static let fieldOfView: Float = 40

    init(story: Story) {
        self.story = story
        var paths: [GlobePath] = []
        for leg in story.legs {
            let trails = story.options.separateTrails
            if leg.transport == .flight {
                // Each repeat (and every way back) bows out to its own side of the great circle.
                let bow: Float = trails ? 0.045 + 0.04 * Float(leg.trailIndex) : 0
                paths.append(GlobePath.flight(from: leg.from, to: leg.to, km: leg.distanceKm, bow: bow))
            } else {
                // Ground trails run side by side, like two lanes: always offset to the right.
                let lane = 2.4 * GlobeAnimator.lineWidth(altitude: CameraTrack.baseHeight(leg))
                let offset: Float = trails ? lane * (0.6 + Float(leg.trailIndex)) : 0
                paths.append(GlobePath.ground(from: leg.from, to: leg.to, route: leg.route, offset: offset,
                                              hop: leg.transport == .boat))
            }
        }
        self.paths = paths
        track = CameraTrack(story: story, paths: paths)
    }

    // MARK: Projection

    /// Screen position (0...1, top-left origin) of a globe point for a camera pose, plus how
    /// visible it is (0 behind the globe, 1 facing the camera), faded softly at the horizon.
    static func project(_ p: simd_float3, pose: CameraTrack.Pose) -> (point: CGPoint, visible: Double)? {
        let f = simd_normalize(pose.target - pose.position)
        let r = simd_normalize(simd_cross(f, pose.up))
        let u = simd_cross(r, f)
        let v = p - pose.position
        let z = simd_dot(v, f)
        guard z > 1e-4 else { return nil }
        let tanHalf = tan(fieldOfView * .pi / 360)
        let x = simd_dot(v, r) / (z * tanHalf * aspect)
        let y = simd_dot(v, u) / (z * tanHalf)
        // Horizon: 0 at the limb, 1 straight below the camera.
        let c = pose.position
        let cl = simd_length(c)
        let h = simd_dot(simd_normalize(p), c / cl) - 1 / cl
        let hn = h / max(1 - 1 / cl, 1e-4)
        let vis = Double(smoothstep(0, 0.16, hn))
        return (CGPoint(x: CGFloat(0.5 + 0.5 * x), y: CGFloat(0.5 - 0.5 * y)), vis)
    }

    // MARK: Overlay

    struct Pin: Identifiable {
        var id: Int
        var text: String
        var flag: String
        var point: CGPoint
        var alpha: Double
        var scale: Double
        /// 1 just after appearing (slides up into place), 0 when settled.
        var lift: Double
        /// 0 above its dot, 1 flipped below it (to dodge the newer label).
        var below: Double
        var isPrimary: Bool
    }

    struct Dot: Identifiable {
        var id: Int
        var point: CGPoint
        var alpha: Double
        var scale: Double
        var isHome: Bool
    }

    struct Overlay {
        var pins: [Pin] = []
        var dots: [Dot] = []
    }

    private struct Stop {
        let placeID: Int
        let text: String
        let flag: String
        let position: simd_float3
        let appear: Double
        let isHome: Bool
    }

    private lazy var stops: [Stop] = {
        guard let first = story.legs.first else { return [] }
        var out = [Stop(placeID: first.fromPlaceID, text: first.fromLabel, flag: first.fromFlag,
                        position: GlobeKit.vector(first.from) * GlobeKit.roadRadius, appear: 0.25, isHome: true)]
        for leg in story.legs {
            out.append(Stop(placeID: leg.toPlaceID, text: leg.toLabel, flag: leg.toFlag,
                            position: GlobeKit.vector(leg.to) * GlobeKit.roadRadius,
                            appear: leg.start + 0.8 * leg.duration, isHome: leg.toIsHome))
        }
        return out
    }()

    func overlay(at t: Double) -> Overlay {
        let pose = track.pose(at: t)
        let stops = self.stops
        guard !stops.isEmpty else { return Overlay() }
        let lastEnd = story.legs.last?.end ?? story.intro
        let outroFade = 1 - Story.ramp(t, lastEnd - 0.1, lastEnd + 0.35)
        var overlay = Overlay()

        // Dots: one per place, from when you first get there.
        var seen = Set<Int>()
        for (k, s) in stops.enumerated() where seen.insert(s.placeID).inserted {
            let arrive = k == 0 ? 0.15 : story.legs[k - 1].arrivalTime
            let dt = t - arrive
            guard dt >= 0, let pr = Self.project(s.position, pose: pose), pr.visible > 0.01 else { continue }
            overlay.dots.append(Dot(id: s.placeID, point: pr.point, alpha: pr.visible * Story.ramp(dt, 0, 0.12),
                                    scale: Self.spring(dt, from: 0.2), isHome: k == 0))
        }

        // Labels: the newest stop and the one before it; older ones fade away.
        let newest = stops.lastIndex { $0.appear <= t } ?? -1
        guard newest >= 0 else { return overlay }
        for k in max(newest - 2, 0)...newest {
            let s = stops[k]
            // Back where an older label still shows (Austin → Houston → Austin): one label.
            if k < newest, ((k + 1)...newest).contains(where: { stops[$0].placeID == s.placeID }) { continue }
            let dt = t - s.appear
            var alpha = Story.ramp(dt, 0, 0.22)
            var scale = Self.spring(dt, from: 0.85)
            // Stepped back once a newer label arrives.
            if k + 1 < stops.count, t >= stops[k + 1].appear {
                let d = Story.ease((t - stops[k + 1].appear) / 0.3)
                alpha *= 1 - 0.2 * d
                scale *= 1 - 0.06 * d
            }
            // Gone once the label after next arrives.
            if k + 2 < stops.count, t >= stops[k + 2].appear {
                let d = Story.ease((t - stops[k + 2].appear) / 0.3)
                alpha *= 1 - d
                scale *= 1 - 0.08 * d
            }
            alpha *= outroFade
            guard alpha > 0.005, let pr = Self.project(s.position, pose: pose) else { continue }
            alpha *= pr.visible
            guard alpha > 0.005 else { continue }
            overlay.pins.append(Pin(id: k, text: s.text, flag: s.flag, point: pr.point, alpha: alpha, scale: scale,
                                    lift: exp(-max(dt, 0) * 9), below: 0, isPrimary: k == newest))
        }

        // Two labels on top of each other: the older one tucks under its dot.
        if overlay.pins.count >= 2 {
            let n = overlay.pins.count
            for i in 0..<(n - 1) {
                for j in (i + 1)..<n {
                    let a = overlay.pins[i], b = overlay.pins[j]
                    let wa = Self.pillWidth(a), wb = Self.pillWidth(b)
                    let needX = (wa + wb) / 2 + 0.02
                    let needY = Self.pillHeight + 0.012
                    let ox = (needX - abs(a.point.x - b.point.x)) / 0.03
                    let oy = (needY - abs(a.point.y - b.point.y)) / 0.012
                    let overlap = Double(min(max(min(ox, oy), 0), 1))
                    overlay.pins[i].below = max(overlay.pins[i].below, Double(smoothstep(0, 1, Float(overlap))))
                }
            }
        }
        return overlay
    }

    /// Pill size in frame fractions (matches the HUD's design at 1080 x 1920).
    static let pillHeight: CGFloat = 68.0 / 1920
    static func pillWidth(_ p: Pin) -> CGFloat {
        let chars = CGFloat(p.text.count)
        return min((44 + 36 + 10 + chars * 21) / 1080, 0.5)
    }

    /// A damped spring from `from` to 1 (slight overshoot), for things popping in.
    static func spring(_ dt: Double, from: Double) -> Double {
        guard dt > 0 else { return from }
        return 1 - (1 - from) * exp(-dt * 9) * cos(dt * 11)
    }
}

func smoothstep(_ a: Float, _ b: Float, _ x: Float) -> Float {
    let t = min(max((x - a) / (b - a), 0), 1)
    return t * t * (3 - 2 * t)
}

// MARK: - Camera track

/// A precomputed, smoothed camera path. Raw targets are sampled at 60 Hz, then blurred
/// over time with a Gaussian, so the camera eases into every change instead of snapping.
/// Height is smoothed in log space, so zooming from the whole globe down to a road trip
/// feels like one even glide rather than a sudden dive at the end.
struct CameraTrack {
    struct Pose {
        var position: simd_float3
        var target: simd_float3
        var up: simd_float3
        /// Distance from the camera to the point it looks at (globe radius = 1).
        var altitude: Float
        var markerScale: Float
    }

    private let rate: Double = 60
    private var focus: [simd_float3] = []
    private var logHeight: [Float] = []

    /// Comfortable camera height for a leg: low over a road trip, high over an ocean.
    static func baseHeight(_ leg: Story.StoryLeg) -> Float {
        let km = Float(leg.distanceKm)
        let r: Float = 6371
        if leg.transport == .flight {
            return min(max(max(1.9 * km / r, 0.22) + km / 9_000, 0.22), 1.5)
        }
        // Frame the whole route with room around it.
        return min(max(2.1 * km / r, 0.016), 1.2)
    }

    static func hump(_ leg: Story.StoryLeg) -> Float {
        Float(leg.transport == .flight ? min(leg.distanceKm / 8_000, 1.2) : min(leg.distanceKm / 14_000, 0.3))
    }

    init(story: Story, paths: [GlobePath]) {
        let n = Int(story.duration * rate) + 2
        var rawFocus: [simd_float3] = [], rawHeight: [Float] = []
        rawFocus.reserveCapacity(n); rawHeight.reserveCapacity(n)

        let first = story.legs.first.map { GlobeKit.vector($0.from) } ?? simd_float3(0, 0.4, 1)
        let introStart = simd_normalize(simd_quatf(angle: -0.9, axis: simd_float3(0, 1, 0)).act(first))
        let allStops = story.legs.map { GlobeKit.vector($0.to) } + [first]
        var centroid = allStops.reduce(simd_float3.zero, +)
        centroid = simd_length(centroid) < 1e-3 ? first : simd_normalize(centroid)
        let lastEnd = story.legs.last?.end ?? story.intro
        let lastStop = story.legs.last.map { GlobeKit.vector($0.to) } ?? first
        // Spread of all stops decides how far out the finale pulls back.
        let spread = allStops.map { acos(max(-1, min(1, simd_dot($0, centroid)))) }.max() ?? 0.5
        let outroHeight = min(max(Float(spread) * 2.6, 1.2), 2.8)

        for k in 0..<n {
            let t = Double(k) / rate
            var fcs = first, h: Float = 2.6
            if t < story.intro || story.legs.isEmpty {
                let p = Float(Story.ease(t / story.intro))
                fcs = simd_normalize(GlobeKit.slerp(introStart, first, p))
                let h0 = story.legs.first.map(Self.baseHeight) ?? 1
                h = exp(log(2.8) + (log(h0) - log(2.8)) * p)
            } else if t >= lastEnd {
                let p = Float(Story.ease((t - lastEnd) / 2.0))
                let swing = simd_quatf(angle: Float(t - lastEnd) * 0.18, axis: simd_float3(0, 1, 0))
                fcs = simd_normalize(swing.act(GlobeKit.slerp(lastStop, centroid, p)))
                let h0 = story.legs.last.map(Self.baseHeight) ?? 1
                h = exp(log(h0) + (log(outroHeight) - log(h0)) * p)
            } else {
                let i = story.legs.lastIndex { $0.start <= t } ?? 0
                let leg = story.legs[i]
                let raw = (t - leg.start) / leg.duration
                if raw <= 1 {
                    let p = Story.ease(raw)
                    fcs = simd_normalize(paths[i].sample(Float(p)).position)
                    h = Self.baseHeight(leg) + Self.hump(leg) * Float(sin(.pi * p))
                } else {
                    fcs = GlobeKit.vector(leg.to)
                    h = Self.baseHeight(leg)
                }
            }
            rawFocus.append(fcs); rawHeight.append(log(h))
        }
        focus = Self.smooth(rawFocus, sigma: 0.26 * rate).map { simd_length($0) < 1e-4 ? simd_float3(0, 0, 1) : simd_normalize($0) }
        logHeight = Self.smooth(rawHeight, sigma: 0.42 * rate)
    }

    private static func smooth<T: SIMDOrFloat>(_ xs: [T], sigma: Double) -> [T] {
        let radius = Int(ceil(sigma * 3))
        let weights = (-radius...radius).map { Float(exp(-Double($0 * $0) / (2 * sigma * sigma))) }
        var out = xs
        for i in xs.indices {
            var acc = T.zero, wsum: Float = 0
            for (j, w) in weights.enumerated() {
                let k = min(max(i + j - radius, 0), xs.count - 1)   // clamp at the ends
                acc = acc + xs[k].scaled(w); wsum += w
            }
            out[i] = acc.scaled(1 / wsum)
        }
        return out
    }

    func pose(at t: Double) -> Pose {
        let x = max(0, min(t * rate, Double(focus.count - 1)))
        let i = Int(x), j = min(i + 1, focus.count - 1)
        let f = Float(x - Double(i))
        let fc = simd_normalize(simd_mix(focus[i], focus[j], simd_float3(repeating: f)))
        let h = exp(logHeight[i] + (logHeight[j] - logHeight[i]) * f)

        var north = simd_float3(0, 1, 0) - fc * fc.y
        if simd_length(north) < 1e-3 { north = simd_float3(0, 0, -1) }
        north = simd_normalize(north)
        // Look at the focus from the south, tilted like a map on a table: steeper close to
        // the ground (~35°), nearly straight down when the whole globe is in view.
        let beta = 0.18 + 0.44 * (1 - smoothstep(0.08, 1.0, h))
        let d = h / cos(beta)
        let eyeDir = simd_normalize(fc * cos(beta) - north * sin(beta))
        let position = fc + eyeDir * d
        let up = simd_normalize(north * cos(beta) + fc * sin(beta))
        return Pose(position: position, target: fc, up: up, altitude: d,
                    markerScale: min(max(d / 0.6, 0.02), 3.2))
    }
}

protocol SIMDOrFloat {
    static var zero: Self { get }
    static func + (a: Self, b: Self) -> Self
    func scaled(_ w: Float) -> Self
}
extension Float: SIMDOrFloat { func scaled(_ w: Float) -> Float { self * w } }
extension SIMD3: SIMDOrFloat where Scalar == Float { func scaled(_ w: Float) -> SIMD3<Float> { self * w } }
