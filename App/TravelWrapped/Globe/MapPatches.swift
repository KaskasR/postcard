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
        let visible: MKMapRect       // what's draped on the globe
        let size: Int
        static func == (a: Tile, b: Tile) -> Bool { a.key == b.key }
        func hash(into h: inout Hasher) { h.combine(key) }
        var key: String {
            String(format: "%.0f_%.0f_%.0f_%.0f_%d", rect.minX, rect.minY, rect.width, rect.height, size)
        }
    }

    struct Image: @unchecked Sendable {
        let tile: Tile
        let image: UIImage
    }

    /// Share of each snapshot edge cropped off (hides the logo and legal text).
    static let pad: Double = 0.06
    /// Share of each side that fades out (must match `MapPatch.featherModifier`).
    static let feather: Double = 0.16
    /// At most this many close-ups per video (each is a 2048 px texture).
    static let maxGroups = 6

    /// One close-up per area of short ground legs. Each is sized from what the video camera
    /// actually sees while it's down low over that leg (every frame's footprint, including
    /// the tilt and the 9:16 frame), so the frame always sits inside the tile's solid core.
    static func tiles(for story: Story) -> [Tile] {
        let director = ReelDirector(story: story)
        var groups: [(rect: MKMapRect, weight: Double)] = []
        let step = 1.0 / 15
        for leg in story.legs where leg.transport != .flight && CameraTrack.baseHeight(leg) < 0.16 {
            let window = stride(from: leg.start - 0.4, through: leg.end + 0.4, by: step).map { t in
                (t, director.track.pose(at: t))
            }
            let heights = window.map { simd_length($0.1.position) - 1 }
            guard let hMin = heights.min() else { continue }
            // The low part of the leg: where the globe texture alone would look soft.
            let hMax = max(hMin * 1.9, hMin + 0.005)
            var rect = MKMapRect.null
            var low = 0.0
            for (k, (_, pose)) in window.enumerated() where heights[k] <= hMax {
                guard let fp = footprint(pose) else { continue }
                for p in fp { rect = rect.union(MKMapRect(x: p.x, y: p.y, width: 0, height: 0)) }
                low += step
            }
            for c in (leg.route ?? []) + [leg.from, leg.to] {
                let p = MKMapPoint(CLLocationCoordinate2D(latitude: c.latitude, longitude: c.longitude))
                rect = rect.union(MKMapRect(x: p.x, y: p.y, width: 0, height: 0))
            }
            guard !rect.isNull, rect.width < MKMapSize.world.width / 4 else { continue }
            // Square, with the frame inside the solid (unfeathered) middle.
            let ppm = MKMapPointsPerMeterAtLatitude(MKMapPoint(x: rect.midX, y: rect.midY).coordinate.latitude)
            let side = max(max(rect.width, rect.height) / (1 - 2 * feather) * 1.05, 60_000 * ppm)
            var square = MKMapRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side)
            var weight = low
            // Merge with a group it mostly overlaps (there-and-back drives, nearby hops).
            if let i = groups.firstIndex(where: { g in
                let inter = g.rect.intersection(square)
                return !inter.isNull && inter.width * inter.height > 0.5 * min(g.rect.width * g.rect.height, square.width * square.height)
            }) {
                let u = groups[i].rect.union(square)
                let s = max(u.width, u.height)
                square = MKMapRect(x: u.midX - s / 2, y: u.midY - s / 2, width: s, height: s)
                weight += groups[i].weight
                groups.remove(at: i)
            }
            groups.append((square, weight))
        }
        // Keep the close-ups the video spends longest on.
        return groups.sorted { $0.weight > $1.weight }.prefix(maxGroups).map { g in
            let m = g.rect.width * pad / (1 - 2 * pad)
            return Tile(rect: g.rect.insetBy(dx: -m, dy: -m), visible: g.rect, size: 2048)
        }
    }

    /// Where the 9:16 video frame's corners, edge midpoints and centre land on the globe
    /// (nil if any of them misses it, i.e. the frame shows sky).
    static func footprint(_ pose: CameraTrack.Pose) -> [MKMapPoint]? {
        let o = pose.position
        let f = simd_normalize(pose.target - o)
        let r = simd_normalize(simd_cross(f, pose.up))
        let u = simd_cross(r, f)
        let tanV = tan(ReelDirector.fieldOfView * .pi / 360), tanH = tanV * ReelDirector.aspect
        var out: [MKMapPoint] = []
        out.reserveCapacity(9)
        let c = simd_dot(o, o) - 1
        for sy: Float in [-1, 0, 1] {
            for sx: Float in [-1, 0, 1] {
                let d = simd_normalize(f + r * (sx * tanH) + u * (sy * tanV))
                let b = simd_dot(o, d)
                let disc = b * b - c
                guard disc >= 0 else { return nil }
                let t = -b - disc.squareRoot()
                guard t > 0 else { return nil }
                let g = GlobeKit.coordinate(o + d * t)
                out.append(MKMapPoint(CLLocationCoordinate2D(latitude: g.latitude, longitude: g.longitude)))
            }
        }
        return out
    }

    static func coordinate(_ p: MKMapPoint) -> Coordinate {
        let c = p.coordinate
        return Coordinate(c.latitude, c.longitude)
    }

    private static let memory = NSCache<NSString, UIImage>()

    /// Fetches (or loads from cache) every close-up for the story, all at once. Close-ups
    /// that fail are skipped: the video still works, just softer up close.
    static func fetch(for story: Story, style: GlobeStyle, timeout: Double = 30) async -> [Image] {
        let tiles = tiles(for: story)
        guard !tiles.isEmpty else { return [] }
        return await withTaskGroup(of: (Int, Image?).self) { group in
            for (i, tile) in tiles.enumerated() {
                group.addTask {
                    let img = await withTimeout(timeout) { await image(for: tile, style: style) }
                    return (i, img.map { Image(tile: tile, image: $0) })
                }
            }
            var out: [(Int, Image)] = []
            for await (i, img) in group { if let img { out.append((i, img)) } }
            return out.sorted { $0.0 < $1.0 }.map(\.1)
        }
    }

    private static func withTimeout(_ seconds: Double, _ work: @escaping @Sendable () async -> UIImage?) async -> UIImage? {
        await withTaskGroup(of: UIImage?.self) { group in
            group.addTask { await work() }
            group.addTask { try? await Task.sleep(for: .seconds(seconds)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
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

/// One draped close-up in a scene.
final class MapPatch {
    let id: String
    let node: SCNNode
    private let material: SCNMaterial
    private let visible: MKMapRect

    init(_ img: MapPatches.Image, emissive: Bool) {
        id = img.tile.key
        visible = img.tile.visible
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
        m.setValue(NSNumber(value: Float(0)), forKey: "patchOpacity")
        m.setValue(NSNumber(value: Float(MapPatches.feather)), forKey: "featherWidth")
        geo.firstMaterial = m
        material = m
        node = SCNNode(geometry: geo)
        node.renderingOrder = 2
        node.isHidden = true
    }

    /// How far inside the close-up the whole frame is (0 = a frame edge sits on the
    /// close-up's edge, 0.5 = impossible); negative if part of the frame is outside it.
    func coverage(_ footprint: [MKMapPoint]?) -> Double {
        guard let footprint else { return -1 }
        var m = 1.0
        for p in footprint {
            let u = (p.x - visible.minX) / visible.width, v = (p.y - visible.minY) / visible.height
            m = min(m, u, 1 - u, v, 1 - v)
        }
        return m
    }

    /// Shown only while the entire frame is inside the close-up: fades in as the camera
    /// comes down and the frame shrinks into it, fully there once every frame edge is inside
    /// the solid middle. So you never see a close-up end partway across the screen.
    func apply(footprint: [MKMapPoint]?) {
        let m = coverage(footprint)
        let lo = 0.0, hi = MapPatches.feather + 0.01
        let x = min(max((m - lo) / (hi - lo), 0), 1)
        let opacity = Float(x * x * (3 - 2 * x))
        node.isHidden = opacity < 0.005
        material.setValue(NSNumber(value: opacity), forKey: "patchOpacity")
    }

    private static let featherModifier = """
    #pragma arguments
    float patchOpacity;
    float pad;
    float featherWidth;
    #pragma transparent
    #pragma body
    float2 uv = (_surface.diffuseTexcoord - float2(pad)) / (1.0 - 2.0 * pad);
    float f = featherWidth;
    float a = smoothstep(0.0, f, uv.x) * smoothstep(0.0, f, 1.0 - uv.x)
            * smoothstep(0.0, f, uv.y) * smoothstep(0.0, f, 1.0 - uv.y);
    _output.color *= a * patchOpacity;
    """
}
