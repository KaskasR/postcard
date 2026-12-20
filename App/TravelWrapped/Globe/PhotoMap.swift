import SwiftUI
import MapKit
import simd
import TripCore

// MARK: - Look

/// The Globe tab's map: Apple Maps, as a satellite globe or a flat map.
enum MapLook: String, CaseIterable, Identifiable {
    case satellite, hybrid, dark, light
    var id: String { rawValue }
    static let storageKey = "mapLook"

    var isGlobe: Bool { self == .satellite || self == .hybrid }
    var title: String {
        switch self {
        case .satellite: return "Satellite"
        case .hybrid: return "Satellite + names"
        case .dark: return "Night map"
        case .light: return "Day map"
        }
    }
    var subtitle: String { isGlobe ? "3D globe" : "Flat map" }
    var symbol: String {
        switch self {
        case .satellite: return "globe.americas.fill"
        case .hybrid: return "globe.europe.africa.fill"
        case .dark: return "moon.stars.fill"
        case .light: return "sun.max.fill"
        }
    }
    var tint: [Color] {
        switch self {
        case .satellite: return [Color(red: 0.12, green: 0.32, blue: 0.48), Color(red: 0.36, green: 0.52, blue: 0.3)]
        case .hybrid: return [Color(red: 0.16, green: 0.36, blue: 0.5), Color(red: 0.58, green: 0.5, blue: 0.32)]
        case .dark: return [Color(red: 0.1, green: 0.12, blue: 0.24), Color(red: 0.2, green: 0.2, blue: 0.34)]
        case .light: return [Color(red: 0.86, green: 0.9, blue: 0.84), Color(red: 0.7, green: 0.82, blue: 0.92)]
        }
    }

    @MainActor func configuration() -> MKMapConfiguration {
        switch self {
        case .satellite: return MKImageryMapConfiguration(elevationStyle: .realistic)
        case .hybrid:
            let c = MKHybridMapConfiguration(elevationStyle: .realistic)
            c.pointOfInterestFilter = .excludingAll
            return c
        case .dark, .light:
            let c = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            c.pointOfInterestFilter = .excludingAll
            return c
        }
    }
}

// MARK: - Data

/// Photos taken within a few dozen metres of each other: one pin. The map's own clustering
/// gathers pins further apart as you zoom out.
struct PhotoGroup: Hashable {
    var coordinate: Coordinate
    var ids: [String]
    /// The photo on the polaroid: one you picked for a video, else the newest.
    var cover: String
    var newest: Date

    /// ~40 m cells (smaller than any street block), averaged so a pin sits among its photos.
    static func make(_ points: [PhotoPoint], picks: Set<String>) -> [PhotoGroup] {
        let cell = 0.0004
        var cells: [String: [PhotoPoint]] = [:]
        for p in points {
            let key = "\(Int((p.coordinate.latitude / cell).rounded(.down))),\(Int((p.coordinate.longitude / cell).rounded(.down)))"
            cells[key, default: []].append(p)
        }
        return cells.values.map { pts in
            let sorted = pts.sorted { $0.date < $1.date }
            let lat = pts.reduce(0) { $0 + $1.coordinate.latitude } / Double(pts.count)
            let lon = pts.reduce(0) { $0 + $1.coordinate.longitude } / Double(pts.count)
            let cover = sorted.last(where: { picks.contains($0.id) })?.id ?? sorted.last!.id
            return PhotoGroup(coordinate: Coordinate(lat, lon), ids: sorted.map(\.id), cover: cover, newest: sorted.last!.date)
        }
        .sorted { $0.ids.count > $1.ids.count }
    }
}

/// One travel line on the map.
struct MapLine {
    var coordinates: [CLLocationCoordinate2D]
    var geodesic: Bool
    var colors: (UIColor, UIColor)
    var level: Int
    /// Flights: the ends and the sideways bow, for the arc drawn rising off the map.
    var flight: (from: Coordinate, to: Coordinate, bow: Double)?

    /// Same rules as the globe and the videos: flights (with separate arcs on) get an arc
    /// each, bowing to alternate sides; a road taken again stays one line, a little brighter.
    static func make(_ tl: TravelTimeline, routes: [Int: [Coordinate]], options: ReelOptions) -> [MapLine] {
        struct Line { var leg: Leg; var index: Int; var count: Int }
        var lines: [String: Line] = [:], order: [String] = []
        var flightIndex: [String: Int] = [:]
        for leg in tl.legs {
            let a = tl.visit(leg.fromVisitID)?.placeID ?? -1, b = tl.visit(leg.toVisitID)?.placeID ?? -2
            let pair = leg.transport.rawValue + ":" + [a, b].sorted().map(String.init).joined(separator: "-")
            if leg.transport == .flight && options.separateTrails {
                let i = flightIndex[pair, default: 0]
                flightIndex[pair] = i + 1
                lines[pair + "#\(i)"] = Line(leg: leg, index: i, count: 1); order.append(pair + "#\(i)")
            } else if lines[pair] != nil {
                lines[pair]!.count += 1
            } else {
                lines[pair] = Line(leg: leg, index: 0, count: 1); order.append(pair)
            }
        }
        return order.compactMap { key in
            guard let line = lines[key] else { return nil }
            let leg = line.leg
            let level = min(line.count - 1, 3)
            let colors = options.palette.colors(for: leg.transport, repeat: level)
            if leg.transport == .flight {
                // Alternate sides: 0 straight, then right, left, further right...
                let side: Double = line.index % 2 == 1 ? 1 : -1
                let bow = line.index == 0 ? 0 : side * 0.1 * Double((line.index + 1) / 2)
                return MapLine(coordinates: arc(leg.from, leg.to, bow: bow), geodesic: true, colors: colors, level: level,
                               flight: (leg.from, leg.to, bow))
            }
            if let r = routes[leg.id], r.count > 1, leg.transport != .boat {
                return MapLine(coordinates: r.map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) },
                               geodesic: false, colors: colors, level: level)
            }
            return MapLine(coordinates: [leg.from, leg.to].map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) },
                           geodesic: true, colors: colors, level: level)
        }
    }

    /// Points along the great circle from a to b, pushed sideways by `bow` (a share of the
    /// arc's length) in the middle. Drawn as a geodesic polyline, so it's right on the
    /// globe and across the date line.
    static func arc(_ a: Coordinate, _ b: Coordinate, bow: Double) -> [CLLocationCoordinate2D] {
        let ends = [a, b].map { CLLocationCoordinate2D(latitude: $0.latitude, longitude: $0.longitude) }
        guard bow != 0 else { return ends }
        func v(_ c: Coordinate) -> SIMD3<Double> {
            let la = c.latitude * .pi / 180, lo = c.longitude * .pi / 180
            return SIMD3(cos(la) * cos(lo), cos(la) * sin(lo), sin(la))
        }
        let p = v(a), q = v(b)
        let angle = acos(max(-1, min(1, simd_dot(p, q))))
        guard angle > 1e-4 else { return ends }
        let n = simd_normalize(simd_cross(p, q))
        return (0...8).map { i in
            let f = Double(i) / 8
            let s = (sin((1 - f) * angle) * p + sin(f * angle) * q) / sin(angle)
            let w = simd_normalize(s + n * (bow * angle * sin(.pi * f)))
            return CLLocationCoordinate2D(latitude: asin(w.z) * 180 / .pi, longitude: atan2(w.y, w.x) * 180 / .pi)
        }
    }
}

/// A place you travelled to: a label on the map that opens all its photos.
struct PlacePin: Hashable {
    var id: Int
    var coordinate: Coordinate
    var title: String
    var flag: String
    var photos: Int
}

// MARK: - Map view

/// Lets SwiftUI move the camera of the map it doesn't own.
@MainActor
final class PhotoMapController {
    weak var mapView: MKMapView?

    func fly(to c: Coordinate, distance: Double = 60_000) {
        guard let map = mapView else { return }
        let cam = MKMapCamera(lookingAtCenter: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude),
                              fromDistance: distance, pitch: 0, heading: 0)
        map.setCamera(cam, animated: true)
    }

    func show(_ coords: [Coordinate]) {
        guard let map = mapView, !coords.isEmpty else { return }
        if coords.count == 1 { fly(to: coords[0], distance: 2_000); return }
        var rect = MKMapRect.null
        for c in coords {
            let p = MKMapPoint(CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude))
            rect = rect.union(MKMapRect(x: p.x, y: p.y, width: 1, height: 1))
        }
        let pad = max(rect.width, rect.height) * 0.25 + 400
        map.setVisibleMapRect(rect.insetBy(dx: -pad, dy: -pad), edgePadding: UIEdgeInsets(top: 140, left: 40, bottom: 160, right: 40), animated: true)
    }
}

struct PhotoMapView: UIViewRepresentable {
    let groups: [PhotoGroup]
    let groupsKey: String
    let lines: [MapLine]
    let linesKey: String
    let places: [PlacePin]
    let placesKey: String
    let look: MapLook
    let start: Coordinate?
    let controller: PhotoMapController
    var onSelect: ([String], Coordinate) -> Void
    var onPlace: (Int) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.register(PolaroidView.self, forAnnotationViewWithReuseIdentifier: PolaroidView.reuse)
        map.register(PlacePinView.self, forAnnotationViewWithReuseIdentifier: PlacePinView.reuse)
        map.showsCompass = false
        map.pointOfInterestFilter = .excludingAll
        map.cameraZoomRange = MKMapView.CameraZoomRange(maxCenterCoordinateDistance: 40_000_000)
        // Keep Apple's logo and Legal link clear of the header and the tab bar.
        map.layoutMargins = UIEdgeInsets(top: 110, left: 10, bottom: 104, right: 10)
        let arcs = context.coordinator.arcs
        arcs.frame = map.bounds
        arcs.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        map.addSubview(arcs)
        controller.mapView = map
        context.coordinator.onSelect = onSelect
        context.coordinator.onPlace = onPlace
        apply(look, to: map, coordinator: context.coordinator)
        let c = start ?? Coordinate(30, 0)
        map.camera = MKMapCamera(lookingAtCenter: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude),
                                 fromDistance: look.isGlobe ? 16_000_000 : 9_000_000, pitch: 0, heading: 0)
        update(map, context: context)
        // MapKit reports no region until the camera first moves: nudge it once it's on screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let cam = map.camera.copy() as! MKMapCamera
            cam.centerCoordinateDistance *= 0.9
            map.setCamera(cam, animated: true)
        }
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.onSelect = onSelect
        context.coordinator.onPlace = onPlace
        if context.coordinator.look != look { apply(look, to: map, coordinator: context.coordinator) }
        update(map, context: context)
    }

    private func apply(_ look: MapLook, to map: MKMapView, coordinator: Coordinator) {
        // The 3D globe draws lines wider than the flat map: redraw them at its own width.
        if coordinator.look?.isGlobe != look.isGlobe { coordinator.linesKey = "" }
        coordinator.look = look
        map.preferredConfiguration = look.configuration()
        map.overrideUserInterfaceStyle = look == .light ? .light : .dark
    }

    private func update(_ map: MKMapView, context: Context) {
        let co = context.coordinator
        if co.groupsKey != groupsKey {
            co.groupsKey = groupsKey
            co.setGroups(groups, on: map)
        }
        if co.placesKey != placesKey {
            co.placesKey = placesKey
            co.setPlaces(places, on: map)
        }
        if co.linesKey != linesKey {
            co.linesKey = linesKey
            map.removeOverlays(map.overlays)
            co.styles = [:]
            co.renderers = [:]
            // Glows first so every line sits on top of all the glows.
            var glows: [MKOverlay] = [], cores: [MKOverlay] = []
            let k: CGFloat = co.look?.isGlobe == true ? 0.62 : 1
            for line in lines {
                var coords = line.coordinates
                let make: () -> MKPolyline = {
                    line.geodesic ? MKGeodesicPolyline(coordinates: &coords, count: coords.count)
                                  : MKPolyline(coordinates: &coords, count: coords.count)
                }
                let glow = make(), core = make()
                // A flight's line on the ground is its shadow: the arc itself rises above it.
                let shadow: CGFloat = line.flight == nil ? 1 : 0.28
                co.styles[ObjectIdentifier(glow)] = .init(colors: line.colors, width: k * (5.5 + CGFloat(line.level) * 1.2),
                                                         alpha: (0.2 + 0.06 * CGFloat(line.level)) * shadow, glow: true)
                co.styles[ObjectIdentifier(core)] = .init(colors: line.colors, width: k * (2.2 + CGFloat(line.level) * 0.45) * (line.flight == nil ? 1 : 0.7),
                                                         alpha: shadow, glow: false)
                // Flights keep only a thin shadow: their glow is on the arc in the air.
                if line.flight == nil { glows.append(glow) }
                cores.append(core)
            }
            map.addOverlays(glows, level: .aboveRoads)
            map.addOverlays(cores, level: .aboveRoads)
            co.arcs.set(lines.filter { $0.flight != nil })
            co.refresh(map)
        }
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        struct Style { var colors: (UIColor, UIColor); var width: CGFloat; var alpha: CGFloat; var glow: Bool }
        var styles: [ObjectIdentifier: Style] = [:]
        var renderers: [ObjectIdentifier: MKGradientPolylineRenderer] = [:]
        var groupsKey = "", linesKey = "", placesKey = ""
        var look: MapLook?
        var onSelect: ([String], Coordinate) -> Void = { _, _ in }
        var onPlace: (Int) -> Void = { _ in }
        let arcs = FlightArcsView()

        private var places: [PlacePin] = []
        private var placeClusters: PhotoClusters?
        private var placeLevel = -1
        private var tags: [String: PlaceAnnotation] = [:]

        private var groups: [PhotoGroup] = []
        private var clusters: PhotoClusters?
        private var level = -1
        private var stacks: [String: StackAnnotation] = [:]
        /// How far the lines have faded for the zoom, in twentieths (20 = full).
        private var fadeStep = -1

        func setGroups(_ groups: [PhotoGroup], on map: MKMapView) {
            self.groups = groups
            clusters = PhotoClusters(groups.map { .init(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, count: $0.ids.count) })
            map.removeAnnotations(Array(stacks.values))
            stacks = [:]
            level = -1
            refresh(map)
        }

        func setPlaces(_ places: [PlacePin], on map: MKMapView) {
            self.places = places
            placeClusters = PhotoClusters(places.map { .init(latitude: $0.coordinate.latitude, longitude: $0.coordinate.longitude, count: $0.photos) })
            map.removeAnnotations(Array(tags.values))
            tags = [:]
            placeLevel = -1
            refresh(map)
        }

        /// Called on every frame the map moves: cheap unless the zoom crosses a level.
        func refresh(_ map: MKMapView) {
            guard let (perPoint, latitude) = Self.worldPerPoint(map) else { return }
            // Photo stacks: pins closer than a polaroid or two share one. Levels come in
            // steps of two, so this keeps stacks 58–116 points apart: never on top of each other.
            let level = PhotoClusters.level(forRadius: perPoint * 116)
            if level != self.level {
                self.level = level
                updateStacks(map)
            }
            // Trip tags are always shown: ones that would overlap become one ("Tokyo +2").
            let placeLevel = PhotoClusters.level(forRadius: perPoint * 150)
            if placeLevel != self.placeLevel {
                self.placeLevel = placeLevel
                updateTags(map)
            }
            // Lines thin out and fade as you zoom in, to a hairline inside a city.
            let metresPerPoint = perPoint * 40_075_016 * max(cos(latitude * .pi / 180), 0.05)
            let f = max(0, min(1, (log2(metresPerPoint) - log2(6)) / (log2(8_000) - log2(6))))
            let step = Int((f * 20).rounded())
            if step != fadeStep {
                fadeStep = step
                restyle()
            }
            arcs.update(map: map, globe: look?.isGlobe == true, fade: Double(step) / 20)
        }

        private func updateStacks(_ map: MKMapView) {
            guard let clusters else { return }
            var next: [String: StackAnnotation] = [:]
            for s in clusters.stacks(level: level) {
                let members = s.members.map { groups[$0] }
                let key = "\(groups[s.seed].cover)|\(members.count)"
                next[key] = stacks[key] ?? StackAnnotation(seed: groups[s.seed], groups: members)
            }
            let gone = stacks.filter { next[$0.key] == nil }.map(\.value)
            let new = next.filter { stacks[$0.key] == nil }.map(\.value)
            stacks = next
            map.removeAnnotations(gone)
            map.addAnnotations(new)
        }

        private func updateTags(_ map: MKMapView) {
            guard let placeClusters else { return }
            var next: [String: PlaceAnnotation] = [:]
            for s in placeClusters.stacks(level: placeLevel) {
                let key = "\(places[s.seed].id)|\(s.members.count)"
                next[key] = tags[key] ?? PlaceAnnotation(s.members.map { places[$0] })
            }
            let gone = tags.filter { next[$0.key] == nil }.map(\.value)
            let new = next.filter { tags[$0.key] == nil }.map(\.value)
            tags = next
            map.removeAnnotations(gone)
            map.addAnnotations(new)
        }

        private func restyle() {
            let f = CGFloat(max(fadeStep, 0)) / 20
            for (id, r) in renderers {
                guard let s = styles[id] else { continue }
                r.lineWidth = s.width * (0.15 + 0.85 * f)
                r.alpha = s.alpha * (s.glow ? f * f : 0.3 + 0.7 * f)
                r.setNeedsDisplay()
            }
        }

        /// Web Mercator world units (the whole world is 1) per screen point at the centre of
        /// the view, and the latitude there.
        static func worldPerPoint(_ map: MKMapView) -> (Double, Double)? {
            guard map.bounds.width > 0 else { return nil }
            let c = CGPoint(x: map.bounds.midX, y: map.bounds.midY)
            let a = map.convert(c, toCoordinateFrom: map), b = map.convert(CGPoint(x: c.x + 40, y: c.y), toCoordinateFrom: map)
            guard CLLocationCoordinate2DIsValid(a), CLLocationCoordinate2DIsValid(b) else { return nil }
            let pa = PhotoClusters.mercator(latitude: a.latitude, longitude: a.longitude)
            let pb = PhotoClusters.mercator(latitude: b.latitude, longitude: b.longitude)
            var dx = abs(pa.0 - pb.0); if dx > 0.5 { dx = 1 - dx }
            let d = (dx * dx + (pa.1 - pb.1) * (pa.1 - pb.1)).squareRoot() / 40
            return d > 0 ? (d, a.latitude) : nil
        }

        func mapViewDidChangeVisibleRegion(_ mapView: MKMapView) { refresh(mapView) }
        func mapView(_ mapView: MKMapView, regionDidChangeAnimated animated: Bool) { refresh(mapView) }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is PlaceAnnotation {
                return mapView.dequeueReusableAnnotationView(withIdentifier: PlacePinView.reuse, for: annotation)
            }
            guard annotation is StackAnnotation else { return nil }
            return mapView.dequeueReusableAnnotationView(withIdentifier: PolaroidView.reuse, for: annotation)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline, let s = styles[ObjectIdentifier(overlay)] else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let r = MKGradientPolylineRenderer(polyline: line)
            r.setColors([s.colors.0, s.colors.1], locations: [0, 1])
            let f = CGFloat(fadeStep >= 0 ? fadeStep : 20) / 20
            r.lineWidth = s.width * (0.15 + 0.85 * f)
            r.alpha = s.alpha * (s.glow ? f * f : 0.3 + 0.7 * f)
            r.lineCap = .round
            r.lineJoin = .round
            renderers[ObjectIdentifier(overlay)] = r
            return r
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let annotation = view.annotation else { return }
            mapView.deselectAnnotation(annotation, animated: false)
            if let tag = annotation as? PlaceAnnotation {
                if tag.pins.count == 1 { onPlace(tag.pins[0].id); return }
                // Several places under one tag: zoom in until they part.
                var rect = MKMapRect.null
                for p in tag.pins {
                    let m = MKMapPoint(CLLocationCoordinate2D(latitude: p.coordinate.latitude, longitude: p.coordinate.longitude))
                    rect = rect.union(MKMapRect(x: m.x, y: m.y, width: 1, height: 1))
                }
                let pad = max(rect.width, rect.height) * 0.3 + 2_000
                mapView.setVisibleMapRect(rect.insetBy(dx: -pad, dy: -pad), edgePadding: UIEdgeInsets(top: 160, left: 50, bottom: 160, right: 50), animated: true)
                return
            }
            guard let stack = annotation as? StackAnnotation else { return }
            let ids = stack.groups.flatMap(\.ids)
            guard !ids.isEmpty else { return }
            let c = annotation.coordinate
            onSelect(ids, Coordinate(c.latitude, c.longitude))
        }
    }
}

/// A stack of photo pins: sits where its biggest pin's photos were taken.
final class StackAnnotation: NSObject, MKAnnotation {
    let groups: [PhotoGroup]
    let coordinate: CLLocationCoordinate2D
    init(seed: PhotoGroup, groups: [PhotoGroup]) {
        self.groups = groups
        coordinate = CLLocationCoordinate2D(latitude: seed.coordinate.latitude, longitude: seed.coordinate.longitude)
    }
}

/// A trip tag: one place, or several close together (the one with the most photos first).
final class PlaceAnnotation: NSObject, MKAnnotation {
    let pins: [PlacePin]
    let coordinate: CLLocationCoordinate2D
    init(_ pins: [PlacePin]) {
        self.pins = pins
        coordinate = CLLocationCoordinate2D(latitude: pins[0].coordinate.latitude, longitude: pins[0].coordinate.longitude)
    }
}

/// A photo pin: a little polaroid (like the ones in the videos) with a count badge.
final class PolaroidView: MKAnnotationView {
    static let reuse = "polaroid"
    private let card = UIView()
    private let imageView = UIImageView()
    private let badge = UILabel()
    private var shownID: String?

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        frame = CGRect(x: 0, y: 0, width: 58, height: 68)
        centerOffset = CGPoint(x: 0, y: -30)
        // Stacks are already spaced apart, so MapKit has nothing to hide or re-sort.
        displayPriority = .required
        card.frame = bounds
        card.backgroundColor = UIColor(white: 0.98, alpha: 1)
        card.layer.cornerRadius = 3
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.45
        card.layer.shadowRadius = 5
        card.layer.shadowOffset = CGSize(width: 0, height: 3)
        // A shadow with a path is drawn once, not worked out from the pixels every frame.
        card.layer.shadowPath = UIBezierPath(roundedRect: card.bounds, cornerRadius: 3).cgPath
        imageView.frame = CGRect(x: 4, y: 4, width: 50, height: 50)
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.backgroundColor = Theme.plumRaised
        card.addSubview(imageView)
        addSubview(card)
        badge.font = .systemFont(ofSize: 11, weight: .heavy).rounded
        badge.textColor = Theme.ink
        badge.backgroundColor = Theme.lime
        badge.textAlignment = .center
        badge.layer.cornerRadius = 9
        badge.layer.masksToBounds = true
        badge.layer.borderColor = Theme.ink.withAlphaComponent(0.25).cgColor
        badge.layer.borderWidth = 1
        addSubview(badge)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var annotation: MKAnnotation? {
        didSet { configure() }
    }

    override func prepareForDisplay() {
        super.prepareForDisplay()
        configure()
        alpha = 0
        UIView.animate(withDuration: 0.18) { self.alpha = 1 }
    }

    private func configure() {
        guard let stack = annotation as? StackAnnotation else { return }
        let groups = stack.groups
        guard let top = groups.max(by: { ($0.ids.count, $0.newest) < ($1.ids.count, $1.newest) }) else { return }
        let count = groups.reduce(0) { $0 + $1.ids.count }
        badge.isHidden = count < 2
        badge.text = Self.format(count)
        let w = max(18, badge.intrinsicContentSize.width + 10)
        badge.frame = CGRect(x: bounds.width - w + 7, y: -7, width: w, height: 18)
        // A slight, steady tilt per photo: playful, never jittery.
        let tilt = Double(Self.stableHash(top.cover) % 9) - 4
        card.transform = CGAffineTransform(rotationAngle: tilt * .pi / 180)
        zPriority = MKAnnotationViewZPriority(rawValue: Float(min(count, 900)))
        accessibilityLabel = "\(count) photo\(count == 1 ? "" : "s")"
        isAccessibilityElement = true
        guard shownID != top.cover else { return }
        shownID = top.cover
        imageView.image = nil
        let id = top.cover
        Task { @MainActor [weak self] in
            // The thumbnail already on the phone: a pin never waits for iCloud.
            let img = await PhotoLoader.shared.image(id: id, size: CGSize(width: 150, height: 150), network: false)
            guard let self, self.shownID == id else { return }
            UIView.transition(with: self.imageView, duration: 0.2, options: .transitionCrossDissolve) { self.imageView.image = img }
        }
    }

    static func format(_ n: Int) -> String {
        n < 1000 ? "\(n)" : n < 10_000 ? String(format: "%.1fk", Double(n) / 1000) : "\(n / 1000)k"
    }

    static func stableHash(_ s: String) -> Int {
        s.unicodeScalars.reduce(5381) { ($0 &* 33 &+ Int($1.value)) & 0x7FFF_FFFF }
    }
}

/// A place you travelled to: its flag and name in a little tag under its photos.
final class PlacePinView: MKAnnotationView {
    static let reuse = "place"
    private let label = UILabel()
    private let dot = UIView()

    override init(annotation: MKAnnotation?, reuseIdentifier: String?) {
        super.init(annotation: annotation, reuseIdentifier: reuseIdentifier)
        // Always shown: tags that would overlap are merged before they get here.
        displayPriority = .required
        zPriority = .max
        backgroundColor = UIColor(white: 0.07, alpha: 0.86)
        layer.borderColor = Theme.lime.cgColor
        layer.borderWidth = 1.5
        label.font = .systemFont(ofSize: 12, weight: .bold).rounded
        label.textColor = .white
        label.textAlignment = .center
        addSubview(label)
        dot.backgroundColor = Theme.lime
        dot.layer.cornerRadius = 3.5
        dot.layer.borderColor = Theme.ink.cgColor
        dot.layer.borderWidth = 1
        addSubview(dot)
    }

    required init?(coder: NSCoder) { fatalError() }

    override var annotation: MKAnnotation? {
        didSet { configure() }
    }

    private func configure() {
        guard let pins = (annotation as? PlaceAnnotation)?.pins, let pin = pins.first else { return }
        label.text = "\(pin.flag) \(pin.title)" + (pins.count > 1 ? "  +\(pins.count - 1)" : "")
        let size = label.intrinsicContentSize
        let w = min(size.width + 18, 170), h: CGFloat = 26
        frame.size = CGSize(width: w, height: h)
        layer.cornerRadius = h / 2
        label.frame = CGRect(x: 9, y: 0, width: w - 18, height: h)
        dot.frame = CGRect(x: w / 2 - 3.5, y: -10, width: 7, height: 7)
        // Below the point: the photos stand above it.
        centerOffset = CGPoint(x: 0, y: h / 2 + 8)
        accessibilityLabel = pins.count == 1 ? "\(pin.title), \(pin.photos) photos. Opens the place."
            : "\(pin.title) and \(pins.count - 1) more place\(pins.count == 2 ? "" : "s"). Zooms in."
        accessibilityTraits = .button
        isAccessibilityElement = true
    }
}

// MARK: - Flight arcs

/// Flights drawn as arcs rising off the map, like the videos' globe. MapKit only draws on
/// the ground, so this layer sits over the map and redraws on every frame the camera moves:
/// on the globe from a model of the map's 3D camera (`GlobeCamera`, scaled by where the map
/// itself puts a point), on the flat map lifted up the screen.
final class FlightArcsView: UIView {
    private struct Arc {
        var points: [SIMD3<Double>]
        var colors: [UIColor]          // one per segment
        var core: CGFloat
        var glow: CAShapeLayer
        var segments: [CAShapeLayer]
    }
    private var arcs: [Arc] = []
    private let glows = CALayer(), cores = CALayer()
    private static let segments = 4

    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        layer.addSublayer(glows)
        layer.addSublayer(cores)
    }

    required init?(coder: NSCoder) { fatalError() }

    func set(_ lines: [MapLine]) {
        glows.sublayers?.forEach { $0.removeFromSuperlayer() }
        cores.sublayers?.forEach { $0.removeFromSuperlayer() }
        arcs = lines.compactMap { line in
            guard let f = line.flight else { return nil }
            let points = FlightArc.points(from: f.from, to: f.to, bow: f.bow, lift: 2.2)
            guard !points.isEmpty else { return nil }
            let glow = CAShapeLayer()
            glow.fillColor = nil
            glow.lineCap = .round; glow.lineJoin = .round
            glow.strokeColor = Self.mix(line.colors.0, line.colors.1, 0.5).withAlphaComponent(0.32).cgColor
            glows.addSublayer(glow)
            var colors: [UIColor] = [], segs: [CAShapeLayer] = []
            for i in 0..<Self.segments {
                let c = Self.mix(line.colors.0, line.colors.1, (CGFloat(i) + 0.5) / CGFloat(Self.segments))
                let s = CAShapeLayer()
                s.fillColor = nil
                s.lineCap = .round; s.lineJoin = .round
                s.strokeColor = c.cgColor
                cores.addSublayer(s)
                colors.append(c); segs.append(s)
            }
            return Arc(points: points, colors: colors, core: 2.4 + CGFloat(line.level) * 0.45, glow: glow, segments: segs)
        }
    }

    func update(map: MKMapView, globe: Bool, fade: Double) {
        // MapKit adds its own views as it loads: stay on top of them.
        if superview?.subviews.last !== self { superview?.bringSubviewToFront(self) }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        defer { CATransaction.commit() }
        let visible = !arcs.isEmpty && fade > 0.02
        glows.isHidden = !visible; cores.isHidden = !visible
        guard visible else { return }
        let project = globe ? globeProjection(map) : flatProjection(map)
        let f = CGFloat(fade)
        for arc in arcs {
            let screen = project(arc.points)
            let per = (arc.points.count - 1) / Self.segments
            let whole = Self.path(screen, 0, screen.count - 1)
            arc.glow.path = whole
            arc.glow.lineWidth = (arc.core * 2.8 + 2) * (0.2 + 0.8 * f)
            arc.glow.opacity = Float(f * f)
            for (i, s) in arc.segments.enumerated() {
                let last = i == Self.segments - 1 ? screen.count - 1 : (i + 1) * per
                s.path = Self.path(screen, i * per, last)
                s.lineWidth = arc.core * (0.15 + 0.85 * f)
                s.opacity = Float(0.3 + 0.7 * f)
            }
        }
    }

    /// The globe: points in space through a model of the map's camera. nil where the Earth
    /// hides the arc or it is behind the camera.
    private func globeProjection(_ map: MKMapView) -> ([SIMD3<Double>]) -> [CGPoint?] {
        let cam = map.camera
        let g = GlobeCamera(latitude: cam.centerCoordinate.latitude, longitude: cam.centerCoordinate.longitude,
                            distance: cam.centerCoordinateDistance, pitch: Double(cam.pitch), heading: cam.heading)
        let centre = map.convert(cam.centerCoordinate, toPointTo: self)
        let s = g.sample()
        let sp = map.convert(CLLocationCoordinate2D(latitude: s.latitude, longitude: s.longitude), toPointTo: self)
        guard let k = g.scale(sample: s, at: SIMD2(Double(sp.x - centre.x), Double(centre.y - sp.y))), k.isFinite, k > 0 else {
            return { $0.map { _ in nil } }
        }
        return { points in
            points.map { p in
                guard !g.isHidden(p), let q = g.project(p) else { return nil }
                return CGPoint(x: centre.x + CGFloat(k * q.x), y: centre.y - CGFloat(k * q.y))
            }
        }
    }

    /// The flat map: each point's spot on the ground, lifted up the screen by its height
    /// (scaled to how long the flight looks on screen).
    private func flatProjection(_ map: MKMapView) -> ([SIMD3<Double>]) -> [CGPoint?] {
        let jump = max(bounds.width, bounds.height) * 1.5
        return { points in
            let ground = points.map { p -> CGPoint in
                let c = GlobeCamera.coordinate(p)
                return map.convert(CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude), toPointTo: self)
            }
            guard let a = ground.first, let b = ground.last else { return [] }
            let chord = hypot(b.x - a.x, b.y - a.y)
            let heights = points.map { simd_length($0) - GlobeCamera.earthRadius }
            let top = max(heights.max() ?? 1, 1)
            let lift = min(chord * 0.28, 320)
            var out: [CGPoint?] = []
            for (i, g) in ground.enumerated() {
                // Across the date line the flat map puts the next point a world away.
                if i > 0, let prev = ground[safe: i - 1], abs(g.x - prev.x) > jump { out.append(nil) }
                out.append(CGPoint(x: g.x, y: g.y - lift * CGFloat(heights[i] / top)))
            }
            return out
        }
    }

    private static func path(_ points: [CGPoint?], _ from: Int, _ to: Int) -> CGPath {
        let p = CGMutablePath()
        var drawing = false
        guard from <= to, to < points.count else { return p }
        for i in from...to {
            guard let pt = points[i] else { drawing = false; continue }
            if drawing { p.addLine(to: pt) } else { p.move(to: pt); drawing = true }
        }
        return p
    }

    private static func mix(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        var (r1, g1, b1, a1): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        var (r2, g2, b2, a2): (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0)
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: a1 + (a2 - a1) * t)
    }
}

private extension Array {
    subscript(safe i: Int) -> Element? { indices.contains(i) ? self[i] : nil }
}

private extension UIFont {
    var rounded: UIFont {
        guard let d = fontDescriptor.withDesign(.rounded) else { return self }
        return UIFont(descriptor: d, size: pointSize)
    }
}
