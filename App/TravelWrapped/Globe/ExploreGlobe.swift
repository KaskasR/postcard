import SceneKit
import UIKit
import SwiftUI
import simd
import TripCore

/// The explorable globe: every route of the year, a pin for every place, free to spin,
/// zoom and tap. Camera moves are driven by a small physics loop (inertia + eased fly-to)
/// so it feels like a maps app rather than a 3D viewer.
final class ExploreGlobe: NSObject, SCNSceneRendererDelegate {
    struct Pin {
        let placeID: Int
        let coordinate: Coordinate
        let label: String
        let isHome: Bool
        let visits: Int
    }

    let scene = SCNScene()
    let cameraNode = GlobeKit.makeCamera()
    var onSelect: ((Int?) -> Void)?

    private(set) var pins: [Pin] = []
    private var pinNodes: [Int: SCNNode] = [:]
    private var labelNodes: [Int: SCNNode] = [:]
    private var selected: Int?
    private let coreMaterial = Tube.coreMaterial()
    private let glowMaterial = Tube.glowMaterial()

    // Camera state (degrees / globe radii).
    private var lat: Double = 25, lon: Double = -40, distance: Double = 2.75
    private var velLat: Double = 0, velLon: Double = 0
    private var flight: (from: (Double, Double, Double), to: (Double, Double, Double), start: TimeInterval, duration: Double)?
    private var lastTime: TimeInterval = 0
    private var interacting = false
    private let lock = NSLock()

    /// Where the camera is, so rebuilding the globe (new colours, trails or map) keeps the view.
    var cameraState: (lat: Double, lon: Double, distance: Double) {
        lock.lock(); defer { lock.unlock() }
        return (lat, lon, distance)
    }

    init(timeline: TravelTimeline, routes: [Int: [Coordinate]], labels: (Int) -> String, style: GlobeStyle,
         options: ReelOptions = .current, camera: (lat: Double, lon: Double, distance: Double)? = nil) {
        super.init()
        scene.background.contents = GlobeKit.starfield
        scene.rootNode.addChildNode(GlobeKit.makeEarth(style: style))
        GlobeKit.addLights(to: scene, cameraNode: cameraNode, style: style)
        // Fit the globe to the screen's width (phones are tall and narrow).
        cameraNode.camera?.projectionDirection = .horizontal
        cameraNode.camera?.fieldOfView = 44
        scene.rootNode.addChildNode(cameraNode)

        // Routes. With separate trails on (as in the video), every journey gets its own line:
        // repeat flights and the way back bow out to their own side, drives run in lanes.
        var pairCounts: [String: Int] = [:]
        for leg in timeline.legs {
            let a = timeline.visit(leg.fromVisitID)?.placeID ?? -1, b = timeline.visit(leg.toVisitID)?.placeID ?? -2
            let pair = [a, b].sorted().map(String.init).joined(separator: "-")
            let index = pairCounts[pair, default: 0]
            pairCounts[pair] = index + 1
            if !options.separateTrails && index > 0 { continue }   // one line per route is enough
            let trails = options.separateTrails
            let path: GlobePath
            if leg.transport == .flight {
                path = GlobePath.flight(from: leg.from, to: leg.to, km: leg.distanceKm,
                                        bow: trails ? 0.045 + 0.04 * Float(index) : 0)
            } else {
                let base = min(max(2.1 * Float(leg.distanceKm) / 6371, 0.016), 1.2)
                let lane = 2.4 * GlobeAnimator.lineWidth(altitude: base)
                path = GlobePath.ground(from: leg.from, to: leg.to, route: routes[leg.id],
                                        offset: trails ? lane * (0.6 + Float(index)) : 0, hop: leg.transport == .boat)
            }
            let (c0, c1) = options.palette.colors(for: leg.transport)
            let core = SCNNode(geometry: Tube.geometry(path.points, radius: 0, sides: 6, startColor: c0, endColor: c1))
            core.geometry?.firstMaterial = coreMaterial
            let glow = SCNNode(geometry: Tube.geometry(path.points, radius: 0, sides: 8, startColor: c0, endColor: c1))
            glow.geometry?.firstMaterial = glowMaterial
            scene.rootNode.addChildNode(glow); scene.rootNode.addChildNode(core)
        }

        // Pins.
        let home = timeline.homePlaceID
        let counts = Dictionary(grouping: timeline.visits, by: \.placeID).mapValues(\.count)
        for id in timeline.usedPlaceIDs {
            let place = timeline.places[id]
            let pin = Pin(placeID: id, coordinate: place.center, label: labels(id), isHome: id == home, visits: counts[id] ?? 1)
            pins.append(pin)
            let node = Self.pinNode(home: pin.isHome)
            node.name = "pin-\(id)"
            let n = GlobeKit.vector(place.center)
            node.simdPosition = n * GlobeKit.roadRadius
            GlobeAnimator.orient(node, normal: n)
            scene.rootNode.addChildNode(node)
            pinNodes[id] = node

            let flag = place.name?.flag ?? ""
            let labelNode = Self.labelNode(text: flag.isEmpty ? pin.label : "\(flag) \(pin.label)", home: pin.isHome)
            labelNode.name = "pin-\(id)"
            labelNode.simdPosition = n * 1.012
            scene.rootNode.addChildNode(labelNode)
            labelNodes[id] = labelNode
        }
        if let camera {
            lat = camera.lat; lon = camera.lon; distance = camera.distance
        } else if let homeID = home, let c = pins.first(where: { $0.placeID == homeID })?.coordinate {
            lat = max(min(c.latitude - 8, 70), -70); lon = c.longitude
        }
        updateCamera()
    }

    // MARK: Nodes

    private static func pinNode(home: Bool) -> SCNNode {
        let root = SCNNode()
        let color = home ? Theme.lime : Theme.lilac
        let stalk = SCNCylinder(radius: 0.0009, height: 0.022)
        let sm = SCNMaterial(); sm.lightingModel = .constant; sm.diffuse.contents = UIColor(white: 1, alpha: 0.9)
        stalk.firstMaterial = sm
        let stalkNode = SCNNode(geometry: stalk); stalkNode.simdPosition = simd_float3(0, 0.011, 0)
        root.addChildNode(stalkNode)
        let head = SCNSphere(radius: 0.0055); head.segmentCount = 24
        let hm = SCNMaterial(); hm.lightingModel = .constant; hm.diffuse.contents = color; hm.emission.contents = color
        head.firstMaterial = hm
        let headNode = SCNNode(geometry: head); headNode.simdPosition = simd_float3(0, 0.024, 0)
        headNode.name = "head"
        root.addChildNode(headNode)
        let base = SCNTube(innerRadius: 0.003, outerRadius: 0.0055, height: 0.0003)
        let bm = SCNMaterial(); bm.lightingModel = .constant; bm.diffuse.contents = color.withAlphaComponent(0.8)
        base.firstMaterial = bm
        root.addChildNode(SCNNode(geometry: base))
        return root
    }

    private static func labelNode(text: String, home: Bool) -> SCNNode {
        let font = UIFont.systemFont(ofSize: 34, weight: .bold).rounded
        let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white]
        let textSize = (text as NSString).size(withAttributes: attrs)
        let size = CGSize(width: ceil(textSize.width) + 44, height: ceil(textSize.height) + 22)
        let img = UIGraphicsImageRenderer(size: size).image { _ in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2)
            Theme.ink.withAlphaComponent(0.78).setFill()
            let path = UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2)
            path.fill()
            (home ? Theme.lime : Theme.lilac).withAlphaComponent(0.7).setStroke()
            path.lineWidth = 3; path.stroke()
            (text as NSString).draw(at: CGPoint(x: 22, y: 11), withAttributes: attrs)
        }
        let aspect = size.width / size.height
        let plane = SCNPlane(width: 0.02 * aspect, height: 0.02)
        let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = img
        m.isDoubleSided = true
        plane.firstMaterial = m
        let node = SCNNode(geometry: plane)
        let holder = SCNNode()
        node.simdPosition = simd_float3(0, 0.026, 0)   // above the pin, in screen space (billboard)
        holder.addChildNode(node)
        holder.constraints = [SCNBillboardConstraint()]
        holder.renderingOrder = 20
        return holder
    }

    // MARK: Gestures (called from the main thread)

    func pan(translation: CGPoint, viewHeight: CGFloat, ended: Bool, velocity: CGPoint) {
        lock.lock(); defer { lock.unlock() }
        flight = nil
        let k = (distance - 1) * 52 / Double(viewHeight) // degrees per point, roughly matching the surface
        lon -= Double(translation.x) * k / max(cos(lat * .pi / 180), 0.2)
        lat += Double(translation.y) * k
        lat = min(max(lat, -82), 82)
        interacting = !ended
        if ended {
            velLon = -Double(velocity.x) * k / max(cos(lat * .pi / 180), 0.2)
            velLat = Double(velocity.y) * k
        } else { velLat = 0; velLon = 0 }
    }

    func pinch(scale: CGFloat, began: Bool) {
        lock.lock(); defer { lock.unlock() }
        flight = nil
        if began { pinchStart = distance }
        distance = min(max(pinchStart / Double(scale), 1.08), 6)
    }
    private var pinchStart: Double = 3

    func zoomIn(at coordinate: Coordinate?) {
        let target = coordinate ?? Coordinate(lat, lon)
        fly(to: target, distance: max(distance * 0.55, 1.15))
    }

    func fly(to c: Coordinate, distance d: Double, duration: Double = 0.9) {
        lock.lock(); defer { lock.unlock() }
        var toLon = c.longitude
        while toLon - lon > 180 { toLon -= 360 }
        while toLon - lon < -180 { toLon += 360 }
        flight = ((lat, lon, distance), (min(max(c.latitude - 6 * (d - 1), -80), 80), toLon, d), CACurrentMediaTime(), duration)
        velLat = 0; velLon = 0
    }

    func select(_ placeID: Int?) {
        selected = placeID
        for (id, node) in pinNodes {
            let head = node.childNode(withName: "head", recursively: false)
            let color = id == placeID ? Theme.pink : (pins.first { $0.placeID == id }?.isHome == true ? Theme.lime : Theme.lilac)
            head?.geometry?.firstMaterial?.diffuse.contents = color
            head?.geometry?.firstMaterial?.emission.contents = color
        }
        if let id = placeID, let pin = pins.first(where: { $0.placeID == id }) {
            fly(to: pin.coordinate, distance: min(distance, 1.6))
        }
    }

    /// Nearest pin to a tap, within a finger's width.
    func pinID(at point: CGPoint, in view: SCNView) -> Int? {
        var best: (Int, CGFloat)?
        let camPos = cameraNode.simdPosition
        for pin in pins {
            guard let node = pinNodes[pin.placeID] else { continue }
            let p = node.simdPosition
            // Skip pins on the far side of the planet.
            if simd_dot(simd_normalize(p), simd_normalize(camPos - p)) < 0 { continue }
            for target in [p * 1.024, labelNodes[pin.placeID]!.simdPosition] {
                let s = view.projectPoint(SCNVector3(target))
                let d = hypot(CGFloat(s.x) - point.x, CGFloat(s.y) - point.y)
                if d < 34 && d < (best?.1 ?? .infinity) { best = (pin.placeID, d) }
            }
        }
        return best?.0
    }

    // MARK: Render loop

    func renderer(_ renderer: SCNSceneRenderer, updateAtTime time: TimeInterval) {
        lock.lock()
        let dt = lastTime == 0 ? 1 / 60 : min(time - lastTime, 0.05)
        lastTime = time
        if let f = flight {
            let p = min((CACurrentMediaTime() - f.start) / f.duration, 1)
            let e = Story.ease(p)
            lat = f.from.0 + (f.to.0 - f.from.0) * e
            lon = f.from.1 + (f.to.1 - f.from.1) * e
            // Pull out a little mid-flight for long hops, like a maps app.
            let hop = min(abs(f.to.1 - f.from.1) + abs(f.to.0 - f.from.0), 120) / 120
            distance = f.from.2 + (f.to.2 - f.from.2) * e + hop * 0.8 * sin(.pi * e)
            if p >= 1 { flight = nil }
        } else if !interacting {
            lat += velLat * dt; lon += velLon * dt
            lat = min(max(lat, -82), 82)
            let decay = pow(0.04, dt)   // ~96% of the speed gone after a second
            velLat *= decay; velLon *= decay
        }
        updateCamera()
        lock.unlock()
    }

    private func updateCamera() {
        let c = Coordinate(lat, lon)
        let n = GlobeKit.vector(c)
        cameraNode.simdPosition = n * Float(distance)
        cameraNode.simdLook(at: .zero, up: simd_float3(0, 1, 0), localFront: simd_float3(0, 0, -1))
        let w = GlobeAnimator.lineWidth(altitude: Float(distance - 1)) * 1.3
        coreMaterial.setValue(NSNumber(value: w), forKey: "lineWidth")
        glowMaterial.setValue(NSNumber(value: w * 2.6), forKey: "lineWidth")
        // Pins and labels keep a constant on-screen size; labels show when zoomed in enough.
        let s = Float(min(max((distance - 1) / 0.75, 0.15), 3.4))
        for (id, node) in pinNodes {
            let big: Float = id == selected ? 1.5 : 1
            node.simdScale = simd_float3(repeating: s * big)
        }
        for (id, node) in labelNodes {
            node.simdScale = simd_float3(repeating: s)
            let pin = pins.first { $0.placeID == id }
            let show = id == selected || distance < 2.2 || (pin?.isHome == true && distance < 3.6)
            node.opacity = show ? 1 : 0
            node.simdPosition = simd_normalize(node.simdPosition) * (1.0 + 0.024 * s)
        }
    }
}

private extension UIFont {
    var rounded: UIFont {
        guard let d = fontDescriptor.withDesign(.rounded) else { return self }
        return UIFont(descriptor: d, size: pointSize)
    }
}

/// SwiftUI wrapper with gestures.
struct ExploreGlobeView: UIViewRepresentable {
    let globe: ExploreGlobe

    func makeCoordinator() -> Coordinator { Coordinator(globe: globe) }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView()
        view.scene = globe.scene
        view.pointOfView = globe.cameraNode
        view.delegate = globe
        view.rendersContinuously = true
        view.isPlaying = true
        view.preferredFramesPerSecond = 60
        view.antialiasingMode = .multisampling4X
        view.backgroundColor = .black
        let c = context.coordinator
        c.view = view
        view.addGestureRecognizer(UIPanGestureRecognizer(target: c, action: #selector(Coordinator.pan(_:))))
        view.addGestureRecognizer(UIPinchGestureRecognizer(target: c, action: #selector(Coordinator.pinch(_:))))
        let double = UITapGestureRecognizer(target: c, action: #selector(Coordinator.doubleTap(_:)))
        double.numberOfTapsRequired = 2
        view.addGestureRecognizer(double)
        let tap = UITapGestureRecognizer(target: c, action: #selector(Coordinator.tap(_:)))
        tap.require(toFail: double)
        view.addGestureRecognizer(tap)
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {}

    final class Coordinator: NSObject {
        let globe: ExploreGlobe
        weak var view: SCNView?
        private var last: CGPoint = .zero
        init(globe: ExploreGlobe) { self.globe = globe }

        @objc func pan(_ g: UIPanGestureRecognizer) {
            guard let view else { return }
            let tr = g.translation(in: view)
            if g.state == .began { last = .zero }
            let delta = CGPoint(x: tr.x - last.x, y: tr.y - last.y)
            last = tr
            let ended = g.state == .ended || g.state == .cancelled
            globe.pan(translation: delta, viewHeight: view.bounds.height, ended: ended, velocity: g.velocity(in: view))
        }

        @objc func pinch(_ g: UIPinchGestureRecognizer) {
            globe.pinch(scale: g.scale, began: g.state == .began)
        }

        @objc func tap(_ g: UITapGestureRecognizer) {
            guard let view else { return }
            let id = globe.pinID(at: g.location(in: view), in: view)
            globe.onSelect?(id)
        }

        @objc func doubleTap(_ g: UITapGestureRecognizer) {
            guard let view else { return }
            let p = g.location(in: view)
            let hits = view.hitTest(p, options: [.searchMode: SCNHitTestSearchMode.closest.rawValue])
            let c = hits.first { $0.node.name == "earth" }.map { GlobeKit.coordinate(simd_float3($0.worldCoordinates)) }
            globe.zoomIn(at: c)
        }
    }
}
