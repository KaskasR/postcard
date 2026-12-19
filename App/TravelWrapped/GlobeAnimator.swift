import SceneKit
import UIKit
import simd
import TripCore

/// Builds the globe scene for a story and poses it for any time `t`.
/// Deterministic: `apply(t:)` fully sets every animated node, so the preview and the
/// frame-by-frame exporter render identical frames.
final class GlobeAnimator {
    let scene = SCNScene()
    let cameraNode = SCNNode()
    private let earth = SCNNode()
    private let vehicle = SCNNode()
    private let groundVehicle = SCNNode()
    private var arcs: [[SCNNode]] = []
    private var arcPoints: [[simd_float3]] = []
    private var markers: [SCNNode] = []
    let story: Story

    static let arcColor = UIColor(red: 0.35, green: 0.65, blue: 1.0, alpha: 1)

    init(story: Story) {
        self.story = story
        buildScene()
    }

    // MARK: Geometry helpers

    /// Unit-sphere position matching SCNSphere's equirectangular texture mapping
    /// (checked against the NASA texture: arcs land on the right cities).
    static func vector(_ c: Coordinate) -> simd_float3 {
        let φ = Float(c.latitude * .pi / 180), λ = Float(c.longitude * .pi / 180)
        return simd_float3(cos(φ) * sin(λ), sin(φ), cos(φ) * cos(λ))
    }

    static func slerp(_ a: simd_float3, _ b: simd_float3, _ t: Float) -> simd_float3 {
        let d = max(-1, min(1, simd_dot(a, b)))
        let θ = acos(d)
        if θ < 1e-4 { return simd_normalize(simd_mix(a, b, simd_float3(repeating: t))) }
        return (sin((1 - t) * θ) * a + sin(t * θ) * b) / sin(θ)
    }

    // MARK: Scene

    private func buildScene() {
        scene.background.contents = UIColor.black

        let sphere = SCNSphere(radius: 1)
        sphere.segmentCount = 128
        let m = SCNMaterial()
        m.diffuse.contents = UIImage(named: "earth") ?? Self.fallbackEarthTexture()
        m.lightingModel = .lambert
        sphere.firstMaterial = m
        earth.geometry = sphere
        scene.rootNode.addChildNode(earth)

        let atmosphereSphere = SCNSphere(radius: 1.025)
        atmosphereSphere.segmentCount = 128
        let atmosphere = SCNNode(geometry: atmosphereSphere)
        let am = SCNMaterial()
        am.diffuse.contents = UIColor(red: 0.3, green: 0.6, blue: 1, alpha: 1)
        am.emission.contents = UIColor(red: 0.2, green: 0.45, blue: 1, alpha: 1)
        am.transparency = 0.12
        am.lightingModel = .constant
        am.writesToDepthBuffer = false
        atmosphere.geometry?.firstMaterial = am
        scene.rootNode.addChildNode(atmosphere)

        let ambient = SCNNode(); ambient.light = SCNLight(); ambient.light?.type = .ambient
        ambient.light?.intensity = 450
        scene.rootNode.addChildNode(ambient)

        let camera = SCNCamera()
        camera.fieldOfView = 40
        camera.zNear = 0.01
        camera.zFar = 50
        camera.wantsHDR = true
        camera.bloomIntensity = 1.2
        camera.bloomThreshold = 0.6
        cameraNode.camera = camera
        // Key light rides with the camera so the visible face is always lit.
        let key = SCNNode(); key.light = SCNLight(); key.light?.type = .directional; key.light?.intensity = 700
        key.simdPosition = simd_float3(0.5, 0.6, 0)
        key.simdLook(at: simd_float3(0, 0, -1))
        cameraNode.addChildNode(key)
        scene.rootNode.addChildNode(cameraNode)

        for leg in story.legs { buildArc(leg) }
        buildVehicle()
    }

    private func buildArc(_ leg: Story.StoryLeg) {
        let a = Self.vector(leg.from), b = Self.vector(leg.to)
        let n = 64
        let lift: Float = leg.transport == .flight ? Float(min(0.015 + leg.distanceKm / 45_000, 0.17)) : 0.004
        let pts = (0...n).map { i -> simd_float3 in
            let s = Float(i) / Float(n)
            return Self.slerp(a, b, s) * (1.002 + lift * sin(.pi * s))
        }
        let mat = SCNMaterial()
        mat.lightingModel = .constant
        mat.diffuse.contents = Self.arcColor
        mat.emission.contents = Self.arcColor
        var segs: [SCNNode] = []
        for i in 0..<n {
            let p0 = pts[i], p1 = pts[i + 1]
            let cyl = SCNCylinder(radius: leg.transport == .flight ? 0.0028 : 0.0022, height: CGFloat(simd_distance(p0, p1)))
            cyl.radialSegmentCount = 6
            cyl.firstMaterial = mat
            let node = SCNNode(geometry: cyl)
            node.simdPosition = (p0 + p1) / 2
            node.simdLook(at: p1, up: simd_float3(0, 1, 0), localFront: simd_float3(0, 1, 0))
            node.isHidden = true
            scene.rootNode.addChildNode(node)
            segs.append(node)
        }
        arcs.append(segs)
        arcPoints.append(pts)

        let marker = SCNNode(geometry: SCNSphere(radius: 0.008))
        let mm = SCNMaterial(); mm.lightingModel = .constant; mm.diffuse.contents = UIColor.white
        mm.emission.contents = UIColor.white
        marker.geometry?.firstMaterial = mm
        marker.simdPosition = b * 1.003
        marker.isHidden = true
        scene.rootNode.addChildNode(marker)
        markers.append(marker)
    }

    private func buildVehicle() {
        let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = UIColor.white
        m.emission.contents = UIColor.white
        let cone = SCNCone(topRadius: 0, bottomRadius: 0.012, height: 0.04)
        cone.firstMaterial = m
        vehicle.geometry = cone
        vehicle.isHidden = true
        scene.rootNode.addChildNode(vehicle)
        let dot = SCNSphere(radius: 0.011)
        dot.firstMaterial = m
        groundVehicle.geometry = dot
        groundVehicle.isHidden = true
        scene.rootNode.addChildNode(groundVehicle)
    }

    // MARK: Animation

    func apply(t: Double) {
        let f = story.frame(at: t)

        // Arcs: finished legs fully drawn, active leg drawn up to progress.
        for (i, segs) in arcs.enumerated() {
            let shown: Int
            if let li = f.legIndex, i < li || (i == li && f.isOutro) { shown = segs.count }
            else if let li = f.legIndex, i == li { shown = Int(Double(segs.count) * f.progress) }
            else { shown = 0 }
            for (k, s) in segs.enumerated() { s.isHidden = k >= shown }
            markers[i].isHidden = shown < segs.count
        }

        // Camera focus follows the vehicle; zooms out on long legs.
        var focus = simd_float3(0, 0.3, 1)
        var distance: Float = 3.2
        if let li = f.legIndex, !f.isOutro {
            let leg = story.legs[li]
            let pts = arcPoints[li]
            let idx = min(Int(Double(pts.count - 1) * f.progress), pts.count - 2)
            let pos = pts[idx]
            focus = simd_normalize(pos)
            let zoomOut = Float(min(leg.distanceKm / 5000, 1.4))
            distance = 2.0 + zoomOut * Float(sin(.pi * f.progress)) + zoomOut * 0.4

            let flying = leg.transport == .flight
            vehicle.isHidden = !flying
            groundVehicle.isHidden = flying
            vehicle.simdPosition = pos
            groundVehicle.simdPosition = pos
            vehicle.simdLook(at: pts[idx + 1], up: simd_normalize(pos), localFront: simd_float3(0, 1, 0))
        } else if f.isOutro {
            vehicle.isHidden = true
            groundVehicle.isHidden = true
            // Slow orbit over everything at the end.
            let outroT = Float(t - (story.duration - story.outro))
            let base = story.legs.last.map { Self.vector($0.to) } ?? focus
            let angle = outroT * 0.25
            focus = simd_normalize(simd_quatf(angle: angle, axis: simd_float3(0, 1, 0)).act(base))
            distance = 3.4
        } else {
            vehicle.isHidden = true
            groundVehicle.isHidden = true
            // Intro: swing in from far away onto the first origin.
            let p = Float(Story.ease(min(t / story.intro, 1)))
            let target = story.legs.first.map { Self.vector($0.from) } ?? focus
            let start = simd_normalize(simd_quatf(angle: -1.2, axis: simd_float3(0, 1, 0)).act(target))
            focus = Self.slerp(start, target, p)
            distance = 4.5 - 2.3 * p
        }
        // Look from slightly south of the focus point, like a tilted map camera.
        let tilted = simd_normalize(focus + simd_float3(0, -0.18, 0))
        cameraNode.simdPosition = tilted * distance
        cameraNode.simdLook(at: focus * 0.6, up: simd_float3(0, 1, 0), localFront: simd_float3(0, 0, -1))
    }

    // MARK: Fallback texture

    /// Used if the "earth" image asset is missing: deep-blue ocean with a lat/long graticule.
    static func fallbackEarthTexture() -> UIImage {
        let size = CGSize(width: 2048, height: 1024)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let cg = ctx.cgContext
            let colors = [UIColor(red: 0.02, green: 0.12, blue: 0.32, alpha: 1).cgColor,
                          UIColor(red: 0.05, green: 0.25, blue: 0.55, alpha: 1).cgColor,
                          UIColor(red: 0.02, green: 0.12, blue: 0.32, alpha: 1).cgColor] as CFArray
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.5, 1])!
            cg.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            cg.setStrokeColor(UIColor(white: 1, alpha: 0.12).cgColor)
            cg.setLineWidth(1.5)
            for i in 0...36 { let x = size.width * CGFloat(i) / 36; cg.move(to: CGPoint(x: x, y: 0)); cg.addLine(to: CGPoint(x: x, y: size.height)) }
            for j in 0...18 { let y = size.height * CGFloat(j) / 18; cg.move(to: CGPoint(x: 0, y: y)); cg.addLine(to: CGPoint(x: size.width, y: y)) }
            cg.strokePath()
        }
    }
}
