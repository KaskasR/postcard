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
                return MapLine(coordinates: arc(leg.from, leg.to, bow: bow), geodesic: true, colors: colors, level: level)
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
    let look: MapLook
    let start: Coordinate?
    let controller: PhotoMapController
    var onSelect: ([String], Coordinate) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> MKMapView {
        let map = MKMapView()
        map.delegate = context.coordinator
        map.register(PolaroidView.self, forAnnotationViewWithReuseIdentifier: PolaroidView.reuse)
        map.register(PolaroidView.self, forAnnotationViewWithReuseIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier)
        map.showsCompass = false
        map.pointOfInterestFilter = .excludingAll
        map.cameraZoomRange = MKMapView.CameraZoomRange(maxCenterCoordinateDistance: 40_000_000)
        // Keep Apple's logo and Legal link clear of the header and the tab bar.
        map.layoutMargins = UIEdgeInsets(top: 110, left: 10, bottom: 104, right: 10)
        controller.mapView = map
        context.coordinator.onSelect = onSelect
        apply(look, to: map, coordinator: context.coordinator)
        let c = start ?? Coordinate(30, 0)
        map.camera = MKMapCamera(lookingAtCenter: CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude),
                                 fromDistance: look.isGlobe ? 16_000_000 : 9_000_000, pitch: 0, heading: 0)
        update(map, context: context)
        // MapKit draws no pins until the camera first moves: nudge it once it's on screen.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            let cam = map.camera.copy() as! MKMapCamera
            cam.centerCoordinateDistance *= 0.9
            map.setCamera(cam, animated: true)
        }
        return map
    }

    func updateUIView(_ map: MKMapView, context: Context) {
        context.coordinator.onSelect = onSelect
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
            map.removeAnnotations(map.annotations)
            map.addAnnotations(groups.map(PhotoAnnotation.init))
        }
        if co.linesKey != linesKey {
            co.linesKey = linesKey
            map.removeOverlays(map.overlays)
            co.styles = [:]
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
                co.styles[ObjectIdentifier(glow)] = .init(colors: line.colors, width: k * (5.5 + CGFloat(line.level) * 1.2), alpha: 0.2 + 0.06 * CGFloat(line.level))
                co.styles[ObjectIdentifier(core)] = .init(colors: line.colors, width: k * (2.2 + CGFloat(line.level) * 0.45), alpha: 1)
                glows.append(glow); cores.append(core)
            }
            map.addOverlays(glows, level: .aboveRoads)
            map.addOverlays(cores, level: .aboveRoads)
        }
    }

    @MainActor
    final class Coordinator: NSObject, MKMapViewDelegate {
        struct Style { var colors: (UIColor, UIColor); var width: CGFloat; var alpha: CGFloat }
        var styles: [ObjectIdentifier: Style] = [:]
        var groupsKey = "", linesKey = ""
        var look: MapLook?
        var onSelect: ([String], Coordinate) -> Void = { _, _ in }

        func mapView(_ mapView: MKMapView, viewFor annotation: MKAnnotation) -> MKAnnotationView? {
            if annotation is MKClusterAnnotation {
                return mapView.dequeueReusableAnnotationView(withIdentifier: MKMapViewDefaultClusterAnnotationViewReuseIdentifier, for: annotation)
            }
            guard annotation is PhotoAnnotation else { return nil }
            return mapView.dequeueReusableAnnotationView(withIdentifier: PolaroidView.reuse, for: annotation)
        }

        func mapView(_ mapView: MKMapView, rendererFor overlay: MKOverlay) -> MKOverlayRenderer {
            guard let line = overlay as? MKPolyline, let s = styles[ObjectIdentifier(overlay)] else {
                return MKOverlayRenderer(overlay: overlay)
            }
            let r = MKGradientPolylineRenderer(polyline: line)
            r.setColors([s.colors.0, s.colors.1], locations: [0, 1])
            r.lineWidth = s.width
            r.alpha = s.alpha
            r.lineCap = .round
            r.lineJoin = .round
            return r
        }

        func mapView(_ mapView: MKMapView, didSelect view: MKAnnotationView) {
            guard let annotation = view.annotation else { return }
            mapView.deselectAnnotation(annotation, animated: false)
            let members = (annotation as? MKClusterAnnotation)?.memberAnnotations.compactMap { $0 as? PhotoAnnotation }
                ?? [annotation as? PhotoAnnotation].compactMap { $0 }
            let ids = members.flatMap(\.group.ids)
            guard !ids.isEmpty else { return }
            let c = annotation.coordinate
            onSelect(ids, Coordinate(c.latitude, c.longitude))
        }
    }
}

final class PhotoAnnotation: NSObject, MKAnnotation {
    let group: PhotoGroup
    let coordinate: CLLocationCoordinate2D
    init(_ group: PhotoGroup) {
        self.group = group
        coordinate = CLLocationCoordinate2D(latitude: group.coordinate.latitude, longitude: group.coordinate.longitude)
    }
}

/// A photo pin: a little polaroid (like the ones in the videos) with a count badge.
/// The same view shows a single place's photos or a whole cluster.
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
        collisionMode = .rectangle
        card.frame = bounds
        card.backgroundColor = UIColor(white: 0.98, alpha: 1)
        card.layer.cornerRadius = 3
        card.layer.shadowColor = UIColor.black.cgColor
        card.layer.shadowOpacity = 0.45
        card.layer.shadowRadius = 5
        card.layer.shadowOffset = CGSize(width: 0, height: 3)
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
    }

    private func configure() {
        let groups: [PhotoGroup]
        if let cluster = annotation as? MKClusterAnnotation {
            clusteringIdentifier = nil
            displayPriority = .required
            groups = cluster.memberAnnotations.compactMap { ($0 as? PhotoAnnotation)?.group }
        } else if let a = annotation as? PhotoAnnotation {
            clusteringIdentifier = "photo"
            // Places with more photos win when two would overlap.
            displayPriority = MKFeatureDisplayPriority(rawValue: min(999, 500 + Float(a.group.ids.count)))
            groups = [a.group]
        } else { return }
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
            let img = await PhotoLoader.shared.image(id: id, size: CGSize(width: 150, height: 150))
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

private extension UIFont {
    var rounded: UIFont {
        guard let d = fontDescriptor.withDesign(.rounded) else { return self }
        return UIFont(descriptor: d, size: pointSize)
    }
}
