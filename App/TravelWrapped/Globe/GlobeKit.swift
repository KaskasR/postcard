import SceneKit
import UIKit
import simd
import TripCore

// MARK: - Globe styles (map textures)

/// The map wrapped on the globe. Chosen in Settings; used by the reel, the explorer and export.
enum GlobeStyle: String, CaseIterable, Identifiable {
    case satellite, relief, night, pastel, plum, dots

    var id: String { rawValue }

    var title: String {
        switch self {
        case .satellite: return "Blue Marble"
        case .relief: return "Natural Relief"
        case .night: return "City Lights"
        case .pastel: return "Pastel Atlas"
        case .plum: return "Postcard Plum"
        case .dots: return "Dot Matrix"
        }
    }

    var subtitle: String {
        switch self {
        case .satellite: return "NASA satellite imagery"
        case .relief: return "Shaded relief, soft colours"
        case .night: return "Earth at night"
        case .pastel: return "Playful countries"
        case .plum: return "Matches the app"
        case .dots: return "Minimal dots"
        }
    }

    var assetName: String { "globe-\(rawValue)" }

    static let storageKey = "globeStyle"
    static var current: GlobeStyle {
        GlobeStyle(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .satellite
    }

    /// Night lights glow on their own; everything else is lit by the sun light.
    var isEmissive: Bool { self == .night }

    var atmosphere: UIColor {
        switch self {
        case .satellite, .relief: return UIColor(red: 0.35, green: 0.6, blue: 1, alpha: 1)
        case .night: return UIColor(red: 0.45, green: 0.5, blue: 1, alpha: 1)
        case .pastel: return UIColor(hex: 0xBFE3FF)
        case .plum, .dots: return Theme.lilac
        }
    }

    func texture() -> UIImage {
        if let img = UIImage(named: assetName) { return img }
        if self == .satellite, let img = UIImage(named: "earth") { return img }
        return GlobeKit.fallbackEarthTexture()
    }
}

// MARK: - Shared scene parts

enum GlobeKit {
    static let surface: Float = 1.0
    /// Roads sit just above the ground (~600 m), low enough to line up with real roads in
    /// close-ups; the line's own thickness keeps it clear of the texture when zoomed out.
    static let roadRadius: Float = 1.0001

    /// Unit-sphere position matching SCNSphere's equirectangular texture mapping
    /// (checked against the NASA texture: arcs land on the right cities).
    static func vector(_ c: Coordinate) -> simd_float3 {
        let φ = Float(c.latitude * .pi / 180), λ = Float(c.longitude * .pi / 180)
        return simd_float3(cos(φ) * sin(λ), sin(φ), cos(φ) * cos(λ))
    }

    static func coordinate(_ v: simd_float3) -> Coordinate {
        let n = simd_normalize(v)
        return Coordinate(Double(asin(max(-1, min(1, n.y)))) * 180 / .pi, Double(atan2(n.x, n.z)) * 180 / .pi)
    }

    static func slerp(_ a: simd_float3, _ b: simd_float3, _ t: Float) -> simd_float3 {
        let d = max(-1, min(1, simd_dot(a, b)))
        let θ = acos(d)
        if θ < 1e-4 { return simd_normalize(simd_mix(a, b, simd_float3(repeating: t))) }
        return (sin((1 - t) * θ) * a + sin(t * θ) * b) / sin(θ)
    }

    /// Earth sphere + atmosphere halo, styled.
    static func makeEarth(style: GlobeStyle) -> SCNNode {
        let root = SCNNode()
        let sphere = SCNSphere(radius: CGFloat(surface))
        sphere.segmentCount = 160
        let m = SCNMaterial()
        let tex = style.texture()
        m.diffuse.contents = tex
        m.diffuse.mipFilter = .linear
        m.diffuse.maxAnisotropy = 8
        if style.isEmissive {
            m.lightingModel = .constant
        } else {
            m.lightingModel = .lambert
        }
        sphere.firstMaterial = m
        let earth = SCNNode(geometry: sphere)
        earth.name = "earth"
        root.addChildNode(earth)

        // Two soft shells read as an atmosphere rim without a custom shader.
        for (r, a) in [(1.018, 0.16), (1.045, 0.07)] {
            let s = SCNSphere(radius: r); s.segmentCount = 128
            let am = SCNMaterial()
            am.diffuse.contents = style.atmosphere
            am.emission.contents = style.atmosphere
            am.transparency = CGFloat(a)
            am.lightingModel = .constant
            am.writesToDepthBuffer = false
            am.blendMode = .add
            am.cullMode = .front     // only the rim shows around the planet
            s.firstMaterial = am
            root.addChildNode(SCNNode(geometry: s))
        }
        return root
    }

    static func addLights(to scene: SCNScene, cameraNode: SCNNode, style: GlobeStyle) {
        let ambient = SCNNode(); ambient.light = SCNLight(); ambient.light?.type = .ambient
        ambient.light?.intensity = style == .night ? 250 : 420
        scene.rootNode.addChildNode(ambient)
        // Key light rides with the camera so the face you look at is always lit.
        let key = SCNNode(); key.light = SCNLight(); key.light?.type = .directional
        key.light?.intensity = 820
        key.simdPosition = simd_float3(0.6, 0.8, 0)
        key.simdLook(at: simd_float3(0, 0, -1))
        cameraNode.addChildNode(key)
    }

    static func makeCamera() -> SCNNode {
        let camera = SCNCamera()
        camera.fieldOfView = 40
        camera.zNear = 0.005
        camera.zFar = 60
        // No HDR/bloom: it renders differently on device, simulator and offline export, and
        // costs GPU time. The glow tube around each route gives the glow instead.
        camera.wantsHDR = false
        let node = SCNNode()
        node.camera = camera
        return node
    }

    /// Deep-space backdrop: a faint plum haze and stars, as an equirectangular sky.
    static let starfield: UIImage = {
        let size = CGSize(width: 2048, height: 1024)
        let format = UIGraphicsImageRendererFormat(); format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            Theme.ink.setFill(); cg.fill(CGRect(origin: .zero, size: size))
            var rng = SplitMix(seed: 7)
            // Soft nebula blobs.
            for _ in 0..<10 {
                let c = CGPoint(x: CGFloat(rng.unit()) * size.width, y: size.height * (0.25 + 0.5 * CGFloat(rng.unit())))
                let r = CGFloat(120 + rng.unit() * 260)
                let color = (rng.unit() > 0.5 ? Theme.plumGlow : UIColor(hex: 0x3A2A5E)).withAlphaComponent(0.22)
                let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                   colors: [color.cgColor, color.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1])!
                cg.drawRadialGradient(g, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
            }
            for _ in 0..<1400 {
                let p = CGPoint(x: CGFloat(rng.unit()) * size.width, y: CGFloat(rng.unit()) * size.height)
                let b = CGFloat(0.25 + 0.75 * pow(rng.unit(), 3))
                let r = CGFloat(0.5 + 1.1 * pow(rng.unit(), 4))
                UIColor(white: 1, alpha: b).setFill()
                cg.fillEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
            }
        }
    }()

    /// Used if the texture assets are missing: deep-blue ocean with a lat/long graticule.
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

/// Tiny deterministic RNG so generated art is identical every run.
struct SplitMix {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
}

// MARK: - Paths

/// A route on (or above) the globe with arc-length parametrisation, so motion along it
/// is even no matter how unevenly its points are spaced (road polylines are uneven).
struct GlobePath {
    let points: [simd_float3]
    private let cumulative: [Float]
    var length: Float { cumulative.last ?? 0 }

    init(points: [simd_float3]) {
        precondition(points.count >= 2)
        self.points = points
        var c: [Float] = [0]
        for i in 1..<points.count { c.append(c[i - 1] + simd_distance(points[i - 1], points[i])) }
        cumulative = c
    }

    /// Great circle, lifted into an arc for flights. `bow` (a fraction of the distance)
    /// swings the arc out sideways, so repeat flights and the way back get their own trail.
    static func flight(from a: Coordinate, to b: Coordinate, km: Double, bow: Float = 0) -> GlobePath {
        let va = GlobeKit.vector(a), vb = GlobeKit.vector(b)
        let lift = Float(min(0.012 + km / 42_000, 0.19))
        var side = simd_cross(va, vb)
        side = simd_length(side) < 1e-6 ? .zero : simd_normalize(side)
        let sway = bow * simd_distance(va, vb)
        let n = 120
        return GlobePath(points: (0...n).map { i in
            let s = Float(i) / Float(n)
            let k = sin(.pi * s)
            let ground = simd_normalize(GlobeKit.slerp(va, vb, s) + side * sway * k)
            return ground * (GlobeKit.roadRadius + lift * k)
        })
    }

    /// Follows the given road/rail polyline on the surface (or a great circle if none).
    /// `offset` (globe units) shifts the line to the right of travel, like a lane, so the
    /// drive out and the drive back show as two trails; it tapers to zero at both stops.
    static func ground(from a: Coordinate, to b: Coordinate, route: [Coordinate]?, offset: Float = 0, hop: Bool = false) -> GlobePath {
        var coords = route ?? []
        var pts: [simd_float3]
        if coords.count < 2 {
            let va = GlobeKit.vector(a), vb = GlobeKit.vector(b)
            pts = (0...60).map { GlobeKit.slerp(va, vb, Float($0) / 60) * GlobeKit.roadRadius }
        } else {
            // Make sure the line starts and ends exactly at the stops.
            coords.insert(a, at: 0); coords.append(b)
            pts = Self.dedupe(coords.map { GlobeKit.vector($0) * GlobeKit.roadRadius })
        }
        guard offset != 0, pts.count >= 2 else { return GlobePath(points: pts) }
        let raw = GlobePath(points: pts)
        var shifted: [simd_float3] = []
        for (i, p) in pts.enumerated() {
            let prev = pts[max(i - 1, 0)], next = pts[min(i + 1, pts.count - 1)]
            var fwd = next - prev
            if simd_length(fwd) < 1e-9 { fwd = raw.sample(0.5).tangent }
            let up = simd_normalize(p)
            var right = simd_cross(simd_normalize(fwd), up)
            right = simd_length(right) < 1e-6 ? .zero : simd_normalize(right)
            let s = raw.length > 0 ? raw.fraction(ofPoint: i) : 0
            let taper = smoothstep(0, 0.12, s) * smoothstep(0, 0.12, 1 - s)
            shifted.append(simd_normalize(p + right * offset * taper) * GlobeKit.roadRadius)
        }
        return GlobePath(points: Self.dedupe(shifted))
    }

    /// Arc-length fraction (0...1) at the i-th point.
    func fraction(ofPoint i: Int) -> Float { length > 0 ? cumulative[i] / length : 0 }

    private static func dedupe(_ pts: [simd_float3]) -> [simd_float3] {
        var out: [simd_float3] = []
        for p in pts where out.last.map({ simd_distance($0, p) > 1e-6 }) ?? true { out.append(p) }
        if out.count < 2 { out.append(out[0] * 1.000001) }
        return out
    }

    /// Position and unit tangent at fraction `s` (0...1) of the length.
    func sample(_ s: Float) -> (position: simd_float3, tangent: simd_float3) {
        let target = max(0, min(1, s)) * length
        var lo = 0, hi = cumulative.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if cumulative[mid] < target { lo = mid } else { hi = mid }
        }
        let seg = max(cumulative[hi] - cumulative[lo], 1e-9)
        let f = (target - cumulative[lo]) / seg
        let p = simd_mix(points[lo], points[hi], simd_float3(repeating: f))
        // Average the direction over a short window so the vehicle doesn't jitter on
        // tiny road zig-zags.
        let ahead = sampleRaw(min(target + length * 0.02 + 0.002, length))
        let behind = sampleRaw(max(target - length * 0.02 - 0.002, 0))
        var t = ahead - behind
        if simd_length(t) < 1e-7 { t = points[hi] - points[lo] }
        return (p, simd_normalize(t))
    }

    private func sampleRaw(_ target: Float) -> simd_float3 {
        var lo = 0, hi = cumulative.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if cumulative[mid] < target { lo = mid } else { hi = mid }
        }
        let seg = max(cumulative[hi] - cumulative[lo], 1e-9)
        return simd_mix(points[lo], points[hi], simd_float3(repeating: (target - cumulative[lo]) / seg))
    }

    /// The points from the start up to fraction `s`, ending exactly at `s`.
    func prefix(_ s: Float) -> [simd_float3] {
        let target = max(0, min(1, s)) * length
        var out: [simd_float3] = [points[0]]
        for i in 1..<points.count {
            if cumulative[i] < target { out.append(points[i]) } else {
                let seg = max(cumulative[i] - cumulative[i - 1], 1e-9)
                out.append(simd_mix(points[i - 1], points[i], simd_float3(repeating: (target - cumulative[i - 1]) / seg)))
                break
            }
        }
        return out
    }
}

// MARK: - Tubes (route lines)

enum Tube {
    /// A round tube along `points`. Vertex colours fade from `startColor` to `endColor`.
    /// With `radius: 0` the vertices sit on the centre line and a shader modifier pushes
    /// them out along their normals by the material's `lineWidth`, so the on-screen
    /// thickness can follow the camera every frame without rebuilding geometry.
    static func geometry(_ points: [simd_float3], radius: Float, sides: Int = 8,
                         startColor: UIColor, endColor: UIColor) -> SCNGeometry? {
        guard points.count >= 2 else { return nil }
        var verts: [simd_float3] = [], normals: [simd_float3] = [], colors: [simd_float4] = []
        var indices: [UInt32] = []
        // Vertex colours are read as linear light: convert, or pastels wash out to white.
        let c0 = startColor.linearSimd, c1 = endColor.linearSimd
        for (i, p) in points.enumerated() {
            let prev = points[max(i - 1, 0)], next = points[min(i + 1, points.count - 1)]
            var t = next - prev
            if simd_length(t) < 1e-9 { t = simd_float3(0, 0, 1) }
            t = simd_normalize(t)
            let radial = simd_normalize(p)
            var b = simd_cross(t, radial)
            if simd_length(b) < 1e-6 { b = simd_cross(t, simd_float3(0, 1, 0)) }
            b = simd_normalize(b)
            let n = simd_normalize(simd_cross(b, t))
            let f = Float(i) / Float(points.count - 1)
            let col = simd_mix(c0, c1, simd_float4(repeating: f))
            for k in 0..<sides {
                let a = Float(k) / Float(sides) * 2 * .pi
                let dir = cos(a) * n + sin(a) * b
                verts.append(p + dir * radius)
                normals.append(dir)
                colors.append(col)
            }
        }
        for i in 0..<(points.count - 1) {
            for k in 0..<sides {
                let a = UInt32(i * sides + k), b = UInt32(i * sides + (k + 1) % sides)
                let c = a + UInt32(sides), d = b + UInt32(sides)
                // Counter-clockwise seen from outside, so the outer wall is the front face.
                indices += [a, b, c, b, d, c]
            }
        }
        let vs = SCNGeometrySource(vertices: verts.map { SCNVector3($0) })
        let ns = SCNGeometrySource(normals: normals.map { SCNVector3($0) })
        let colorData = colors.withUnsafeBufferPointer { Data(buffer: $0) }
        let cs = SCNGeometrySource(data: colorData, semantic: .color, vectorCount: colors.count,
                                   usesFloatComponents: true, componentsPerVector: 4, bytesPerComponent: 4,
                                   dataOffset: 0, dataStride: MemoryLayout<simd_float4>.stride)
        let el = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        return SCNGeometry(sources: [vs, ns, cs], elements: [el])
    }

    static let widthModifier = """
    #pragma arguments
    float lineWidth;
    #pragma body
    _geometry.position.xyz += _geometry.normal * lineWidth;
    """

    /// Same, plus a lift off the ground of `liftScale` line widths, so a repeat trip drawn
    /// over the same road always sits on top of the earlier line (no z-fighting at any zoom).
    static let liftedWidthModifier = """
    #pragma arguments
    float lineWidth;
    float liftScale;
    #pragma body
    _geometry.position.xyz += _geometry.normal * lineWidth + normalize(_geometry.position.xyz) * (lineWidth * liftScale);
    """

    /// A tube with a third source: texture coordinate u = `progress[i]` per point, used by the
    /// border trace shader to light the line up progressively.
    static func geometry(_ points: [simd_float3], progress: [Float], sides: Int = 6) -> SCNGeometry? {
        guard points.count >= 2, progress.count == points.count,
              let base = geometry(points, radius: 0, sides: sides, startColor: .white, endColor: .white) else { return nil }
        var uv: [simd_float2] = []
        uv.reserveCapacity(points.count * sides)
        for u in progress { for _ in 0..<sides { uv.append(simd_float2(u, 0.5)) } }
        let data = uv.withUnsafeBufferPointer { Data(buffer: $0) }
        let ts = SCNGeometrySource(data: data, semantic: .texcoord, vectorCount: uv.count, usesFloatComponents: true,
                                   componentsPerVector: 2, bytesPerComponent: 4, dataOffset: 0,
                                   dataStride: MemoryLayout<simd_float2>.stride)
        return SCNGeometry(sources: base.sources(for: .vertex) + base.sources(for: .normal) + [ts], elements: base.elements)
    }

    /// `level` > 0: a repeat over the same path, lifted just above the earlier lines.
    static func coreMaterial(width: Float = 0.002, level: Int = 0) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.white
        if level > 0 {
            m.shaderModifiers = [.geometry: liftedWidthModifier]
            m.setValue(NSNumber(value: Float(level) * 1.2), forKey: "liftScale")
        } else {
            m.shaderModifiers = [.geometry: widthModifier]
        }
        m.setValue(NSNumber(value: width), forKey: "lineWidth")
        return m
    }

    static func glowMaterial(width: Float = 0.006) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.white
        m.transparency = 0.11
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.shaderModifiers = [.geometry: widthModifier]
        m.setValue(NSNumber(value: width), forKey: "lineWidth")
        return m
    }
}

extension UIColor {
    /// sRGB → linear, for vertex colours.
    var linearSimd: simd_float4 {
        let c = simd
        func lin(_ x: Float) -> Float { x <= 0.04045 ? x / 12.92 : pow((x + 0.055) / 1.055, 2.4) }
        return simd_float4(lin(c.x), lin(c.y), lin(c.z), c.w)
    }

    var simd: simd_float4 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return simd_float4(Float(r), Float(g), Float(b), Float(a))
    }
}
