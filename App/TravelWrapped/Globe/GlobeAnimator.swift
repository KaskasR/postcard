import SceneKit
import UIKit
import simd
import TripCore

/// Builds the globe scene for a story and poses it for any time `t`.
/// Deterministic: `apply(t:)` fully sets every animated node from `t` alone, so the live
/// preview and the frame-by-frame exporter render identical frames.
///
/// Smoothness comes from:
///  • vehicles move by arc length along each route (no stepping between points), growing
///    out of the stop they leave and shrinking into the one they reach;
///  • the camera follows a precomputed, Gaussian-smoothed track (`ReelDirector`);
///  • each route is one tube mesh that grows continuously (not hundreds of segments).
final class GlobeAnimator {
    let scene = SCNScene()
    let cameraNode: SCNNode
    let director: ReelDirector
    var story: Story { director.story }
    let style: GlobeStyle

    private var arcs: [(core: SCNNode, glow: SCNNode)] = []
    private var drawn: [Float] = []
    private var rings: [SCNNode] = []
    private var vehicles: [Transport: SCNNode] = [:]
    private let shadow = Vehicles.shadow()
    private var traces: [CountryTrace] = []
    private var patches: [MapPatch] = []
    private let patchRoot = SCNNode()
    // Shared by every route, so one value per frame sets all line widths.
    private let coreMaterials = (0...3).map { Tube.coreMaterial(level: $0) }
    private let glowMaterial = Tube.glowMaterial()

    convenience init(story: Story, style: GlobeStyle = .current) {
        self.init(director: ReelDirector(story: story), style: style)
    }

    init(director: ReelDirector, style: GlobeStyle = .current) {
        self.director = director
        self.style = style
        cameraNode = GlobeKit.makeCamera()
        buildScene()
    }

    // MARK: Scene

    private func buildScene() {
        let options = story.options
        scene.background.contents = GlobeKit.starfield
        scene.rootNode.addChildNode(GlobeKit.makeEarth(style: style))
        scene.rootNode.addChildNode(patchRoot)
        GlobeKit.addLights(to: scene, cameraNode: cameraNode, style: style)
        scene.rootNode.addChildNode(cameraNode)

        for leg in story.legs {
            let core = SCNNode(), glow = SCNNode()
            core.renderingOrder = 10 + options.repeatLevel(leg.transport, trailIndex: leg.trailIndex)
            glow.renderingOrder = 15
            scene.rootNode.addChildNode(glow)
            scene.rootNode.addChildNode(core)
            arcs.append((core, glow))
            drawn.append(-1)

            let ring = Self.ring(color: options.palette.accent(for: leg.transport))
            ring.simdPosition = GlobeKit.vector(leg.to) * GlobeKit.roadRadius
            Self.orient(ring, normal: GlobeKit.vector(leg.to))
            ring.isHidden = true
            scene.rootNode.addChildNode(ring)
            rings.append(ring)

            if options.countryGlow, leg.entersNewCountry, let cc = leg.toCountryCode,
               let trace = CountryTrace(countryCode: cc, entry: leg.to, color: options.palette.glow,
                                        start: leg.arrivalTime - 0.2,
                                        traceDuration: max(1.15 / sqrt(options.pace.speed), 0.7)) {
                scene.rootNode.addChildNode(trace.node)
                traces.append(trace)
            }
        }

        for t in Set(story.legs.map(\.transport)) {
            let v = Vehicles.make(t, set: options.vehicles, accent: options.palette.accent(for: t))
            v.isHidden = true
            scene.rootNode.addChildNode(v)
            vehicles[t] = v
        }
        shadow.isHidden = true
        scene.rootNode.addChildNode(shadow)
    }

    /// Sharp close-up imagery for short legs (fetched ahead of time, see `MapPatches`).
    /// Replaces the current set; only new close-ups are built.
    func setPatches(_ images: [MapPatches.Image], emissive: Bool) {
        let ids = Set(images.map(\.tile.key))
        for p in patches where !ids.contains(p.id) { p.node.removeFromParentNode() }
        patches.removeAll { !ids.contains($0.id) }
        for img in images where !patches.contains(where: { $0.id == img.tile.key }) {
            let p = MapPatch(img, emissive: emissive)
            patches.append(p)
            patchRoot.addChildNode(p.node)
        }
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
        let cam = director.track.pose(at: t)

        // Routes: finished legs fully drawn, the active one up to the vehicle.
        for i in arcs.indices {
            var fraction: Float = 0
            if let li = f.legIndex {
                if i < li || (i == li && f.isOutro) { fraction = 1 }
                else if i == li { fraction = Float(f.progress) }
            }
            updateArc(i, fraction: fraction)

            // One expanding ring pulse when we land.
            let leg = story.legs[i]
            let since = t - leg.arrivalTime
            if since >= 0 && since < 0.9 && !leg.toIsHome {
                let k = Float(since / 0.9)
                rings[i].isHidden = false
                rings[i].simdScale = simd_float3(repeating: cam.markerScale * (0.6 + 3.2 * Float(Story.ease(Double(k)))))
                rings[i].opacity = CGFloat(0.9 * (1 - k))
            } else {
                rings[i].isHidden = true
            }
        }
        let width = Self.lineWidth(altitude: cam.altitude)
        for m in coreMaterials { m.setValue(NSNumber(value: width), forKey: "lineWidth") }
        glowMaterial.setValue(NSNumber(value: width * 2.8), forKey: "lineWidth")

        for trace in traces { trace.apply(t: t, altitude: cam.altitude) }
        if !patches.isEmpty {
            let fp = MapPatches.footprint(cam)
            for p in patches { p.apply(footprint: fp) }
        }

        // Vehicle: grows out of the stop it leaves, shrinks into the one it reaches.
        for v in vehicles.values { v.isHidden = true }
        shadow.isHidden = true
        if let li = f.legIndex, !f.isOutro {
            let leg = story.legs[li]
            let p = Float(f.progress)
            let grow = Self.growth(p)
            if grow > 0.002, let vehicle = vehicles[leg.transport] {
                let (pos, tangent) = director.paths[li].sample(p)
                let up = simd_normalize(pos)
                var forward = tangent
                if leg.transport != .flight { forward = simd_normalize(tangent - up * simd_dot(tangent, up)) }
                let full: Float = leg.transport == .flight ? 0.06 : 0.055
                let size = full * cam.altitude * grow
                vehicle.isHidden = false
                vehicle.simdScale = simd_float3(repeating: size)
                vehicle.simdPosition = pos
                vehicle.simdLook(at: vehicle.simdPosition + forward, up: up, localFront: simd_float3(0, 0, -1))

                if leg.transport == .flight {
                    // Ground shadow: larger and fainter the higher the plane is.
                    let height = max(simd_length(pos) - GlobeKit.roadRadius, 0)
                    let rel = height / max(cam.altitude, 0.02)
                    shadow.isHidden = false
                    shadow.simdPosition = up * (GlobeKit.surface + 0.00005)
                    Self.orientPlane(shadow, normal: up, forward: forward)
                    let spread = 1 + rel * 4
                    shadow.simdScale = simd_float3(size * 0.9 * spread, size * 0.9 * spread, 1)
                    shadow.opacity = CGFloat(max(0.12, 0.85 - rel * 2.5) * grow)
                }
            }
        }

        // Camera.
        cameraNode.simdPosition = cam.position
        cameraNode.simdLook(at: cam.target, up: cam.up, localFront: simd_float3(0, 0, -1))
    }

    /// 0 → 1 → 0 over a leg: a smooth swell out of the departure stop and a smooth shrink
    /// to nothing exactly on arrival (the way mult.dev's planes take off and land).
    static func growth(_ p: Float) -> Float {
        func s(_ x: Float) -> Float { let t = min(max(x, 0), 1); return t * t * t * (t * (t * 6 - 15) + 10) }
        return s(p / 0.2) * s((1 - p) / 0.2)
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
        let pts = director.paths[i].prefix(fraction)
        let level = story.options.repeatLevel(leg.transport, trailIndex: leg.trailIndex)
        let (c0, c1) = story.options.palette.colors(for: leg.transport, repeat: level)
        core.geometry = Tube.geometry(pts, radius: 0, sides: 6, startColor: c0, endColor: c1)
        core.geometry?.firstMaterial = coreMaterials[level]
        glow.geometry = Tube.geometry(pts, radius: 0, sides: 8, startColor: c0, endColor: c1)
        glow.geometry?.firstMaterial = glowMaterial
    }

    /// Route line half-width in globe units for a camera distance: about constant on screen.
    static func lineWidth(altitude h: Float) -> Float { 0.00001 + 0.00085 * h }

    static func colors(for transport: Transport) -> (UIColor, UIColor) {
        ReelOptions.current.palette.colors(for: transport)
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
