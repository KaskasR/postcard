import SceneKit
import UIKit
import simd
import TripCore

/// "Vintage" set: mid-century travel-poster vehicles in soft 3D. Warm cream bodies, one
/// accent colour on a few parts, dark plum glass. A prop airliner, a two-tone camper van,
/// a little steam locomotive with its tender, and a three-funnel ocean liner.
/// Local space: nose points to -Z, up is +Y, overall length ≈ 1.
enum RetroVehicles {
    static func make(_ transport: Transport, accent: UIColor) -> SCNNode {
        switch transport {
        case .flight: return plane(accent: accent)
        case .drive: return van(accent: accent)
        case .train: return locomotive(accent: accent)
        case .boat: return liner(accent: accent)
        }
    }

    // MARK: Materials

    private static func cream() -> SCNMaterial {
        let m = Vehicles.bodyMaterial()
        m.diffuse.contents = UIColor(hex: 0xF6F0E6)
        m.metalness.contents = 0.05
        m.roughness.contents = 0.42
        m.emission.contents = UIColor(red: 0.2, green: 0.18, blue: 0.16, alpha: 1)
        return m
    }

    /// A slightly deeper cream for decks, trims and secondary parts, so forms separate.
    private static func creamShade() -> SCNMaterial {
        let m = cream()
        m.diffuse.contents = UIColor(hex: 0xE4D8C4)
        return m
    }

    /// The accent, softened a touch towards cream for a printed-poster feel.
    private static func accentMat(_ color: UIColor) -> SCNMaterial {
        let c = mix(color, UIColor(hex: 0xF6F0E6), 0.1)
        let m = Vehicles.accentMaterial(c)
        m.metalness.contents = 0.05
        m.roughness.contents = 0.45
        m.emission.contents = scale(c, 0.33)
        return m
    }

    /// Deep warm plum for wheels, chimneys and coal (not glossy like the glass).
    private static func iron() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(hex: 0x3A2D44)
        m.metalness.contents = 0.1
        m.roughness.contents = 0.6
        m.emission.contents = UIColor(hex: 0x120C17)
        return m
    }

    private static func mix(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: 1)
    }

    private static func scale(_ c: UIColor, _ f: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: r * f, green: g * f, blue: b * f, alpha: 1)
    }

    // MARK: Helpers

    private static func box(_ w: CGFloat, _ h: CGFloat, _ l: CGFloat, _ r: CGFloat, _ m: SCNMaterial, _ p: simd_float3) -> SCNNode {
        Vehicles.node(SCNBox(width: w, height: h, length: l, chamferRadius: r), m, p)
    }

    /// A cylinder lying along Z (its +Y end towards +Z).
    private static func tubeZ(_ r: CGFloat, _ len: CGFloat, _ m: SCNMaterial, _ p: simd_float3) -> SCNNode {
        let n = Vehicles.node(SCNCylinder(radius: r, height: len), m, p)
        n.eulerAngles.x = .pi / 2
        return n
    }

    /// A cylinder lying along X (an axle / wheel pair).
    private static func axle(_ r: CGFloat, _ width: CGFloat, _ m: SCNMaterial, _ p: simd_float3) -> SCNNode {
        let n = Vehicles.node(SCNCylinder(radius: r, height: width), m, p)
        n.eulerAngles.z = .pi / 2
        return n
    }

    /// A side profile (path x = backwards along +Z, y = up) extruded across X, centred.
    private static func profile(_ path: UIBezierPath, width: CGFloat, _ m: SCNMaterial, _ p: simd_float3, chamfer: CGFloat = 0.006) -> SCNNode {
        path.flatness = 0.002
        let s = SCNShape(path: path, extrusionDepth: width)
        s.chamferRadius = chamfer
        let n = Vehicles.node(s, m, p)
        n.eulerAngles.y = -.pi / 2
        return n
    }

    // MARK: Plane — a 1930s prop airliner

    static func plane(accent: UIColor) -> SCNNode {
        let root = SCNNode()
        let body = cream(), shade = creamShade(), acc = accentMat(accent), glass = Vehicles.glassMaterial()
        let zo: Float = 0.06   // shift so the whole plane is centred on the origin

        // Fuselage: round cabin tube tapering into a tail cone.
        root.addChildNode(tubeZ(0.082, 0.46, body, simd_float3(0, 0, -0.22 + zo)))
        let cone = Vehicles.node(SCNCone(topRadius: 0.024, bottomRadius: 0.082, height: 0.42), body, simd_float3(0, 0.012, 0.2 + zo))
        cone.eulerAngles.x = .pi / 2 - 0.06
        root.addChildNode(cone)
        root.addChildNode(Vehicles.node(SCNSphere(radius: 0.025), body, simd_float3(0, 0.025, 0.41 + zo)))

        // Engine cowling (accent), spinner and a soft "spinning" prop disc.
        root.addChildNode(tubeZ(0.094, 0.1, acc, simd_float3(0, 0, -0.47 + zo)))
        let spinner = Vehicles.node(SCNCone(topRadius: 0, bottomRadius: 0.045, height: 0.08), body, simd_float3(0, 0, -0.56 + zo))
        spinner.eulerAngles.x = -.pi / 2
        root.addChildNode(spinner)
        let discMat = SCNMaterial()
        discMat.lightingModel = .constant
        discMat.diffuse.contents = UIColor(hex: 0xFFF8EC)
        discMat.transparency = 0.24
        discMat.writesToDepthBuffer = false
        discMat.isDoubleSided = true
        let disc = tubeZ(0.17, 0.003, discMat, simd_float3(0, 0, -0.535 + zo))
        disc.renderingOrder = 10
        root.addChildNode(disc)
        let ringMat = SCNMaterial()
        ringMat.lightingModel = .constant
        ringMat.diffuse.contents = UIColor(hex: 0xFFF8EC)
        ringMat.transparency = 0.5
        let ring = Vehicles.node(SCNTorus(ringRadius: 0.17, pipeRadius: 0.0045), ringMat, simd_float3(0, 0, -0.535 + zo))
        ring.eulerAngles.x = .pi / 2
        ring.renderingOrder = 11
        root.addChildNode(ring)

        // Cockpit windscreen and a row of cabin windows (each box pokes out both sides).
        let screen = Vehicles.node(SCNSphere(radius: 0.06), glass, simd_float3(0, 0.045, -0.36 + zo))
        screen.simdScale = simd_float3(1.0, 0.6, 1.1)
        root.addChildNode(screen)
        for i in 0..<5 {
            root.addChildNode(box(0.168, 0.034, 0.034, 0.012, glass, simd_float3(0, 0.018, -0.24 + Float(i) * 0.06 + zo)))
        }

        // Straight wings with rounded tips, slight dihedral, accent tips.
        for side: Float in [-1, 1] {
            let half = SCNNode()
            half.simdPosition = simd_float3(0, -0.045, -0.12 + zo)
            half.eulerAngles.z = side * 0.06
            let s = CGFloat(side)
            let w = UIBezierPath()
            w.move(to: CGPoint(x: 0, y: 0.13))
            w.addLine(to: CGPoint(x: 0.44 * s, y: 0.075))
            w.addQuadCurve(to: CGPoint(x: 0.44 * s, y: -0.075), controlPoint: CGPoint(x: 0.58 * s, y: 0.0))
            w.addLine(to: CGPoint(x: 0, y: -0.12))
            w.close()
            half.addChildNode(Vehicles.flatShape(w, thickness: 0.026, material: body, position: .zero))
            let tip = UIBezierPath()
            tip.move(to: CGPoint(x: 0.39 * s, y: 0.081))
            tip.addLine(to: CGPoint(x: 0.44 * s, y: 0.075))
            tip.addQuadCurve(to: CGPoint(x: 0.44 * s, y: -0.075), controlPoint: CGPoint(x: 0.58 * s, y: 0.0))
            tip.addLine(to: CGPoint(x: 0.39 * s, y: -0.081))
            tip.close()
            half.addChildNode(Vehicles.flatShape(tip, thickness: 0.032, material: acc, position: .zero))
            root.addChildNode(half)

            // Wheel spats under the wing.
            let spat = Vehicles.node(SCNSphere(radius: 0.04), shade, simd_float3(0.15 * side, -0.095, -0.13 + zo))
            spat.simdScale = simd_float3(0.7, 0.85, 1.6)
            root.addChildNode(spat)
        }

        // Rounded tailplane.
        let tp = UIBezierPath()
        tp.move(to: CGPoint(x: 0, y: 0.05))
        tp.addQuadCurve(to: CGPoint(x: 0.2, y: -0.01), controlPoint: CGPoint(x: 0.17, y: 0.05))
        tp.addQuadCurve(to: CGPoint(x: 0.17, y: -0.06), controlPoint: CGPoint(x: 0.22, y: -0.06))
        tp.addLine(to: CGPoint(x: -0.17, y: -0.06))
        tp.addQuadCurve(to: CGPoint(x: -0.2, y: -0.01), controlPoint: CGPoint(x: -0.22, y: -0.06))
        tp.addQuadCurve(to: CGPoint(x: 0, y: 0.05), controlPoint: CGPoint(x: -0.17, y: 0.05))
        tp.close()
        root.addChildNode(Vehicles.flatShape(tp, thickness: 0.018, material: body, position: simd_float3(0, 0.03, 0.36 + zo)))

        // Rounded fin and rudder in the accent.
        let fin = UIBezierPath()
        fin.move(to: CGPoint(x: 0, y: 0))
        fin.addQuadCurve(to: CGPoint(x: 0.1, y: 0.21), controlPoint: CGPoint(x: 0.03, y: 0.18))
        fin.addQuadCurve(to: CGPoint(x: 0.17, y: 0.12), controlPoint: CGPoint(x: 0.18, y: 0.21))
        fin.addLine(to: CGPoint(x: 0.16, y: 0))
        fin.close()
        root.addChildNode(profile(fin, width: 0.018, acc, simd_float3(0, 0.03, 0.27 + zo)))
        return root
    }

    // MARK: Car — a two-tone camper van with a surfboard

    static func van(accent: UIColor) -> SCNNode {
        let root = SCNNode()
        let body = cream(), shade = creamShade(), acc = accentMat(accent), glass = Vehicles.glassMaterial(), dark = iron()

        // Wheels with cream whitewall hubs.
        for z: Float in [-0.29, 0.31] {
            root.addChildNode(axle(0.088, 0.44, dark, simd_float3(0, 0.088, z)))
            root.addChildNode(axle(0.05, 0.446, shade, simd_float3(0, 0.088, z)))
        }

        // Two-tone body: accent lower half, cream upper with the belt-line groove between.
        root.addChildNode(box(0.46, 0.2, 0.94, 0.07, acc, simd_float3(0, 0.18, 0)))
        root.addChildNode(box(0.46, 0.25, 0.94, 0.1, body, simd_float3(0, 0.38, 0)))

        // The classic V on the nose.
        let v = UIBezierPath()
        v.move(to: CGPoint(x: -0.17, y: 0.28))
        v.addLine(to: CGPoint(x: 0.17, y: 0.28))
        v.addLine(to: CGPoint(x: 0, y: 0.13))
        v.close()
        v.flatness = 0.002
        let vs = SCNShape(path: v, extrusionDepth: 0.03)
        vs.chamferRadius = 0.006
        root.addChildNode(Vehicles.node(vs, body, simd_float3(0, 0, -0.462)))

        // Window band with cream pillars, and the split windscreen.
        root.addChildNode(box(0.468, 0.09, 0.74, 0.03, glass, simd_float3(0, 0.395, 0.05)))
        for z: Float in [-0.17, 0.05, 0.27] {
            root.addChildNode(box(0.472, 0.094, 0.028, 0.008, body, simd_float3(0, 0.395, z)))
        }
        root.addChildNode(box(0.34, 0.1, 0.03, 0.02, glass, simd_float3(0, 0.395, -0.461)))
        root.addChildNode(box(0.022, 0.104, 0.036, 0.006, body, simd_float3(0, 0.395, -0.463)))

        // Round headlights, bumpers.
        for x: Float in [-0.14, 0.14] {
            root.addChildNode(tubeZ(0.032, 0.02, Vehicles.lightMaterial(UIColor(hex: 0xFFF6C8)), simd_float3(x, 0.2, -0.47)))
        }
        for z: Float in [-0.48, 0.48] {
            root.addChildNode(box(0.44, 0.035, 0.035, 0.015, shade, simd_float3(0, 0.1, z * 0.99)))
        }

        // Roof rack and surfboard (accent) — the top-down giveaway.
        for z: Float in [-0.24, 0.24] {
            root.addChildNode(box(0.38, 0.016, 0.03, 0.006, shade, simd_float3(0, 0.512, z)))
        }
        let board = UIBezierPath()
        board.move(to: CGPoint(x: 0, y: 0.4))
        board.addQuadCurve(to: CGPoint(x: 0.085, y: -0.05), controlPoint: CGPoint(x: 0.09, y: 0.2))
        board.addQuadCurve(to: CGPoint(x: 0, y: -0.38), controlPoint: CGPoint(x: 0.08, y: -0.36))
        board.addQuadCurve(to: CGPoint(x: -0.085, y: -0.05), controlPoint: CGPoint(x: -0.08, y: -0.36))
        board.addQuadCurve(to: CGPoint(x: 0, y: 0.4), controlPoint: CGPoint(x: -0.09, y: 0.2))
        board.close()
        root.addChildNode(Vehicles.flatShape(board, thickness: 0.024, material: acc, position: simd_float3(0, 0.532, 0.01)))
        return root
    }

    // MARK: Train — a little steam locomotive and tender

    static func locomotive(accent: UIColor) -> SCNNode {
        let root = SCNNode()
        let body = cream(), acc = accentMat(accent), glass = Vehicles.glassMaterial(), dark = iron()

        // Running boards (accent) under engine and tender.
        root.addChildNode(box(0.36, 0.04, 0.72, 0.012, acc, simd_float3(0, 0.17, -0.13)))
        root.addChildNode(box(0.34, 0.04, 0.27, 0.012, acc, simd_float3(0, 0.17, 0.365)))

        // Wheels: small leading pair, three big drivers, two tender axles.
        root.addChildNode(axle(0.06, 0.3, dark, simd_float3(0, 0.06, -0.38)))
        for z: Float in [-0.25, -0.07, 0.11] {
            root.addChildNode(axle(0.095, 0.32, dark, simd_float3(0, 0.095, z)))
        }
        for z: Float in [0.3, 0.43] {
            root.addChildNode(axle(0.065, 0.3, dark, simd_float3(0, 0.065, z)))
        }

        // Boiler, smokebox, chimney, dome, headlamp.
        root.addChildNode(tubeZ(0.12, 0.42, body, simd_float3(0, 0.31, -0.16)))
        root.addChildNode(tubeZ(0.124, 0.1, dark, simd_float3(0, 0.31, -0.41)))
        for z: Float in [-0.27, -0.05] {
            root.addChildNode(tubeZ(0.124, 0.018, dark, simd_float3(0, 0.31, z)))
        }
        root.addChildNode(Vehicles.node(SCNCylinder(radius: 0.04, height: 0.12), dark, simd_float3(0, 0.46, -0.4)))
        root.addChildNode(Vehicles.node(SCNCone(topRadius: 0.058, bottomRadius: 0.04, height: 0.04), dark, simd_float3(0, 0.53, -0.4)))
        let dome = Vehicles.node(SCNSphere(radius: 0.055), body, simd_float3(0, 0.43, -0.17))
        dome.simdScale = simd_float3(1, 0.85, 1.15)
        root.addChildNode(dome)
        root.addChildNode(tubeZ(0.028, 0.03, Vehicles.lightMaterial(UIColor(hex: 0xFFF6C8)), simd_float3(0, 0.43, -0.47)))

        // Cowcatcher.
        let cc = UIBezierPath()
        cc.move(to: CGPoint(x: 0, y: 0.02))
        cc.addLine(to: CGPoint(x: 0.09, y: 0.02))
        cc.addLine(to: CGPoint(x: 0.09, y: 0.17))
        cc.close()
        root.addChildNode(profile(cc, width: 0.3, acc, simd_float3(0, 0, -0.52)))

        // Cab with windows and an accent roof.
        root.addChildNode(box(0.34, 0.24, 0.22, 0.03, body, simd_float3(0, 0.31, 0.1)))
        root.addChildNode(box(0.346, 0.075, 0.12, 0.02, glass, simd_float3(0, 0.36, 0.09)))
        root.addChildNode(box(0.28, 0.065, 0.01, 0.01, glass, simd_float3(0, 0.37, -0.011)))
        root.addChildNode(box(0.36, 0.026, 0.25, 0.012, acc, simd_float3(0, 0.44, 0.1)))

        // Tender with a mound of coal.
        root.addChildNode(box(0.32, 0.18, 0.25, 0.03, body, simd_float3(0, 0.28, 0.365)))
        let coal = Vehicles.node(SCNSphere(radius: 0.1), dark, simd_float3(0, 0.365, 0.38))
        coal.simdScale = simd_float3(1.0, 0.3, 0.75)
        root.addChildNode(coal)

        // A few soft puffs of steam drifting back from the chimney.
        let puff = SCNMaterial()
        puff.lightingModel = .physicallyBased
        puff.diffuse.contents = UIColor(hex: 0xFFFBF4)
        puff.roughness.contents = 0.9
        puff.emission.contents = UIColor(white: 0.3, alpha: 1)
        puff.transparency = 0.85
        for (i, r) in [CGFloat(0.034), 0.046, 0.058].enumerated() {
            let f = Float(i)
            let p = Vehicles.node(SCNSphere(radius: r), puff, simd_float3(f == 1 ? 0.015 : -0.01, 0.6 + f * 0.035, -0.37 + f * 0.1))
            p.simdScale = simd_float3(1.1, 0.85, 1.1)
            root.addChildNode(p)
        }
        return root
    }

    // MARK: Boat — a three-funnel ocean liner

    static func liner(accent: UIColor) -> SCNNode {
        let root = SCNNode()
        let body = cream(), shade = creamShade(), acc = accentMat(accent), glass = Vehicles.glassMaterial(), dark = iron()

        let hull = UIBezierPath()
        hull.move(to: CGPoint(x: 0, y: 0.5))
        hull.addQuadCurve(to: CGPoint(x: 0.165, y: 0.08), controlPoint: CGPoint(x: 0.16, y: 0.36))
        hull.addLine(to: CGPoint(x: 0.165, y: -0.34))
        hull.addQuadCurve(to: CGPoint(x: 0, y: -0.48), controlPoint: CGPoint(x: 0.165, y: -0.48))
        hull.addQuadCurve(to: CGPoint(x: -0.165, y: -0.34), controlPoint: CGPoint(x: -0.165, y: -0.48))
        hull.addLine(to: CGPoint(x: -0.165, y: 0.08))
        hull.addQuadCurve(to: CGPoint(x: 0, y: 0.5), controlPoint: CGPoint(x: -0.16, y: 0.36))
        hull.close()
        root.addChildNode(Vehicles.flatShape(hull, thickness: 0.13, material: body, position: simd_float3(0, 0.11, 0)))
        // Accent boot-topping at the waterline and a row of portholes.
        let boot = Vehicles.flatShape(hull, thickness: 0.05, material: acc, position: simd_float3(0, 0.03, 0))
        boot.simdScale = simd_float3(1.015, 1.008, 1)
        root.addChildNode(boot)
        let ports = Vehicles.flatShape(hull, thickness: 0.016, material: glass, position: simd_float3(0, 0.13, 0))
        ports.simdScale = simd_float3(1.02, 1.01, 1)
        root.addChildNode(ports)

        // Stepped superstructure with window bands, bridge at the front.
        root.addChildNode(box(0.25, 0.07, 0.62, 0.03, body, simd_float3(0, 0.205, 0.02)))
        root.addChildNode(box(0.256, 0.022, 0.56, 0.01, glass, simd_float3(0, 0.21, 0.02)))
        root.addChildNode(box(0.2, 0.06, 0.46, 0.025, body, simd_float3(0, 0.265, 0.04)))
        root.addChildNode(box(0.206, 0.02, 0.4, 0.008, glass, simd_float3(0, 0.27, 0.04)))
        root.addChildNode(box(0.22, 0.05, 0.08, 0.02, body, simd_float3(0, 0.31, -0.15)))
        root.addChildNode(box(0.226, 0.018, 0.084, 0.006, glass, simd_float3(0, 0.315, -0.15)))

        // Three raked funnels in the accent with dark tops.
        for z: Float in [-0.08, 0.075, 0.23] {
            let f = Vehicles.node(SCNCylinder(radius: 0.05, height: 0.15), acc, simd_float3(0, 0.36, z))
            f.eulerAngles.x = 0.14
            f.simdScale = simd_float3(0.85, 1, 1.25)
            f.addChildNode(Vehicles.node(SCNCylinder(radius: 0.0468, height: 0.02), dark, simd_float3(0, 0.05, 0)))
            root.addChildNode(f)
        }

        // Fore and aft masts.
        for (z, h) in [(Float(-0.32), CGFloat(0.22)), (0.33, 0.18)] {
            root.addChildNode(Vehicles.node(SCNCylinder(radius: 0.008, height: h), shade, simd_float3(0, 0.175 + Float(h) / 2, z)))
        }
        return root
    }
}
