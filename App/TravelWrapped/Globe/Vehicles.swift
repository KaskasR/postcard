import SceneKit
import UIKit
import simd
import TripCore

/// Small 3D models built from SceneKit primitives, so they're crisp at any size and need
/// no asset files. All share one look: glossy white body, accent in the route's colour.
/// Local space: nose points to -Z, up is +Y, overall length ≈ 1.
enum Vehicles {
    static func bodyMaterial() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(white: 0.97, alpha: 1)
        m.metalness.contents = 0.15
        m.roughness.contents = 0.32
        m.emission.contents = UIColor(white: 0.18, alpha: 1)   // stays readable on the night side
        return m
    }

    static func accentMaterial(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.metalness.contents = 0.2
        m.roughness.contents = 0.3
        m.emission.contents = color.withAlphaComponent(1).blended(0.35)
        return m
    }

    static func glassMaterial() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(hex: 0x241A2E)
        m.metalness.contents = 0.6
        m.roughness.contents = 0.15
        return m
    }

    static func lightMaterial(_ color: UIColor) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = color
        m.emission.contents = color
        return m
    }

    static func node(_ g: SCNGeometry, _ m: SCNMaterial, _ pos: simd_float3 = .zero) -> SCNNode {
        g.materials = [m]
        let n = SCNNode(geometry: g)
        n.simdPosition = pos
        return n
    }

    // MARK: Plane

    static func plane(accent: UIColor = Theme.lilac) -> SCNNode {
        let root = SCNNode()
        let body = bodyMaterial(), acc = accentMaterial(accent)

        let fuselage = node(SCNCapsule(capRadius: 0.075, height: 1.0), body)
        fuselage.eulerAngles.x = .pi / 2
        fuselage.simdScale = simd_float3(1, 1, 0.92)
        root.addChildNode(fuselage)

        // Cockpit glass near the nose.
        let cockpit = node(SCNSphere(radius: 0.05), glassMaterial(), simd_float3(0, 0.04, -0.38))
        cockpit.simdScale = simd_float3(1, 0.55, 1.4)
        root.addChildNode(cockpit)

        // Swept main wing.
        let wing = UIBezierPath()
        wing.move(to: CGPoint(x: -0.56, y: -0.16))
        wing.addLine(to: CGPoint(x: -0.06, y: 0.12))
        wing.addLine(to: CGPoint(x: 0.06, y: 0.12))
        wing.addLine(to: CGPoint(x: 0.56, y: -0.16))
        wing.addLine(to: CGPoint(x: 0.56, y: -0.24))
        wing.addLine(to: CGPoint(x: 0.06, y: -0.1))
        wing.addLine(to: CGPoint(x: -0.06, y: -0.1))
        wing.addLine(to: CGPoint(x: -0.56, y: -0.24))
        wing.close()
        root.addChildNode(flatShape(wing, thickness: 0.022, material: body, position: simd_float3(0, -0.035, 0.02)))

        // Tail plane.
        let tail = UIBezierPath()
        tail.move(to: CGPoint(x: -0.22, y: -0.08))
        tail.addLine(to: CGPoint(x: -0.03, y: 0.05))
        tail.addLine(to: CGPoint(x: 0.03, y: 0.05))
        tail.addLine(to: CGPoint(x: 0.22, y: -0.08))
        tail.addLine(to: CGPoint(x: 0.22, y: -0.13))
        tail.addLine(to: CGPoint(x: -0.22, y: -0.13))
        tail.close()
        root.addChildNode(flatShape(tail, thickness: 0.016, material: body, position: simd_float3(0, 0.0, 0.42)))

        // Fin, in the accent colour.
        let fin = UIBezierPath()
        fin.move(to: CGPoint(x: 0, y: 0))
        fin.addLine(to: CGPoint(x: 0.17, y: 0))
        fin.addLine(to: CGPoint(x: 0.22, y: 0.27))
        fin.addLine(to: CGPoint(x: 0.12, y: 0.27))
        fin.close()
        let finShape = SCNShape(path: fin, extrusionDepth: 0.02)
        finShape.chamferRadius = 0.006
        let finNode = node(finShape, acc, simd_float3(0, 0.04, 0.27))
        finNode.eulerAngles.y = -.pi / 2
        root.addChildNode(finNode)

        // Engines.
        for x: Float in [-0.24, 0.24] {
            let e = node(SCNCapsule(capRadius: 0.038, height: 0.17), acc, simd_float3(x, -0.075, -0.06))
            e.eulerAngles.x = .pi / 2
            root.addChildNode(e)
        }
        return root
    }

    /// A planform path (x = span, y = forward) extruded thin and laid flat.
    static func flatShape(_ path: UIBezierPath, thickness: CGFloat, material: SCNMaterial, position: simd_float3) -> SCNNode {
        path.flatness = 0.002
        let shape = SCNShape(path: path, extrusionDepth: thickness)
        shape.chamferRadius = thickness * 0.35
        let n = node(shape, material, position)
        n.eulerAngles.x = -.pi / 2      // path y → -z (forward), extrusion → +y (thickness)
        return n
    }

    // MARK: Car

    static func car(accent: UIColor = Theme.lime) -> SCNNode {
        let root = SCNNode()
        let body = bodyMaterial(), acc = accentMaterial(accent)
        root.addChildNode(node(SCNBox(width: 0.48, height: 0.17, length: 1.0, chamferRadius: 0.075), body, simd_float3(0, 0.15, 0)))
        // Cabin with glass and a coloured roof.
        root.addChildNode(node(SCNBox(width: 0.4, height: 0.15, length: 0.5, chamferRadius: 0.06), glassMaterial(), simd_float3(0, 0.29, 0.06)))
        root.addChildNode(node(SCNBox(width: 0.36, height: 0.03, length: 0.36, chamferRadius: 0.015), acc, simd_float3(0, 0.37, 0.07)))
        // Side stripe.
        root.addChildNode(node(SCNBox(width: 0.49, height: 0.035, length: 0.8, chamferRadius: 0.01), acc, simd_float3(0, 0.16, 0)))
        // Wheels.
        let tire = SCNMaterial(); tire.lightingModel = .physicallyBased
        tire.diffuse.contents = UIColor(white: 0.08, alpha: 1); tire.roughness.contents = 0.8
        for x: Float in [-0.24, 0.24] {
            for z: Float in [-0.31, 0.31] {
                let w = node(SCNCylinder(radius: 0.095, height: 0.08), tire, simd_float3(x, 0.095, z))
                w.eulerAngles.z = .pi / 2
                root.addChildNode(w)
            }
        }
        // Lights.
        for x: Float in [-0.15, 0.15] {
            root.addChildNode(node(SCNBox(width: 0.09, height: 0.04, length: 0.02, chamferRadius: 0.01),
                                   lightMaterial(UIColor(hex: 0xFFF6C8)), simd_float3(x, 0.17, -0.5)))
            root.addChildNode(node(SCNBox(width: 0.09, height: 0.04, length: 0.02, chamferRadius: 0.01),
                                   lightMaterial(Theme.pink), simd_float3(x, 0.17, 0.5)))
        }
        return root
    }

    // MARK: Train

    static func train(accent: UIColor = Theme.sky) -> SCNNode {
        let root = SCNNode()
        let body = bodyMaterial(), acc = accentMaterial(accent)
        // Bullet-nosed front car plus one carriage.
        let nose = node(SCNCapsule(capRadius: 0.17, height: 1.1), body, simd_float3(0, 0.2, -0.25))
        nose.eulerAngles.x = .pi / 2
        nose.simdScale = simd_float3(1, 1, 1)
        root.addChildNode(nose)
        root.addChildNode(node(SCNBox(width: 0.34, height: 0.34, length: 0.7, chamferRadius: 0.12), body, simd_float3(0, 0.2, 0.55)))
        // Window band and stripe.
        root.addChildNode(node(SCNBox(width: 0.355, height: 0.07, length: 1.25, chamferRadius: 0.03), glassMaterial(), simd_float3(0, 0.27, 0.2)))
        root.addChildNode(node(SCNBox(width: 0.36, height: 0.035, length: 1.35, chamferRadius: 0.015), acc, simd_float3(0, 0.15, 0.2)))
        return root
    }

    // MARK: Boat

    static func boat(accent: UIColor = Theme.aqua) -> SCNNode {
        let root = SCNNode()
        let body = bodyMaterial(), acc = accentMaterial(accent)
        // Hull: a pointed planform extruded, sitting low in the water.
        let hull = UIBezierPath()
        hull.move(to: CGPoint(x: 0, y: 0.5))
        hull.addQuadCurve(to: CGPoint(x: 0.22, y: 0.05), controlPoint: CGPoint(x: 0.21, y: 0.33))
        hull.addLine(to: CGPoint(x: 0.2, y: -0.42))
        hull.addQuadCurve(to: CGPoint(x: -0.2, y: -0.42), controlPoint: CGPoint(x: 0, y: -0.5))
        hull.addLine(to: CGPoint(x: -0.22, y: 0.05))
        hull.addQuadCurve(to: CGPoint(x: 0, y: 0.5), controlPoint: CGPoint(x: -0.21, y: 0.33))
        hull.close()
        root.addChildNode(flatShape(hull, thickness: 0.16, material: body, position: simd_float3(0, 0.08, 0)))
        // Accent waterline band.
        root.addChildNode(flatShape(hull, thickness: 0.04, material: acc, position: simd_float3(0, 0.02, 0)))
        // Cabin and bridge.
        root.addChildNode(node(SCNBox(width: 0.28, height: 0.12, length: 0.42, chamferRadius: 0.04), body, simd_float3(0, 0.22, 0.05)))
        root.addChildNode(node(SCNBox(width: 0.29, height: 0.045, length: 0.36, chamferRadius: 0.02), glassMaterial(), simd_float3(0, 0.24, 0.05)))
        root.addChildNode(node(SCNBox(width: 0.2, height: 0.08, length: 0.18, chamferRadius: 0.03), body, simd_float3(0, 0.32, 0.12)))
        // Funnel in the accent colour.
        let funnel = node(SCNCylinder(radius: 0.045, height: 0.14), acc, simd_float3(0, 0.4, 0.2))
        root.addChildNode(funnel)
        return root
    }

    // MARK: Sets

    /// The model for a transport in the chosen set, tinted with the palette's accent.
    static func make(_ transport: Transport, set: VehicleSet, accent: UIColor) -> SCNNode {
        switch set {
        case .classic:
            switch transport {
            case .flight: return plane(accent: accent)
            case .drive: return car(accent: accent)
            case .train: return train(accent: accent)
            case .boat: return boat(accent: accent)
            }
        case .toy: return ToyVehicles.make(transport, accent: accent)
        case .paper: return PaperVehicles.make(transport, accent: accent)
        case .retro: return RetroVehicles.make(transport, accent: accent)
        }
    }

    // MARK: Shadow

    /// Soft round shadow laid on the ground under a vehicle; it's what sells "flying over".
    static func shadow() -> SCNNode {
        let plane = SCNPlane(width: 1, height: 1)
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = shadowImage
        m.writesToDepthBuffer = false
        m.isDoubleSided = true
        plane.firstMaterial = m
        let n = SCNNode(geometry: plane)
        n.renderingOrder = 5
        return n
    }

    private static let shadowImage: UIImage = {
        let size = CGSize(width: 128, height: 128)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                               colors: [UIColor(white: 0, alpha: 0.55).cgColor, UIColor(white: 0, alpha: 0).cgColor] as CFArray,
                               locations: [0, 1])!
            ctx.cgContext.drawRadialGradient(g, startCenter: CGPoint(x: 64, y: 64), startRadius: 0,
                                             endCenter: CGPoint(x: 64, y: 64), endRadius: 64, options: [])
        }
    }()
}

private extension UIColor {
    /// Same hue, scaled brightness (for subtle self-illumination).
    func blended(_ f: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: r * f, green: g * f, blue: b * f, alpha: 1)
    }
}
