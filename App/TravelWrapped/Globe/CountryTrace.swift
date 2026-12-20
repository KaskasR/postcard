import SceneKit
import UIKit
import simd
import TripCore

/// Country outlines from Natural Earth (public domain), simplified: `Resources/borders.json`.
enum CountryBorders {
    /// Outer rings per ISO country code, as unit-sphere points.
    static let rings: [String: [[simd_float3]]] = {
        guard let url = Bundle.main.url(forResource: "borders", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: [[Double]]].self, from: data) else { return [:] }
        return raw.mapValues { rings in
            rings.map { flat in
                stride(from: 0, to: flat.count - 1, by: 2).map { GlobeKit.vector(Coordinate(flat[$0 + 1], flat[$0])) }
            }
        }
    }()
}

/// The "electric" border trace the first time the video enters a country: a bright spark
/// runs both ways around the border from where you land, the whole outline flashes softly,
/// then it dims away. Everything is a pure function of `t`, so preview and export match.
final class CountryTrace {
    let node = SCNNode()
    let start: Double
    let traceDuration: Double
    private let core: SCNMaterial
    private let glow: SCNMaterial
    private let sparks: [SCNNode]
    /// Main ring points with their trace parameter, for placing the two sparks.
    private let mainRing: [(u: Float, p: simd_float3)]
    private let entryIndex: Int

    static let radius: Float = 1.00012

    init?(countryCode: String, entry: Coordinate, color: UIColor, start: Double, traceDuration: Double) {
        guard let rings = CountryBorders.rings[countryCode], !rings.isEmpty else { return nil }
        self.start = start
        self.traceDuration = traceDuration
        // A hot, nearly white core inside a coloured glow: reads as "electric".
        core = Self.material(color: color.mixed(with: .white, 0.6), transparency: 1)
        glow = Self.material(color: color, transparency: 0.55)
        let e = GlobeKit.vector(entry)

        // The ring nearest the landing point traces from there; the others join in a beat later.
        let nearest = rings.enumerated().min { a, b in
            a.element.map { simd_distance($0, e) }.min()! < b.element.map { simd_distance($0, e) }.min()!
        }!.offset
        var main: [(Float, simd_float3)] = []
        var entryIdx = 0
        for (r, ring) in rings.enumerated() where ring.count >= 3 {
            let (pts, u, ei) = Self.loop(ring, from: e)
            let progress = r == nearest ? u : u.map { 0.25 + 0.75 * $0 }
            let lifted = pts.map { $0 * Self.radius }
            for (mat, order) in [(core, 13), (glow, 12)] {
                let n = SCNNode(geometry: Tube.geometry(lifted, progress: progress, sides: 6))
                n.geometry?.firstMaterial = mat
                n.renderingOrder = order
                node.addChildNode(n)
            }
            if r == nearest { main = Array(zip(progress, lifted)); entryIdx = ei }
        }
        mainRing = main
        entryIndex = entryIdx
        sparks = (0..<2).map { _ in
            let plane = SCNPlane(width: 1, height: 1)
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = Self.sparkImage
            m.multiply.contents = color.mixed(with: .white, 0.5)
            m.blendMode = .add
            m.writesToDepthBuffer = false
            m.readsFromDepthBuffer = false
            plane.firstMaterial = m
            let n = SCNNode(geometry: plane)
            n.constraints = [SCNBillboardConstraint()]
            n.renderingOrder = 14
            return n
        }
        sparks.forEach(node.addChildNode)
        node.isHidden = true
    }

    /// Closed polyline starting and ending at the point nearest `e`, with u = 0 there,
    /// rising to 1 on the far side (the two sparks meet there).
    private static func loop(_ raw: [simd_float3], from e: simd_float3) -> ([simd_float3], [Float], Int) {
        let ring = smooth(raw)
        let start = ring.indices.min { simd_distance(ring[$0], e) < simd_distance(ring[$1], e) }!
        var pts = (0..<ring.count).map { ring[(start + $0) % ring.count] }
        pts.append(pts[0])
        var cum: [Float] = [0]
        for i in 1..<pts.count { cum.append(cum[i - 1] + simd_distance(pts[i - 1], pts[i])) }
        let total = max(cum.last!, 1e-6)
        let u = cum.map { min($0, total - $0) / (total / 2) }
        return (pts, u, 0)
    }

    /// Two rounds of Chaikin corner cutting on a closed ring: rounds off the simplified
    /// outline's spikes so the glowing line flows instead of zig-zagging.
    private static func smooth(_ ring: [simd_float3]) -> [simd_float3] {
        var pts = ring
        for _ in 0..<2 {
            var out: [simd_float3] = []
            out.reserveCapacity(pts.count * 2)
            for i in pts.indices {
                let a = pts[i], b = pts[(i + 1) % pts.count]
                out.append(simd_normalize(a * 0.75 + b * 0.25))
                out.append(simd_normalize(a * 0.25 + b * 0.75))
            }
            pts = out
        }
        return pts
    }

    func apply(t: Double, altitude: Float) {
        let local = t - start
        let flashAt = traceDuration
        let end = flashAt + 1.6
        guard local > 0, local < end else { node.isHidden = true; return }
        node.isHidden = false
        let head = Float(local / traceDuration)
        // Trail glow behind the spark, then a soft flash when the loop closes, then dim.
        let trail: Float = 0.6
        let flash = Float(Story.ramp(local, flashAt - 0.05, flashAt + 0.1) * (1 - Story.ease((local - flashAt - 0.1) / 1.2)))
        let level = local < flashAt ? trail : max(trail * Float(1 - Story.ease((local - flashAt) / 1.3)), 0) + 1.1 * flash
        let spark = Float(1 - Story.ramp(local, flashAt - 0.08, flashAt + 0.1))
        let width = GlobeAnimator.lineWidth(altitude: altitude)
        for (m, w) in [(core, width * 0.55), (glow, width * 3.2)] {
            m.setValue(NSNumber(value: w), forKey: "lineWidth")
            m.setValue(NSNumber(value: min(head, 1.0001)), forKey: "head")
            m.setValue(NSNumber(value: level), forKey: "level")
            m.setValue(NSNumber(value: spark), forKey: "spark")
            m.setValue(NSNumber(value: Float(local)), forKey: "tick")
        }
        // Sparks at the two heads.
        let hs = min(head, 1)
        let size = 0.026 * altitude * spark
        for (k, s) in sparks.enumerated() {
            guard spark > 0.01, let p = headPoint(hs, forward: k == 0) else { s.isHidden = true; continue }
            s.isHidden = false
            s.simdPosition = p * 1.0002
            let flicker = 0.85 + 0.15 * Float(sin(local * 47 + Double(k) * 2))
            s.simdScale = simd_float3(repeating: size * flicker)
        }
    }

    /// Where a spark is when the trace has reached `u`, going either way round.
    private func headPoint(_ u: Float, forward: Bool) -> simd_float3? {
        guard mainRing.count > 2 else { return nil }
        let half = mainRing.count / 2
        let side = forward ? Array(mainRing[0...half]) : Array(mainRing[half...].reversed())
        guard let j = side.firstIndex(where: { $0.u >= u }) else { return side.last?.p }
        if j == 0 { return side[0].p }
        let a = side[j - 1], b = side[j]
        let f = (u - a.u) / max(b.u - a.u, 1e-6)
        return simd_mix(a.p, b.p, simd_float3(repeating: f))
    }

    private static let traceModifier = """
    #pragma arguments
    float head;
    float level;
    float spark;
    float tick;
    #pragma transparent
    #pragma body
    float u = _surface.diffuseTexcoord.x;
    float behind = head - u;
    float lit = step(0.0, behind);
    float glowHead = exp(-max(behind, 0.0) * 14.0) * spark;
    float n = fract(sin(floor(u * 180.0) * 12.9898 + floor(tick * 24.0) * 78.233) * 43758.5453);
    float flicker = mix(0.6, 1.0, n);
    float intensity = lit * (level + glowHead * flicker * 2.2);
    _output.color.rgb *= intensity;
    _output.color.a *= clamp(intensity, 0.0, 1.0);
    """

    private static func material(color: UIColor, transparency: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        // A solid image (not a plain colour) so the shader gets texture coordinates.
        m.diffuse.contents = UIGraphicsImageRenderer(size: CGSize(width: 2, height: 2)).image { ctx in
            color.setFill(); ctx.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        }
        m.transparency = transparency
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.shaderModifiers = [.geometry: Tube.widthModifier, .fragment: traceModifier]
        for k in ["lineWidth", "head", "level", "spark", "tick"] { m.setValue(NSNumber(value: Float(0)), forKey: k) }
        return m
    }

    private static let sparkImage: UIImage = {
        let size = CGSize(width: 96, height: 96)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                               colors: [UIColor(white: 1, alpha: 1).cgColor, UIColor(white: 1, alpha: 0.35).cgColor,
                                        UIColor(white: 1, alpha: 0).cgColor] as CFArray,
                               locations: [0, 0.12, 1])!
            ctx.cgContext.drawRadialGradient(g, startCenter: CGPoint(x: 48, y: 48), startRadius: 0,
                                             endCenter: CGPoint(x: 48, y: 48), endRadius: 48, options: [])
        }
    }()
}

extension UIColor {
    func mixed(with other: UIColor, _ f: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * f, green: g1 + (g2 - g1) * f, blue: b1 + (b2 - b1) * f, alpha: 1)
    }
}
