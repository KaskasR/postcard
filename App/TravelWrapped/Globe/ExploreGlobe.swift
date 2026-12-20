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
    /// Label width / height, to know how much screen each one takes.
    private var labelAspect: [Int: Float] = [:]
    /// Whether each label is showing (it fades towards this).
    private var labelShown: [Int: Bool] = [:]
    /// Label height on the globe (globe units, at scale 1).
    static let labelHeight: Float = 0.03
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

        // Routes. Flights (with separate arcs on, as in the video) get an arc per journey:
        // repeats and the way back bow out to their own side. Ground trips never split: one
        // line per road, a little brighter for every time you took it.
        struct Line { var leg: Leg; var fromPlace: Int; var count: Int }
        var lines: [String: Line] = [:], order: [String] = []
        var flightIndex: [String: Int] = [:]
        for leg in timeline.legs {
            let a = timeline.visit(leg.fromVisitID)?.placeID ?? -1, b = timeline.visit(leg.toVisitID)?.placeID ?? -2
            let pair = leg.transport.rawValue + ":" + [a, b].sorted().map(String.init).joined(separator: "-")
            if leg.transport == .flight && options.separateTrails {
                let index = flightIndex[pair, default: 0]
                flightIndex[pair] = index + 1
                let key = pair + "#\(index)"
                lines[key] = Line(leg: leg, fromPlace: a, count: 1); order.append(key)
            } else if lines[pair] != nil {
                lines[pair]!.count += 1
            } else {
                lines[pair] = Line(leg: leg, fromPlace: a, count: 1); order.append(pair)
            }
        }
        for key in order {
            guard let line = lines[key] else { continue }
            let leg = line.leg
            let path: GlobePath
            if leg.transport == .flight {
                let index = Int(key.split(separator: "#").last ?? "") ?? 0
                path = GlobePath.flight(from: leg.from, to: leg.to, km: leg.distanceKm,
                                        bow: options.separateTrails ? 0.045 + 0.04 * Float(index) : 0)
            } else {
                path = GlobePath.ground(from: leg.from, to: leg.to, route: routes[leg.id], hop: leg.transport == .boat)
            }
            let level = min(line.count - 1, 3)
            let (c0, c1) = options.palette.colors(for: leg.transport, repeat: level)
            let core = SCNNode(geometry: Tube.geometry(path.points, radius: 0, sides: 6, startColor: c0, endColor: c1))
            core.geometry?.firstMaterial = coreMaterial
            scene.rootNode.addChildNode(core)
            // The glow adds up, so a well-worn road shines a touch more.
            for _ in 0...level {
                let glow = SCNNode(geometry: Tube.geometry(path.points, radius: 0, sides: 8, startColor: c0, endColor: c1))
                glow.geometry?.firstMaterial = glowMaterial
                scene.rootNode.addChildNode(glow)
            }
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
            let (labelNode, aspect) = Self.labelNode(text: flag.isEmpty ? pin.label : "\(flag) \(pin.label)", home: pin.isHome)
            labelNode.name = "pin-\(id)"
            labelNode.opacity = 0
            labelAspect[id] = aspect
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

    private static func labelNode(text: String, home: Bool) -> (SCNNode, Float) {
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
        let h = CGFloat(labelHeight)
        let plane = SCNPlane(width: h * aspect, height: h)
        let m = SCNMaterial(); m.lightingModel = .constant; m.diffuse.contents = img
        m.isDoubleSided = true
        plane.firstMaterial = m
        let node = SCNNode(geometry: plane)
        let holder = SCNNode()
        node.simdPosition = simd_float3(0, labelLift, 0)   // above the pin, in screen space (billboard)
        holder.addChildNode(node)
        holder.constraints = [SCNBillboardConstraint()]
        holder.renderingOrder = 20
        return (holder, Float(aspect))
    }

    /// How far above its pin a label's centre sits (screen-up, at scale 1).
    private static let labelLift: Float = labelHeight / 2 + 0.009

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
        lock.lock(); let labelShown = self.labelShown; lock.unlock()
        for pin in pins {
            guard let node = pinNodes[pin.placeID] else { continue }
            let p = node.simdPosition
            // Skip pins on the far side of the planet.
            if simd_dot(simd_normalize(p), simd_normalize(camPos - p)) < 0 { continue }
            var targets = [p * 1.024]
            if labelShown[pin.placeID] == true, let l = labelNodes[pin.placeID] { targets.append(l.simdPosition) }
            for target in targets {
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
        declutter(renderer, dt: dt)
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
            let k = labelScale(id)
            node.simdScale = simd_float3(repeating: k)
            node.simdPosition = simd_normalize(node.simdPosition) * (1.0 + 0.024 * s)
        }
    }

    /// Labels keep about the same size on screen, growing a little as you zoom in (up to a
    /// quarter bigger close to the ground) so names stay readable.
    private func labelScale(_ id: Int) -> Float {
        let s = Float(min(max((distance - 1) / 0.75, 0.1), 3.4))
        let zoom = Float(min(max((2.4 - distance) / 1.3, 0), 1))
        return s * (1 + 0.25 * zoom) * (id == selected ? 1.1 : 1)
    }

    /// Shows as many labels as fit without touching: the selected place first, then home,
    /// then the places you went to most. The rest fade out until you zoom in further.
    private func declutter(_ renderer: SCNSceneRenderer, dt: Double) {
        lock.lock()
        let dist = distance, sel = selected
        lock.unlock()
        let cam = cameraNode.simdPosition
        let right = cameraNode.simdWorldRight, up = cameraNode.simdWorldUp
        let ranked = pins.sorted { a, b in
            func rank(_ p: Pin) -> (Int, Int, Int) { (p.placeID == sel ? 2 : 0, p.isHome ? 1 : 0, p.visits) }
            let ra = rank(a), rb = rank(b)
            return ra != rb ? ra > rb : a.placeID < b.placeID
        }
        var taken: [CGRect] = []
        var shown: [Int: Bool] = [:]
        for pin in ranked {
            guard let node = labelNodes[pin.placeID] else { continue }
            var show = false
            let base = simd_normalize(node.simdPosition)
            // Far side of the planet, or zoomed right out (only the selected place says its name).
            let facing = simd_dot(base, simd_normalize(cam - node.simdPosition)) > 0.12
            if facing && (dist < 3.4 || pin.placeID == sel) {
                let k = labelScale(pin.placeID)
                let h = Self.labelHeight * k, w = h * (labelAspect[pin.placeID] ?? 3)
                let c = node.simdPosition + up * (Self.labelLift * k)
                let p0 = renderer.projectPoint(SCNVector3(c - right * (w / 2) - up * (h / 2)))
                let p1 = renderer.projectPoint(SCNVector3(c + right * (w / 2) + up * (h / 2)))
                let rect = CGRect(x: CGFloat(min(p0.x, p1.x)), y: CGFloat(min(p0.y, p1.y)),
                                  width: CGFloat(abs(p1.x - p0.x)), height: CGFloat(abs(p1.y - p0.y)))
                    .insetBy(dx: -4, dy: -3)
                if pin.placeID == sel || !taken.contains(where: { $0.intersects(rect) }) {
                    show = true
                    taken.append(rect)
                }
            }
            shown[pin.placeID] = show
            let target: CGFloat = show ? 1 : 0
            node.opacity += (target - node.opacity) * CGFloat(min(dt * 12, 1))
            if abs(node.opacity - target) < 0.01 { node.opacity = target }
        }
        lock.lock(); labelShown = shown; lock.unlock()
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
