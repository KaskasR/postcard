import SceneKit
import UIKit
import simd
import TripCore

/// "Toybox": chunky, squat, slightly exaggerated vehicles like premium vinyl toys.
/// Glossy cream body, one accent colour on a few parts, dark plum glass and soft plum
/// rubber for tyres and fixtures. Same local space as the classic set: nose to -Z, up +Y,
/// length ≈ 1, ground vehicles sit on y = 0.
enum ToyVehicles {
    static func make(_ transport: Transport, accent: UIColor) -> SCNNode {
        switch transport {
        case .flight: return plane(accent: accent)
        case .drive: return camper(accent: accent)
        case .train: return train(accent: accent)
        case .boat: return tug(accent: accent)
        }
    }

    // MARK: Materials

    /// Warm cream vinyl: glossier and less metallic than the classic body.
    private static func body() -> SCNMaterial {
        let m = Vehicles.bodyMaterial()
        m.diffuse.contents = UIColor(red: 0.99, green: 0.97, blue: 0.94, alpha: 1)
        m.metalness.contents = 0.04
        m.roughness.contents = 0.24
        return m
    }

    private static func accent(_ c: UIColor) -> SCNMaterial {
        let m = Vehicles.accentMaterial(c)
        m.metalness.contents = 0.05
        m.roughness.contents = 0.26
        return m
    }

    /// Soft plum rubber for tyres, bumpers and trim (never black).
    private static func rubber() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(hex: 0x3D2F4D)
        m.metalness.contents = 0.0
        m.roughness.contents = 0.6
        m.emission.contents = UIColor(hex: 0x140E1A)
        return m
    }

    // MARK: Helpers

    private static func node(_ g: SCNGeometry, _ m: SCNMaterial, _ pos: simd_float3) -> SCNNode {
        Vehicles.node(g, m, pos)
    }

    /// Rounded rectangle built from true arcs (UIKit's own version misbehaves at this scale).
    private static func roundedRect(_ r: CGRect, _ radius: CGFloat) -> UIBezierPath {
        let k = min(radius, r.width / 2, r.height / 2)
        let p = UIBezierPath()
        p.move(to: CGPoint(x: r.minX + k, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - k, y: r.minY))
        p.addArc(withCenter: CGPoint(x: r.maxX - k, y: r.minY + k), radius: k, startAngle: -.pi / 2, endAngle: 0, clockwise: true)
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY - k))
        p.addArc(withCenter: CGPoint(x: r.maxX - k, y: r.maxY - k), radius: k, startAngle: 0, endAngle: .pi / 2, clockwise: true)
        p.addLine(to: CGPoint(x: r.minX + k, y: r.maxY))
        p.addArc(withCenter: CGPoint(x: r.minX + k, y: r.maxY - k), radius: k, startAngle: .pi / 2, endAngle: .pi, clockwise: true)
        p.addLine(to: CGPoint(x: r.minX, y: r.minY + k))
        p.addArc(withCenter: CGPoint(x: r.minX + k, y: r.minY + k), radius: k, startAngle: .pi, endAngle: 1.5 * .pi, clockwise: true)
        p.close()
        return p
    }

    /// A chunky rounded tyre (torus) with a hub disc, axle along X.
    private static func wheel(_ pos: simd_float3, radius: Float, tyre: SCNMaterial, hub: SCNMaterial) -> [SCNNode] {
        let pipe = radius * 0.38
        let t = node(SCNTorus(ringRadius: CGFloat(radius - pipe), pipeRadius: CGFloat(pipe)), tyre, pos)
        t.eulerAngles.z = .pi / 2
        let h = node(SCNCylinder(radius: CGFloat(radius - pipe), height: CGFloat(pipe * 1.5)), hub, pos)
        h.eulerAngles.z = .pi / 2
        return [t, h]
    }

    /// A solid toy wheel: one cylinder, rubber rim and coloured faces.
    private static func discWheel(_ pos: simd_float3, radius: Float, width: Float, rim: SCNMaterial, face: SCNMaterial) -> SCNNode {
        let c = SCNCylinder(radius: CGFloat(radius), height: CGFloat(width))
        let n = node(c, rim, pos)
        c.materials = [rim, face, face]
        n.eulerAngles.z = .pi / 2
        return n
    }

    /// A low elliptical arch (a squashed cylinder along Z) for train roofs.
    private static func archedRoof(width: Float, length: Float, material: SCNMaterial, at pos: simd_float3) -> SCNNode {
        let n = node(SCNCylinder(radius: CGFloat(width / 2), height: CGFloat(length)), material, pos)
        n.eulerAngles.x = .pi / 2
        n.simdScale = simd_float3(1, 1, 0.36)   // local z becomes vertical after the rotation
        return n
    }

    // MARK: Plane — a stubby prop plane

    static func plane(accent tint: UIColor) -> SCNNode {
        let root = SCNNode()
        let body = body(), acc = accent(tint), rub = rubber()

        // Fat round fuselage tapering into a short tail cone.
        let front = node(SCNCapsule(capRadius: 0.14, height: 0.56), body, simd_float3(0, 0, -0.14))
        front.eulerAngles.x = .pi / 2
        root.addChildNode(front)
        let cone = node(SCNCone(topRadius: 0.055, bottomRadius: 0.135, height: 0.3), body, simd_float3(0, 0.02, 0.28))
        cone.eulerAngles.x = .pi / 2 - 0.08
        root.addChildNode(cone)
        root.addChildNode(node(SCNSphere(radius: 0.055), body, simd_float3(0, 0.032, 0.43)))

        // Bubble canopy.
        let canopy = node(SCNSphere(radius: 0.085), Vehicles.glassMaterial(), simd_float3(0, 0.095, -0.16))
        canopy.simdScale = simd_float3(0.9, 0.72, 1.4)
        root.addChildNode(canopy)

        // Nose spinner and a two-blade prop.
        let spinner = node(SCNSphere(radius: 0.07), acc, simd_float3(0, 0, -0.43))
        spinner.simdScale = simd_float3(1, 1, 1.25)
        root.addChildNode(spinner)
        let prop = node(SCNBox(width: 0.38, height: 0.05, length: 0.018, chamferRadius: 0.009), rub, simd_float3(0, 0, -0.49))
        prop.eulerAngles.z = 0.35
        root.addChildNode(prop)

        // Straight, stubby wings with fat round tips, in the accent colour.
        let wing = roundedRect(CGRect(x: -0.54, y: -0.09, width: 1.08, height: 0.26), 0.12)
        root.addChildNode(Vehicles.flatShape(wing, thickness: 0.055, material: acc, position: simd_float3(0, -0.055, 0)))

        // Tailplane and a round-topped fin.
        let tail = roundedRect(CGRect(x: -0.21, y: -0.07, width: 0.42, height: 0.13), 0.06)
        root.addChildNode(Vehicles.flatShape(tail, thickness: 0.035, material: body, position: simd_float3(0, 0.03, 0.39)))
        let finPath = roundedRect(CGRect(x: 0, y: -0.1, width: 0.15, height: 0.35), 0.07)
        let finShape = SCNShape(path: finPath, extrusionDepth: 0.04)
        finShape.chamferRadius = 0.014
        let fin = node(finShape, acc, simd_float3(0, 0.03, 0.32))
        fin.eulerAngles.y = -.pi / 2
        root.addChildNode(fin)

        // Little landing wheels.
        for x: Float in [-0.13, 0.13] {
            let strut = node(SCNBox(width: 0.025, height: 0.1, length: 0.04, chamferRadius: 0.01), body, simd_float3(x, -0.12, -0.12))
            root.addChildNode(strut)
            root.addChildNode(discWheel(simd_float3(x, -0.17, -0.12), radius: 0.045, width: 0.04, rim: rub, face: body))
        }
        return root
    }

    // MARK: Car — a rounded camper van

    static func camper(accent tint: UIColor) -> SCNNode {
        let root = SCNNode()
        let body = body(), acc = accent(tint), rub = rubber()

        // One squat, very rounded body shell.
        root.addChildNode(node(SCNBox(width: 0.48, height: 0.33, length: 0.88, chamferRadius: 0.1), body, simd_float3(0, 0.255, 0)))
        // Windows: a big windscreen and long side windows, sitting proud of the body.
        let glass = Vehicles.glassMaterial()
        root.addChildNode(node(SCNBox(width: 0.3, height: 0.11, length: 0.03, chamferRadius: 0.014), glass, simd_float3(0, 0.33, -0.435)))
        for x: Float in [-0.236, 0.236] {
            root.addChildNode(node(SCNBox(width: 0.02, height: 0.1, length: 0.6, chamferRadius: 0.009), glass, simd_float3(x, 0.33, 0.03)))
        }
        // Pop-top roof in the accent colour.
        root.addChildNode(node(SCNBox(width: 0.38, height: 0.07, length: 0.56, chamferRadius: 0.035), acc, simd_float3(0, 0.43, 0.08)))

        // Bumpers.
        for z: Float in [-0.44, 0.44] {
            root.addChildNode(node(SCNBox(width: 0.44, height: 0.055, length: 0.06, chamferRadius: 0.027), rub, simd_float3(0, 0.12, z)))
        }
        // Big round headlights and tail lights.
        for x: Float in [-0.15, 0.15] {
            let h = node(SCNSphere(radius: 0.04), Vehicles.lightMaterial(UIColor(hex: 0xFFF6C8)), simd_float3(x, 0.2, -0.435))
            h.simdScale = simd_float3(1, 1, 0.5)
            root.addChildNode(h)
            root.addChildNode(node(SCNBox(width: 0.05, height: 0.07, length: 0.02, chamferRadius: 0.01),
                                   Vehicles.lightMaterial(Theme.pink), simd_float3(x * 1.2, 0.2, 0.44)))
        }
        // Chunky wheels with accent hubcaps.
        for x: Float in [-0.22, 0.22] {
            for z: Float in [-0.26, 0.27] {
                wheel(simd_float3(x, 0.115, z), radius: 0.115, tyre: rub, hub: acc).forEach(root.addChildNode)
            }
        }
        return root
    }

    // MARK: Train — a round-nosed toy steam loco and one carriage

    static func train(accent tint: UIColor) -> SCNNode {
        let root = SCNNode()
        let body = body(), acc = accent(tint), rub = rubber(), glass = Vehicles.glassMaterial()

        // Loco chassis and big wheels.
        root.addChildNode(node(SCNBox(width: 0.3, height: 0.07, length: 0.56, chamferRadius: 0.03), rub, simd_float3(0, 0.12, -0.2)))
        for x: Float in [-0.16, 0.16] {
            for z: Float in [-0.34, -0.1] {
                root.addChildNode(discWheel(simd_float3(x, 0.095, z), radius: 0.095, width: 0.06, rim: rub, face: body))
            }
        }
        // Round-nosed boiler.
        let boiler = node(SCNCapsule(capRadius: 0.13, height: 0.5), body, simd_float3(0, 0.28, -0.22))
        boiler.eulerAngles.x = .pi / 2
        root.addChildNode(boiler)
        root.addChildNode(node(SCNSphere(radius: 0.035), Vehicles.lightMaterial(UIColor(hex: 0xFFF6C8)), simd_float3(0, 0.3, -0.47)))
        // Flared funnel (accent) and a steam dome.
        let cone = SCNCone(topRadius: 0.075, bottomRadius: 0.05, height: 0.16)
        root.addChildNode(node(cone, acc, simd_float3(0, 0.46, -0.34)))
        cone.materials = [acc, rub, acc]
        root.addChildNode(node(SCNSphere(radius: 0.06), body, simd_float3(0, 0.4, -0.16)))
        // Cab with windows and an accent roof.
        root.addChildNode(node(SCNBox(width: 0.32, height: 0.28, length: 0.2, chamferRadius: 0.06), body, simd_float3(0, 0.3, 0.0)))
        root.addChildNode(node(SCNBox(width: 0.326, height: 0.08, length: 0.12, chamferRadius: 0.03), glass, simd_float3(0, 0.36, 0.0)))
        root.addChildNode(archedRoof(width: 0.34, length: 0.22, material: acc, at: simd_float3(0, 0.435, -0.005)))

        // Coupling.
        root.addChildNode(node(SCNBox(width: 0.06, height: 0.04, length: 0.1, chamferRadius: 0.015), rub, simd_float3(0, 0.13, 0.15)))

        // Carriage.
        root.addChildNode(node(SCNBox(width: 0.27, height: 0.06, length: 0.3, chamferRadius: 0.025), rub, simd_float3(0, 0.11, 0.35)))
        for x: Float in [-0.15, 0.15] {
            for z: Float in [0.27, 0.43] {
                root.addChildNode(discWheel(simd_float3(x, 0.075, z), radius: 0.075, width: 0.05, rim: rub, face: body))
            }
        }
        root.addChildNode(node(SCNBox(width: 0.31, height: 0.24, length: 0.31, chamferRadius: 0.08), body, simd_float3(0, 0.27, 0.35)))
        root.addChildNode(node(SCNBox(width: 0.316, height: 0.08, length: 0.21, chamferRadius: 0.03), glass, simd_float3(0, 0.3, 0.35)))
        root.addChildNode(archedRoof(width: 0.34, length: 0.31, material: acc, at: simd_float3(0, 0.385, 0.35)))
        return root
    }

    // MARK: Boat — a chubby tugboat

    private static func hullPath(_ s: CGFloat) -> UIBezierPath {
        let p = UIBezierPath()
        let w = 0.25 * s
        p.move(to: CGPoint(x: 0, y: 0.48 * s))
        p.addQuadCurve(to: CGPoint(x: w, y: 0.12 * s), controlPoint: CGPoint(x: w, y: 0.44 * s))
        p.addLine(to: CGPoint(x: w, y: -0.28 * s))
        p.addQuadCurve(to: CGPoint(x: 0, y: -0.46 * s), controlPoint: CGPoint(x: w, y: -0.46 * s))
        p.addQuadCurve(to: CGPoint(x: -w, y: -0.28 * s), controlPoint: CGPoint(x: -w, y: -0.46 * s))
        p.addLine(to: CGPoint(x: -w, y: 0.12 * s))
        p.addQuadCurve(to: CGPoint(x: 0, y: 0.48 * s), controlPoint: CGPoint(x: -w, y: 0.44 * s))
        p.close()
        return p
    }

    static func tug(accent tint: UIColor) -> SCNNode {
        let root = SCNNode()
        let body = body(), acc = accent(tint), rub = rubber(), glass = Vehicles.glassMaterial()

        // Deep round hull with a fat accent fender around the gunwale.
        root.addChildNode(Vehicles.flatShape(hullPath(1.0), thickness: 0.23, material: body, position: simd_float3(0, 0.115, 0)))
        root.addChildNode(Vehicles.flatShape(hullPath(1.07), thickness: 0.065, material: acc, position: simd_float3(0, 0.15, 0)))

        // Lower cabin with portholes.
        root.addChildNode(node(SCNBox(width: 0.3, height: 0.16, length: 0.36, chamferRadius: 0.07), body, simd_float3(0, 0.3, -0.02)))
        for x: Float in [-0.15, 0.15] {
            for z: Float in [-0.1, 0.06] {
                let ph = node(SCNSphere(radius: 0.03), glass, simd_float3(x, 0.3, z))
                ph.simdScale = simd_float3(0.4, 1, 1)
                root.addChildNode(ph)
            }
        }
        // Wheelhouse with a glass band.
        root.addChildNode(node(SCNBox(width: 0.26, height: 0.15, length: 0.2, chamferRadius: 0.06), body, simd_float3(0, 0.44, -0.08)))
        root.addChildNode(node(SCNBox(width: 0.266, height: 0.06, length: 0.206, chamferRadius: 0.03), glass, simd_float3(0, 0.46, -0.08)))
        root.addChildNode(node(SCNBox(width: 0.3, height: 0.035, length: 0.24, chamferRadius: 0.017), body, simd_float3(0, 0.525, -0.08)))
        // Little mast with a masthead light.
        root.addChildNode(node(SCNCylinder(radius: 0.012, height: 0.12), body, simd_float3(0, 0.6, -0.12)))
        root.addChildNode(node(SCNSphere(radius: 0.022), Vehicles.lightMaterial(UIColor(hex: 0xFFF6C8)), simd_float3(0, 0.665, -0.12)))
        // Fat funnel: accent with a plum top.
        let funnel = SCNCylinder(radius: 0.07, height: 0.2)
        let f = node(funnel, acc, simd_float3(0, 0.44, 0.17))
        funnel.materials = [acc, rub, rub]
        root.addChildNode(f)
        return root
    }
}
