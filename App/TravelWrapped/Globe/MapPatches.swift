import MapKit
import SceneKit
import UIKit
import simd
import CryptoKit
import TripCore

/// Sharp close-ups for short legs. An 8K globe texture is mush when the camera is down at
/// road-trip height, so before playback we fetch an Apple Maps snapshot of each short
/// route's area and drape it over the globe as a curved patch:
///  • exact Web Mercator mapping per vertex, so roads line up with the route line;
///  • square, feathered edges (never a circle) and a fade that only reaches full strength
///    once the patch fills the frame, so you never see where the detail starts;
///  • the snapshot's margin (where the Maps logo sits) is cropped off.
/// Fetched images are kept in memory and in Caches, so preview and export use the same pixels.
enum MapPatches {
    struct Tile: Hashable, Sendable {
        let rect: MKMapRect          // includes the cropped margin
        let size: Int
        let feather: SIMD4<Float>    // left, right, top, bottom (1 = feather that edge)
        let group: Int
        static func == (a: Tile, b: Tile) -> Bool { a.key == b.key }
        func hash(into h: inout Hasher) { h.combine(key) }
        var key: String {
            String(format: "%.0f_%.0f_%.0f_%.0f_%d", rect.minX, rect.minY, rect.width, rect.height, size)
        }
    }

    struct Image: @unchecked Sendable {
        let tile: Tile
        let image: UIImage
        let groupCenter: simd_float3
        let groupRadius: Float
    }

    /// Share of each snapshot edge cropped off (hides the logo and legal text).
    static let pad: Double = 0.06

    /// Tiles covering every short ground leg of the story.
    static func tiles(for story: Story) -> [(Tile, simd_float3, Float)] {
        var groups: [MKMapRect] = []
        for leg in story.legs where leg.transport != .flight && CameraTrack.baseHeight(leg) < 0.16 {
            var coords = leg.route ?? []
            coords += [leg.from, leg.to]
            var rect = MKMapRect.null
            for c in coords {
                let p = MKMapPoint(CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude))
                rect = rect.union(MKMapRect(x: p.x, y: p.y, width: 0, height: 0))
            }
            // Square, with room around the route, and comfortably bigger than what the
            // camera sees at this leg's height (so its edges never show).
            let ppm = MKMapPointsPerMeterAtLatitude((leg.from.latitude + leg.to.latitude) / 2)
            let viewKm = Double(MapPatches.visibleExtent(height: CameraTrack.baseHeight(leg))) * 6371
            let sideKm = max(viewKm * 1.6, 60)
            let side = max(max(rect.width, rect.height) * 1.3, sideKm * 1000 * ppm)
            var square = MKMapRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
            // Merge with a group it mostly overlaps (there-and-back drives, nearby hops).
            if let i = groups.firstIndex(where: { g in
                let inter = g.intersection(square)
                return !inter.isNull && inter.width * inter.height > 0.5 * min(g.width * g.height, square.width * square.height)
            }) {
                let u = groups[i].union(square)
                let s = max(u.width, u.height)
                square = MKMapRect(x: u.midX - s / 2, y: u.midY - s / 2, width: s, height: s)
                groups.remove(at: i)
            }
            groups.append(square)
        }
        var out: [(Tile, simd_float3, Float)] = []
        for (g, rect) in groups.prefix(4).enumerated() {
            let ppm = MKMapPointsPerMeterAtLatitude(MKMapPoint(x: rect.midX, y: rect.midY).coordinate.latitude)
            let km = rect.width / ppm / 1000
            let n = km <= 300 ? 1 : 2
            let center = GlobeKit.vector(coordinate(MKMapPoint(x: rect.midX, y: rect.midY)))
            // Half the side, in globe units (for the fade).
            let radius = Float(km / 2 / 6371)
            for i in 0..<n {
                for j in 0..<n {
                    let w = rect.width / Double(n), h = rect.height / Double(n)
                    // The visible cell, grown by the margin we'll crop away again.
                    let cell = MKMapRect(x: rect.minX + Double(i) * w, y: rect.minY + Double(j) * h, width: w, height: h)
                    let m = w * pad / (1 - 2 * pad)
                    let snap = cell.insetBy(dx: -m, dy: -m)
                    let feather = SIMD4<Float>(i == 0 ? 1 : 0, i == n - 1 ? 1 : 0, j == 0 ? 1 : 0, j == n - 1 ? 1 : 0)
                    out.append((Tile(rect: snap, size: n == 1 ? 2048 : 1536, feather: feather, group: g), center, radius))
                }
            }
        }
        return out
    }

    /// Roughly how much ground (globe units, along the frame's height) the video camera
    /// sees from a given base height, counting the tilt that stretches the far side.
    static func visibleExtent(height h: Float) -> Float {
        let beta = 0.18 + 0.44 * (1 - smoothstep(0.08, 1.0, h))
        let d = h / cos(beta)
        return 2 * tan(Float(20 * Double.pi / 180)) * d * 1.3
    }

    static func coordinate(_ p: MKMapPoint) -> Coordinate {
        let c = p.coordinate
        return Coordinate(c.latitude, c.longitude)
    }

    private static let memory = NSCache<NSString, UIImage>()

    /// Fetches (or loads from cache) every tile for the story. Tiles that fail are skipped:
    /// the video still works, just softer up close.
    static func fetch(for story: Story, style: GlobeStyle, timeout: Double = 20) async -> [Image] {
        let tiles = tiles(for: story)
        guard !tiles.isEmpty else { return [] }
        var out: [Image] = []
        let deadline = Date().addingTimeInterval(timeout)
        for (tile, center, radius) in tiles {
            guard Date() < deadline else { break }
            if let img = await image(for: tile, style: style) {
                out.append(Image(tile: tile, image: img, groupCenter: center, groupRadius: radius))
            }
        }
        return out
    }

    private static func cacheURL(_ key: String) -> URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("mappatches")
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let hash = SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(hash + ".jpg")
    }

    private enum Family: String { case imagery, light, dark }

    private static func family(_ style: GlobeStyle) -> Family {
        switch style {
        case .satellite, .relief: return .imagery
        case .pastel: return .light
        case .night, .plum, .dots: return .dark
        }
    }

    static func image(for tile: Tile, style: GlobeStyle) async -> UIImage? {
        let fam = family(style)
        let key = "\(fam.rawValue)_\(tile.key)"
        if let img = memory.object(forKey: key as NSString) { return img }
        let url = cacheURL(key)
        if let data = try? Data(contentsOf: url), let img = UIImage(data: data) {
            memory.setObject(img, forKey: key as NSString)
            return img
        }
        let options = MKMapSnapshotter.Options()
        options.mapRect = tile.rect
        options.size = CGSize(width: tile.size, height: tile.size)
        options.scale = 1
        options.pointOfInterestFilter = .excludingAll
        switch fam {
        case .imagery:
            options.preferredConfiguration = MKImageryMapConfiguration(elevationStyle: .flat)
        case .light:
            options.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            options.traitCollection = UITraitCollection(userInterfaceStyle: .light)
        case .dark:
            options.preferredConfiguration = MKStandardMapConfiguration(elevationStyle: .flat, emphasisStyle: .muted)
            options.traitCollection = UITraitCollection(userInterfaceStyle: .dark)
        }
        let snapshotter = MKMapSnapshotter(options: options)
        let img: UIImage? = await withCheckedContinuation { cont in
            snapshotter.start(with: .global(qos: .userInitiated)) { snap, _ in cont.resume(returning: snap?.image) }
        }
        guard let img else { return nil }
        memory.setObject(img, forKey: key as NSString)
        if let data = img.jpegData(compressionQuality: 0.86) { try? data.write(to: url, options: .atomic) }
        return img
    }
}

/// One draped tile in a scene.
final class MapPatch {
    let id: String
    let node: SCNNode
    private let material: SCNMaterial
    private let center: simd_float3
    private let radius: Float

    init(_ img: MapPatches.Image, emissive: Bool) {
        id = img.tile.key
        center = img.groupCenter
        radius = img.groupRadius
        let pad = Float(MapPatches.pad)
        let n = 48
        var verts: [SCNVector3] = [], normals: [SCNVector3] = [], uvs: [CGPoint] = []
        var idx: [UInt32] = []
        let r = img.tile.rect
        for j in 0...n {
            for i in 0...n {
                let u = Double(pad) + (1 - 2 * Double(pad)) * Double(i) / Double(n)
                let v = Double(pad) + (1 - 2 * Double(pad)) * Double(j) / Double(n)
                let mp = MKMapPoint(x: r.minX + u * r.width, y: r.minY + v * r.height)
                let p = GlobeKit.vector(MapPatches.coordinate(mp))
                verts.append(SCNVector3(p * 1.00003))
                normals.append(SCNVector3(p))
                uvs.append(CGPoint(x: u, y: v))
            }
        }
        for j in 0..<n {
            for i in 0..<n {
                let a = UInt32(j * (n + 1) + i), b = a + 1, c = a + UInt32(n + 1), d = c + 1
                idx += [a, c, b, b, c, d]
            }
        }
        let geo = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: normals),
                                        SCNGeometrySource(textureCoordinates: uvs)],
                              elements: [SCNGeometryElement(indices: idx, primitiveType: .triangles)])
        let m = SCNMaterial()
        m.diffuse.contents = img.image
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        m.diffuse.wrapS = .clamp; m.diffuse.wrapT = .clamp
        m.lightingModel = emissive ? .constant : .lambert
        m.writesToDepthBuffer = false
        m.shaderModifiers = [.fragment: Self.featherModifier]
        m.setValue(NSNumber(value: pad), forKey: "pad")
        m.setValue(NSNumber(value: 0), forKey: "patchOpacity")
        let f = img.tile.feather
        m.setValue(NSValue(scnVector4: SCNVector4(f.x, f.y, f.z, f.w)), forKey: "feather")
        geo.firstMaterial = m
        material = m
        node = SCNNode(geometry: geo)
        node.renderingOrder = 2
        node.isHidden = true
    }

    /// Fully there only once the patch is bigger than the view; gone well before its edges
    /// could show. Measured from the camera to the patch, so it also works off-centre.
    /// (`radius` is half the patch's side.)
    func apply(cameraPosition: simd_float3) {
        let d = simd_distance(cameraPosition, center)
        let opacity = 1 - smoothstep(radius * 1.5, radius * 2.6, d)
        node.isHidden = opacity < 0.005
        material.setValue(NSNumber(value: opacity), forKey: "patchOpacity")
    }

    private static let featherModifier = """
    #pragma arguments
    float patchOpacity;
    float pad;
    float4 feather;
    #pragma transparent
    #pragma body
    float2 uv = (_surface.diffuseTexcoord - float2(pad)) / (1.0 - 2.0 * pad);
    float f = 0.16;
    float a = mix(1.0, smoothstep(0.0, f, uv.x), feather.x)
            * mix(1.0, smoothstep(0.0, f, 1.0 - uv.x), feather.y)
            * mix(1.0, smoothstep(0.0, f, uv.y), feather.z)
            * mix(1.0, smoothstep(0.0, f, 1.0 - uv.y), feather.w);
    _output.color *= a * patchOpacity;
    """
}
