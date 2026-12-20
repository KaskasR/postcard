import SceneKit
import UIKit
import simd
import TripCore

/// "Origami": folded-paper vehicles. Every model is a handful of flat, faceted triangles with
/// per-face normals, so the lights pick out each fold the way they would on real paper.
/// Paper-white sheets with the route's accent on one or two folds.
/// Local space: nose points to -Z, up is +Y, overall length ≈ 1.
enum PaperVehicles {
    static func make(_ transport: Transport, accent: UIColor) -> SCNNode {
        let mats = Materials(accent: accent)
        switch transport {
        case .flight: return plane(mats)
        case .drive: return car(mats)
        case .train: return train(mats)
        case .boat: return boat(mats)
        }
    }

    // MARK: Materials

    /// Indices into `Materials.all`, used to tag each facet.
    private enum M: Int { case paper = 0, shade, accent, ink, lamp, tail }

    private struct Materials {
        let all: [SCNMaterial]
        init(accent: UIColor) {
            // Matte versions of the shared materials: paper isn't glossy.
            let paper = Vehicles.bodyMaterial()
            paper.diffuse.contents = UIColor(red: 0.98, green: 0.965, blue: 0.95, alpha: 1)
            paper.metalness.contents = 0.0
            paper.roughness.contents = 0.85
            paper.emission.contents = UIColor(white: 0.15, alpha: 1)

            let shade = Vehicles.bodyMaterial()   // the "inside" of a fold
            shade.diffuse.contents = UIColor(red: 0.86, green: 0.83, blue: 0.9, alpha: 1)
            shade.metalness.contents = 0.0
            shade.roughness.contents = 0.9
            shade.emission.contents = UIColor(white: 0.11, alpha: 1)

            let acc = Vehicles.accentMaterial(accent)
            acc.metalness.contents = 0.0
            acc.roughness.contents = 0.8

            let ink = Vehicles.glassMaterial()   // windows and wheels: dark plum paper
            ink.diffuse.contents = UIColor(hex: 0x433456)
            ink.metalness.contents = 0.0
            ink.roughness.contents = 0.6
            ink.emission.contents = UIColor(hex: 0x120C18)
            all = [paper, shade, acc, ink, Vehicles.lightMaterial(UIColor(hex: 0xFFF6C8)), Vehicles.lightMaterial(Theme.pink)]
        }
    }

    // MARK: Flat-shaded mesh builder

    /// Collects triangles, each with its own normal (vertices are not shared), so every
    /// facet is lit flat like a folded plane of paper.
    private struct Mesh {
        private var verts: [SCNVector3] = []
        private var norms: [SCNVector3] = []
        private var groups: [[Int32]] = Array(repeating: [], count: 6)

        /// One-sided triangle, wound so its face points away from `inside`.
        mutating func tri(_ a: simd_float3, _ b: simd_float3, _ c: simd_float3, _ m: M, out inside: simd_float3) {
            let n = simd_cross(b - a, c - a)
            guard simd_length(n) > 1e-7 else { return }
            if simd_dot(n, (a + b + c) / 3 - inside) < 0 { add(a, c, b, -n, m) } else { add(a, b, c, n, m) }
        }

        mutating func quad(_ a: simd_float3, _ b: simd_float3, _ c: simd_float3, _ d: simd_float3, _ m: M, out inside: simd_float3) {
            tri(a, b, c, m, out: inside)
            tri(a, c, d, m, out: inside)
        }

        /// A thin sheet: both faces, the one facing away from `inside` gets `front`.
        mutating func sheet(_ a: simd_float3, _ b: simd_float3, _ c: simd_float3, front: M, back: M, out inside: simd_float3) {
            let n = simd_cross(b - a, c - a)
            guard simd_length(n) > 1e-7 else { return }
            let outward = simd_dot(n, (a + b + c) / 3 - inside) >= 0
            add(a, b, c, n, outward ? front : back)
            add(a, c, b, -n, outward ? back : front)
        }

        mutating func sheetQuad(_ a: simd_float3, _ b: simd_float3, _ c: simd_float3, _ d: simd_float3, front: M, back: M, out inside: simd_float3) {
            sheet(a, b, c, front: front, back: back, out: inside)
            sheet(a, c, d, front: front, back: back, out: inside)
        }

        /// Joins closed cross-section rings (same vertex count) into a faceted solid with end caps.
        /// `face(segment, edge)` picks the material of each side panel.
        mutating func loft(_ rings: [[simd_float3]], caps: (M, M) = (.paper, .paper), face: (Int, Int) -> M) {
            let k = rings[0].count
            func centre(_ r: [simd_float3]) -> simd_float3 { r.reduce(.zero, +) / Float(r.count) }
            for s in 0..<(rings.count - 1) {
                let r0 = rings[s], r1 = rings[s + 1]
                let inside = (centre(r0) + centre(r1)) / 2
                for e in 0..<k {
                    let f = (e + 1) % k
                    quad(r0[e], r0[f], r1[f], r1[e], face(s, e), out: inside)
                }
            }
            for (r, m, toward) in [(rings[0], caps.0, rings[1]), (rings[rings.count - 1], caps.1, rings[rings.count - 2])] {
                let c = centre(r), inside = (c + centre(toward)) / 2
                for e in 0..<k { tri(c, r[e], r[(e + 1) % k], m, out: inside) }
            }
        }

        /// A short prism with `sides` facets around the X axis (wheels).
        mutating func wheel(at p: simd_float3, radius r: Float, width w: Float, sides: Int = 6, _ m: M) {
            var a: [simd_float3] = [], b: [simd_float3] = []
            for i in 0..<sides {
                let t = Float(i) / Float(sides) * 2 * .pi + .pi / Float(sides)
                let y = cos(t) * r, z = sin(t) * r
                a.append(p + simd_float3(-w / 2, y, z)); b.append(p + simd_float3(w / 2, y, z))
            }
            for i in 0..<sides {
                let j = (i + 1) % sides
                quad(a[i], a[j], b[j], b[i], m, out: p)
                tri(a[0], a[i], a[j], m, out: p)
                tri(b[0], b[i], b[j], m, out: p)
            }
        }

        private mutating func add(_ a: simd_float3, _ b: simd_float3, _ c: simd_float3, _ n: simd_float3, _ m: M) {
            let base = Int32(verts.count), nn = SCNVector3(simd_normalize(n))
            for p in [a, b, c] { verts.append(SCNVector3(p)); norms.append(nn) }
            groups[m.rawValue] += [base, base + 1, base + 2]
        }

        func node(_ mats: Materials) -> SCNNode {
            var elements: [SCNGeometryElement] = [], used: [SCNMaterial] = []
            for (i, idx) in groups.enumerated() where !idx.isEmpty {
                elements.append(SCNGeometryElement(indices: idx, primitiveType: .triangles))
                used.append(mats.all[i])
            }
            let g = SCNGeometry(sources: [SCNGeometrySource(vertices: verts), SCNGeometrySource(normals: norms)],
                                elements: elements)
            g.materials = used
            return SCNNode(geometry: g)
        }
    }

    // MARK: Plane — the classic folded dart

    private static func plane(_ mats: Materials) -> SCNNode {
        var m = Mesh()
        let nose = simd_float3(0, 0.02, -0.5)
        let root = simd_float3(0, 0.02, 0.5)          // tail end of the centre crease
        let keel = simd_float3(0, -0.14, 0.42)        // bottom corner of the keel fold
        for s: Float in [-1, 1] {
            let mid = simd_float3(s * 0.16, 0.07, 0.485)   // wing fold on the trailing edge
            let tip = simd_float3(s * 0.43, 0.15, 0.43)     // wingtip, angled up
            let above = simd_float3(0, -1, 0)
            m.sheet(nose, root, mid, front: .paper, back: .shade, out: above)
            m.sheet(nose, mid, tip, front: .paper, back: .shade, out: above)
            // Coloured inner flap lying on the wing beside the crease.
            let lift = simd_float3(0, 0.004, 0)
            m.sheet(nose + lift, simd_float3(s * 0.006, 0.026, 0.42), simd_float3(s * 0.125, 0.068, 0.42),
                    front: .accent, back: .shade, out: above)
            // Keel: the body folded down under the crease.
            m.sheet(nose, simd_float3(s * 0.008, 0.02, 0.5), keel, front: .paper, back: .shade,
                    out: simd_float3(-s, 0, 0))
        }
        return wrap(m.node(mats))
    }

    // MARK: Car — faceted hatchback

    private static func car(_ mats: Materials) -> SCNNode {
        var m = Mesh()
        // Hexagonal cross-sections: bottom, shoulder (belt line), roof edge.
        func ring(_ z: Float, wb: Float, yb: Float, ws: Float, ys: Float, wt: Float, yt: Float) -> [simd_float3] {
            [simd_float3(-wb, yb, z), simd_float3(wb, yb, z), simd_float3(ws, ys, z),
             simd_float3(wt, yt, z), simd_float3(-wt, yt, z), simd_float3(-ws, ys, z)]
        }
        let rings = [
            ring(-0.5, wb: 0.19, yb: 0.07, ws: 0.21, ys: 0.16, wt: 0.17, yt: 0.19),
            ring(-0.42, wb: 0.24, yb: 0.05, ws: 0.265, ys: 0.2, wt: 0.21, yt: 0.245),
            ring(-0.14, wb: 0.25, yb: 0.05, ws: 0.28, ys: 0.22, wt: 0.22, yt: 0.27),
            ring(0.02, wb: 0.25, yb: 0.05, ws: 0.28, ys: 0.23, wt: 0.17, yt: 0.42),
            ring(0.26, wb: 0.25, yb: 0.05, ws: 0.28, ys: 0.23, wt: 0.17, yt: 0.42),
            ring(0.4, wb: 0.25, yb: 0.05, ws: 0.28, ys: 0.23, wt: 0.21, yt: 0.3),
            ring(0.5, wb: 0.23, yb: 0.07, ws: 0.26, ys: 0.2, wt: 0.2, yt: 0.27),
        ]
        m.loft(rings) { s, e in
            switch (s, e) {
            case (_, 0): return .shade
            case (2, 3), (4, 3): return .ink                  // windscreen, rear window
            case (3, 3): return .accent                       // roof
            case (2...4, 2), (2...4, 4): return .ink          // side windows
            default: return .paper
            }
        }
        // Lamps: small facets just proud of the front and back faces.
        for s: Float in [-1, 1] {
            let f: Float = -0.503, b: Float = 0.503
            m.quad(simd_float3(s * 0.07, 0.115, f), simd_float3(s * 0.16, 0.115, f), simd_float3(s * 0.17, 0.15, f),
                   simd_float3(s * 0.07, 0.15, f), .lamp, out: simd_float3(0, 0.13, 0))
            m.quad(simd_float3(s * 0.12, 0.15, b), simd_float3(s * 0.22, 0.15, b), simd_float3(s * 0.22, 0.19, b),
                   simd_float3(s * 0.12, 0.19, b), .tail, out: simd_float3(0, 0.17, 0))
        }
        for x: Float in [-0.25, 0.25] {
            for z: Float in [-0.29, 0.3] { m.wheel(at: simd_float3(x, 0.09, z), radius: 0.09, width: 0.07, .ink) }
        }
        return wrap(m.node(mats))
    }

    // MARK: Train — faceted bullet loco and one carriage

    private static func train(_ mats: Materials) -> SCNNode {
        var m = Mesh()
        // Cross-section: bottom, stripe low/high, shoulder, roof edge (10 corners).
        func ring(_ z: Float, wb: Float, yb: Float, ws: Float, y1: Float, y2: Float, ys: Float, wt: Float, yt: Float) -> [simd_float3] {
            [simd_float3(-wb, yb, z), simd_float3(wb, yb, z),
             simd_float3(ws, y1, z), simd_float3(ws, y2, z), simd_float3(ws, ys, z), simd_float3(wt, yt, z),
             simd_float3(-wt, yt, z), simd_float3(-ws, ys, z), simd_float3(-ws, y2, z), simd_float3(-ws, y1, z)]
        }
        func full(_ z: Float) -> [simd_float3] { ring(z, wb: 0.15, yb: 0.05, ws: 0.17, y1: 0.1, y2: 0.15, ys: 0.24, wt: 0.1, yt: 0.33) }
        let loco = [
            ring(-0.5, wb: 0.03, yb: 0.06, ws: 0.05, y1: 0.075, y2: 0.085, ys: 0.095, wt: 0.025, yt: 0.105),
            ring(-0.33, wb: 0.12, yb: 0.05, ws: 0.14, y1: 0.095, y2: 0.13, ys: 0.18, wt: 0.07, yt: 0.23),
            full(-0.14),
            full(0.1),
        ]
        m.loft(loco, caps: (.paper, .ink)) { s, e in
            switch (s, e) {
            case (_, 0): return .shade
            case (0, 4...6): return .accent                    // folded nose
            case (1, 4...6): return .ink                       // windscreen
            case (2, 4), (2, 6): return .accent                // livery on the roof bevels
            case (2, 3), (2, 7): return .ink                   // window band
            default: return .paper
            }
        }
        let carriage = [full(0.14), full(0.5)]
        m.loft(carriage, caps: (.ink, .paper)) { _, e in
            switch e {
            case 0: return .shade
            case 4, 6: return .accent
            case 3, 7: return .ink
            default: return .paper
            }
        }
        // Dark undercarriage so it sits on the rails.
        let under = [ring(-0.4, wb: 0.11, yb: 0, ws: 0.11, y1: 0.02, y2: 0.04, ys: 0.06, wt: 0.11, yt: 0.06),
                     ring(0.48, wb: 0.11, yb: 0, ws: 0.11, y1: 0.02, y2: 0.04, ys: 0.06, wt: 0.11, yt: 0.06)]
        m.loft(under, caps: (.ink, .ink)) { _, _ in .ink }
        return wrap(m.node(mats))
    }

    // MARK: Boat — the classic folded paper boat

    private static func boat(_ mats: Materials) -> SCNNode {
        var m = Mesh()
        let b1 = simd_float3(-0.07, 0.01, -0.24), b2 = simd_float3(0.07, 0.01, -0.24)
        let b3 = simd_float3(0.07, 0.01, 0.24), b4 = simd_float3(-0.07, 0.01, 0.24)
        let bow = simd_float3(0, 0.25, -0.5), stern = simd_float3(0, 0.22, 0.5)
        let l1 = simd_float3(-0.21, 0.18, -0.2), l2 = simd_float3(-0.21, 0.18, 0.2)
        let r1 = simd_float3(0.21, 0.18, -0.2), r2 = simd_float3(0.21, 0.18, 0.2)
        let c = simd_float3(0, 0.12, 0)
        m.sheetQuad(b1, b4, l2, l1, front: .paper, back: .paper, out: c)
        m.sheetQuad(b2, r1, r2, b3, front: .paper, back: .paper, out: c)
        m.sheet(b1, l1, bow, front: .paper, back: .paper, out: c)
        m.sheet(b2, bow, r1, front: .paper, back: .paper, out: c)
        m.sheet(b1, bow, b2, front: .paper, back: .paper, out: c)
        m.sheet(b4, stern, l2, front: .paper, back: .paper, out: c)
        m.sheet(b3, r2, stern, front: .paper, back: .paper, out: c)
        m.sheet(b4, b3, stern, front: .paper, back: .paper, out: c)
        m.sheetQuad(b1, b2, b3, b4, front: .shade, back: .shade, out: c)
        let lift = simd_float3(0, 0.07, 0)   // the pocket floor you see from above
        m.sheetQuad(b1 + lift, b2 + lift, b3 + lift, b4 + lift, front: .shade, back: .shade, out: c - simd_float3(0, 1, 0))
        // The sail: a triangle from the side, a diamond from above (four folded facets).
        let peak = simd_float3(0, 0.56, 0.0)
        let sail = simd_float3(0, 0.3, 0)
        let fore = simd_float3(0, 0.15, -0.31), aft = simd_float3(0, 0.15, 0.31)
        let left = simd_float3(-0.13, 0.15, 0), right = simd_float3(0.13, 0.15, 0)
        for (a, b) in [(fore, left), (left, aft), (aft, right), (right, fore)] { m.tri(a, b, peak, .accent, out: sail) }
        return wrap(m.node(mats))
    }

    private static func wrap(_ n: SCNNode) -> SCNNode {
        let root = SCNNode()
        root.addChildNode(n)
        return root
    }
}
