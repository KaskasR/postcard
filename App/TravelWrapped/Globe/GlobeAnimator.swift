import SceneKit
import UIKit
import simd
import TripCore

/// Builds the globe scene for a story and poses it for any time `t`.
/// Deterministic: `apply(t:)` fully sets every animated node from `t` alone, so the live
/// preview and the frame-by-frame exporter render identical frames.
///
/// Smoothness comes from three things:
///  • vehicles move by arc length along each route (no stepping between points);
///  • the camera follows a precomputed track that is Gaussian-smoothed over time, so
///    changes of direction, leg changes and zoom changes never jerk;
///  • each route is one tube mesh that grows continuously (not hundreds of segments).
final class GlobeAnimator {
    let scene = SCNScene()
    let cameraNode: SCNNode
    let story: Story
    let style: GlobeStyle

    private var paths: [GlobePath] = []
    private var arcs: [(core: SCNNode, glow: SCNNode)] = []
    private var drawn: [Float] = []
    private var markers: [SCNNode] = []
    private var rings: [SCNNode] = []
    private var homeMarker = SCNNode()
    private var vehicles: [Transport: SCNNode] = [:]
    private let shadow = Vehicles.shadow()
    private let track: CameraTrack
    // Shared by every route, so one value per frame sets all line widths.
    private let coreMaterial = Tube.coreMaterial()
    private let glowMaterial = Tube.glowMaterial()

    init(story: Story, style: GlobeStyle = .current) {
        self.story = story
        self.style = style
        cameraNode = GlobeKit.makeCamera()
        for leg in story.legs {
            paths.append(leg.transport == .flight
                         ? GlobePath.flight(from: leg.from, to: leg.to, km: leg.distanceKm)
                         : GlobePath.ground(from: leg.from, to: leg.to, route: leg.route))
        }
        track = CameraTrack(story: story, paths: paths)
        buildScene()
    }

    // MARK: Scene

    private func buildScene() {
        scene.background.contents = GlobeKit.starfield
        scene.rootNode.addChildNode(GlobeKit.makeEarth(style: style))
        GlobeKit.addLights(to: scene, cameraNode: cameraNode, style: style)
        scene.rootNode.addChildNode(cameraNode)

        for leg in story.legs {
            let core = SCNNode(), glow = SCNNode()
            core.renderingOrder = 10; glow.renderingOrder = 11
            scene.rootNode.addChildNode(glow)
            scene.rootNode.addChildNode(core)
            arcs.append((core, glow))
            drawn.append(-1)

            let color = Theme.color(for: leg.transport.kind)
            let marker = Self.dot(color: .white, radius: 0.0055)
            marker.simdPosition = GlobeKit.vector(leg.to) * GlobeKit.roadRadius
            marker.isHidden = true
            scene.rootNode.addChildNode(marker)
            markers.append(marker)

            let ring = Self.ring(color: color)
            ring.simdPosition = GlobeKit.vector(leg.to) * GlobeKit.roadRadius
            Self.orient(ring, normal: GlobeKit.vector(leg.to))
            ring.isHidden = true
            scene.rootNode.addChildNode(ring)
            rings.append(ring)
        }
        if let first = story.legs.first {
            homeMarker = Self.dot(color: Theme.lime, radius: 0.0065)
            homeMarker.simdPosition = GlobeKit.vector(first.from) * GlobeKit.roadRadius
            scene.rootNode.addChildNode(homeMarker)
        }

        vehicles[.flight] = Vehicles.plane()
        vehicles[.drive] = Vehicles.car()
        vehicles[.train] = Vehicles.train()
        for v in vehicles.values { v.isHidden = true; scene.rootNode.addChildNode(v) }
        shadow.isHidden = true
        scene.rootNode.addChildNode(shadow)
    }

    static func dot(color: UIColor, radius: CGFloat) -> SCNNode {
        let s = SCNSphere(radius: radius); s.segmentCount = 24
        let m = SCNMaterial(); m.lightingModel = .constant
        m.diffuse.contents = color; m.emission.contents = color
        s.firstMaterial = m
        return SCNNode(geometry: s)
    }

    static func ring(color: UIColor) -> SCNNode {
        let t = SCNTube(innerRadius: 0.0085, outerRadius: 0.0105, height: 0.0004)
        t.radialSegmentCount = 48
        let m = SCNMaterial(); m.lightingModel = .constant
        m.diffuse.contents = color; m.emission.contents = color
        m.writesToDepthBuffer = false
        t.firstMaterial = m
        return SCNNode(geometry: t)
    }

    /// Points a node's +Y axis along `normal` (for things lying flat on the globe).
    static func orient(_ node: SCNNode, normal: simd_float3) {
        node.simdOrientation = simd_quatf(from: simd_float3(0, 1, 0), to: simd_normalize(normal))
    }

    // MARK: Animation

    func apply(t: Double) {
        let f = story.frame(at: t)
        let cam = track.pose(at: t)

        // Routes: finished legs fully drawn, the active one up to the vehicle.
        for i in arcs.indices {
            var fraction: Float = 0
            if let li = f.legIndex {
                if i < li || (i == li && f.isOutro) { fraction = 1 }
                else if i == li { fraction = Float(f.progress) }
            }
            updateArc(i, fraction: fraction)
            let arrived = fraction >= 1
            markers[i].isHidden = !arrived
            markers[i].simdScale = simd_float3(repeating: cam.markerScale)

            // One expanding ring pulse when we land.
            let leg = story.legs[i]
            let since = t - (leg.start + leg.duration)
            if since >= 0 && since < 1.0 && !leg.toIsHome {
                let k = Float(since / 1.0)
                rings[i].isHidden = false
                rings[i].simdScale = simd_float3(repeating: cam.markerScale * (1 + 3.5 * k))
                rings[i].opacity = CGFloat(1 - k)
            } else {
                rings[i].isHidden = true
            }
        }
        homeMarker.simdScale = simd_float3(repeating: cam.markerScale)
        let width = Self.lineWidth(altitude: cam.altitude)
        coreMaterial.setValue(NSNumber(value: width), forKey: "lineWidth")
        glowMaterial.setValue(NSNumber(value: width * 2.8), forKey: "lineWidth")

        // Vehicle.
        for v in vehicles.values { v.isHidden = true }
        shadow.isHidden = true
        if let li = f.legIndex, !f.isOutro {
            let leg = story.legs[li]
            let local = t - leg.start
            let appear = Story.ease(local / 0.25)
            let disappear = 1 - Story.ease((local - leg.duration - leg.hold * 0.45) / 0.25)
            let pop = Float(min(appear, disappear))
            if pop > 0.001, let vehicle = vehicles[leg.transport] {
                let (pos, tangent) = paths[li].sample(Float(f.progress))
                let up = simd_normalize(pos)
                // Flatten the tangent onto the local horizon for ground vehicles.
                var forward = tangent
                if leg.transport != .flight { forward = simd_normalize(tangent - up * simd_dot(tangent, up)) }
                let size = (leg.transport == .flight ? 0.06 : 0.05) * cam.altitude * pop
                vehicle.isHidden = false
                vehicle.simdScale = simd_float3(repeating: size)
                vehicle.simdPosition = pos + up * (leg.transport == .flight ? 0.0 : 0.0005)
                vehicle.simdLook(at: vehicle.simdPosition + forward, up: up, localFront: simd_float3(0, 0, -1))

                if leg.transport == .flight {
                    // Ground shadow: larger and fainter the higher the plane is.
                    let height = max(simd_length(pos) - GlobeKit.roadRadius, 0)
                    shadow.isHidden = false
                    shadow.simdPosition = up * (GlobeKit.surface + 0.0012)
                    Self.orientPlane(shadow, normal: up, forward: forward)
                    let spread = 1 + height * 14
                    shadow.simdScale = simd_float3(size * 0.9 * spread, size * 0.9 * spread, 1)
                    shadow.opacity = CGFloat(max(0.15, 0.9 - height * 5) * pop)
                }
            }
        }

        // Camera.
        cameraNode.simdPosition = cam.position
        cameraNode.simdLook(at: cam.target, up: cam.up, localFront: simd_float3(0, 0, -1))
    }

    /// Lays an SCNPlane (which faces +Z) flat on the ground.
    private static func orientPlane(_ node: SCNNode, normal: simd_float3, forward: simd_float3) {
        node.simdLook(at: node.simdPosition - normal, up: forward, localFront: simd_float3(0, 0, -1))
    }

    private func updateArc(_ i: Int, fraction: Float) {
        guard abs(drawn[i] - fraction) > 0.0005 else { return }
        drawn[i] = fraction
        let (core, glow) = arcs[i]
        guard fraction > 0.002 else { core.geometry = nil; glow.geometry = nil; return }
        let leg = story.legs[i]
        let pts = paths[i].prefix(fraction)
        let (c0, c1) = Self.colors(for: leg.transport)
        core.geometry = Tube.geometry(pts, radius: 0, sides: 6, startColor: c0, endColor: c1)
        core.geometry?.firstMaterial = coreMaterial
        glow.geometry = Tube.geometry(pts, radius: 0, sides: 8, startColor: c0, endColor: c1)
        glow.geometry?.firstMaterial = glowMaterial
    }

    /// Route line half-width in globe units for a camera height: roughly constant on screen.
    static func lineWidth(altitude h: Float) -> Float { 0.0003 + 0.0015 * h }

    static func colors(for transport: Transport) -> (UIColor, UIColor) {
        switch transport {
        case .flight: return (Theme.lilac, Theme.pink)
        case .drive: return (Theme.lime, UIColor(hex: 0xF1FFB0))
        case .train: return (Theme.sky, UIColor(hex: 0xD8F1FF))
        case .boat: return (Theme.aqua, UIColor(hex: 0xD6FFF6))
        }
    }
}

extension Transport {
    var kind: Theme.TransportKind {
        switch self { case .flight: return .flight; case .drive: return .drive; case .train: return .train; case .boat: return .boat }
    }

    var symbol: String {
        switch self { case .flight: return "airplane"; case .drive: return "car.fill"; case .train: return "tram.fill"; case .boat: return "ferry.fill" }
    }

    var title: String {
        switch self { case .flight: return "Plane"; case .drive: return "Car"; case .train: return "Train"; case .boat: return "Boat" }
    }
}

// MARK: - Camera track

/// A precomputed, smoothed camera path. Raw targets are sampled at 60 Hz, then blurred
/// over time with a Gaussian, so the camera eases into every change instead of snapping.
struct CameraTrack {
    struct Pose {
        var position: simd_float3
        var target: simd_float3
        var up: simd_float3
        /// Camera height above the surface (globe radius = 1).
        var altitude: Float
        var markerScale: Float
    }

    private let rate: Double = 60
    private var focus: [simd_float3] = []
    private var height: [Float] = []

    init(story: Story, paths: [GlobePath]) {
        let n = Int(story.duration * rate) + 2
        var rawFocus: [simd_float3] = [], rawHeight: [Float] = []
        rawFocus.reserveCapacity(n); rawHeight.reserveCapacity(n)

        let first = story.legs.first.map { GlobeKit.vector($0.from) } ?? simd_float3(0, 0.4, 1)
        let introStart = simd_normalize(simd_quatf(angle: -0.9, axis: simd_float3(0, 1, 0)).act(first))
        let allStops = story.legs.map { GlobeKit.vector($0.to) } + [first]
        var centroid = allStops.reduce(simd_float3.zero, +)
        centroid = simd_length(centroid) < 1e-3 ? first : simd_normalize(centroid)
        let lastEnd = story.legs.last.map { $0.start + $0.duration + $0.hold } ?? story.intro
        let lastStop = story.legs.last.map { GlobeKit.vector($0.to) } ?? first
        // Spread of all stops decides how far out the finale pulls back.
        let spread = allStops.map { acos(max(-1, min(1, simd_dot($0, centroid)))) }.max() ?? 0.5
        let outroHeight = min(max(Float(spread) * 2.6, 1.2), 2.8)

        func base(_ leg: Story.StoryLeg) -> Float { Float(min(max(0.42 + leg.distanceKm / 7_000, 0.42), 1.5)) }
        func hump(_ leg: Story.StoryLeg) -> Float {
            Float(leg.transport == .flight ? min(leg.distanceKm / 8_000, 1.2) : min(leg.distanceKm / 14_000, 0.3))
        }

        for k in 0..<n {
            let t = Double(k) / rate
            var fcs = first, h: Float = 2.6
            if t < story.intro || story.legs.isEmpty {
                let p = Float(Story.ease(t / story.intro))
                fcs = simd_normalize(GlobeKit.slerp(introStart, first, p))
                let h0 = story.legs.first.map(base) ?? 1
                h = 2.8 + (h0 - 2.8) * p
            } else if t >= lastEnd {
                let p = Float(Story.ease((t - lastEnd) / 2.0))
                let swing = simd_quatf(angle: Float(t - lastEnd) * 0.18, axis: simd_float3(0, 1, 0))
                fcs = simd_normalize(swing.act(GlobeKit.slerp(lastStop, centroid, p)))
                let h0 = story.legs.last.map(base) ?? 1
                h = h0 + (outroHeight - h0) * p
            } else {
                let i = story.legs.lastIndex { $0.start <= t } ?? 0
                let leg = story.legs[i]
                let raw = (t - leg.start) / leg.duration
                if raw <= 1 {
                    let p = Story.ease(raw)
                    fcs = simd_normalize(paths[i].sample(Float(p)).position)
                    h = base(leg) + hump(leg) * Float(sin(.pi * p))
                } else {
                    fcs = GlobeKit.vector(leg.to)
                    h = base(leg)
                }
            }
            rawFocus.append(fcs); rawHeight.append(h)
        }
        focus = Self.smooth(rawFocus, sigma: 0.28 * rate).map { simd_length($0) < 1e-4 ? simd_float3(0, 0, 1) : simd_normalize($0) }
        height = Self.smooth(rawHeight, sigma: 0.45 * rate)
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
        let h = height[i] + (height[j] - height[i]) * f

        // Look at the focus point from a little south of it, like a tilted map.
        var north = simd_float3(0, 1, 0) - fc * fc.y
        if simd_length(north) < 1e-3 { north = simd_float3(0, 0, -1) }
        north = simd_normalize(north)
        // ~20° tilt close up, flattening out higher up so the globe stays centred.
        let tilt = 0.32 * h / (1 + 1.1 * h)
        let eyeDir = simd_normalize(fc * cos(tilt) - north * sin(tilt))
        let position = eyeDir * (1 + h)
        return Pose(position: position, target: fc, up: north, altitude: h,
                    markerScale: min(max(h / 0.6, 0.7), 3.2))
    }
}

protocol SIMDOrFloat {
    static var zero: Self { get }
    static func + (a: Self, b: Self) -> Self
    func scaled(_ w: Float) -> Self
}
extension Float: SIMDOrFloat { func scaled(_ w: Float) -> Float { self * w } }
extension SIMD3: SIMDOrFloat where Scalar == Float { func scaled(_ w: Float) -> SIMD3<Float> { self * w } }
