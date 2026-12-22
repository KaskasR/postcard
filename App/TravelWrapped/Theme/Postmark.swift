import SwiftUI

// MARK: - Postmark icons
// Postcard's own line icons for the social features: one family, 24-point grid, 1.75 stroke,
// round caps and joins. SF Symbols stay for system chrome (chevrons, close).

struct PMIcon: View {
    enum Kind: CaseIterable { case postcard, stamp, passport, boardingPass, arrivals, wish, beenHere, save, invite, qr, homeBase, plane, safe, bell, reply, settings, friends, globe }
    let kind: Kind
    var size: CGFloat = 24
    var color: Color = .white
    var lineWidth: CGFloat? = nil
    var body: some View {
        PMShape(kind: kind)
            .stroke(color, style: StrokeStyle(lineWidth: lineWidth ?? (size >= 28 ? 2.0 : 1.75) * size / 24, lineCap: .round, lineJoin: .round))
            .frame(width: size, height: size)
            .accessibilityHidden(true)
    }
}

struct PMShape: Shape {
    let kind: PMIcon.Kind
    func path(in r: CGRect) -> Path {
        let s = r.width / 24
        var p = Path()
        func rr(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ c: CGFloat) {
            p.addRoundedRect(in: CGRect(x: x * s, y: y * s, width: w * s, height: h * s), cornerSize: CGSize(width: c * s, height: c * s), style: .continuous)
        }
        func m(_ x: CGFloat, _ y: CGFloat) { p.move(to: CGPoint(x: x * s, y: y * s)) }
        func l(_ x: CGFloat, _ y: CGFloat) { p.addLine(to: CGPoint(x: x * s, y: y * s)) }
        func q(_ x: CGFloat, _ y: CGFloat, _ cx: CGFloat, _ cy: CGFloat) { p.addQuadCurve(to: CGPoint(x: x * s, y: y * s), control: CGPoint(x: cx * s, y: cy * s)) }
        func circ(_ x: CGFloat, _ y: CGFloat, _ rad: CGFloat) { p.addEllipse(in: CGRect(x: (x - rad) * s, y: (y - rad) * s, width: rad * 2 * s, height: rad * 2 * s)) }
        func dot(_ x: CGFloat, _ y: CGFloat) { m(x, y); l(x + 0.01, y) }
        switch kind {
        case .postcard:
            rr(2.5, 5, 19, 14, 2.5); m(12, 8); l(12, 16); m(14.5, 12.5); l(19, 12.5); m(14.5, 15.5); l(18, 15.5); rr(15.5, 7.5, 3.5, 3, 0.8)
            m(5.5, 9); l(9.5, 9); m(5.5, 12); l(8.5, 12)
        case .stamp:
            rr(5, 4, 14, 16, 1.5); rr(8, 7.5, 8, 7, 1); m(9, 17); l(15, 17)
            for i in 0..<4 { dot(3, 6 + CGFloat(i) * 4); dot(21, 6 + CGFloat(i) * 4) }
        case .passport:
            rr(5, 2.5, 14, 19, 2.5); circ(12, 10, 3.2); m(8.8, 10); l(15.2, 10); m(9, 17); l(15, 17)
        case .boardingPass:
            m(4, 6); l(20, 6); l(20, 10); q(20, 14, 18, 12); l(20, 18); l(4, 18); l(4, 14); q(4, 10, 6, 12); l(4, 6)
            for y in stride(from: 8.0, through: 16.0, by: 2.7) { m(15, y); l(15, y + 0.6) }
            m(7, 10.5); l(12, 10.5); m(7, 13.5); l(10.5, 13.5)
        case .arrivals:
            m(3, 20); l(21, 20); m(5, 9); l(17, 14.5); q(19, 16, 19.5, 14); l(6, 12.5); m(9, 10.8); l(8, 6.5); m(13, 13); l(11, 17.2)
        case .wish:
            circ(12, 10, 3.5); m(12, 3); l(12, 4); m(5, 10); l(6, 10); m(18, 10); l(19, 10); m(7.2, 5.2); l(7.9, 5.9); m(16.8, 5.2); l(16.1, 5.9)
            m(3, 17); q(7.5, 17, 5.25, 15); q(12, 17, 9.75, 19); q(16.5, 17, 14.25, 15); q(21, 17, 18.75, 19)
        case .beenHere:
            m(12, 21.5); q(5, 10, 5, 13.5); q(12, 3, 5, 3.2); q(19, 10, 19, 3.2); q(12, 21.5, 19, 13.5); m(9.3, 10.2); l(11.2, 12); l(14.8, 8.4)
        case .save:
            m(7, 3.5); l(17, 3.5); q(18.5, 5, 18.5, 3.5); l(18.5, 20.5); l(12, 16.5); l(5.5, 20.5); l(5.5, 5); q(7, 3.5, 5.5, 3.5); circ(12, 8, 1.3)
        case .invite:
            rr(2.5, 6, 14, 11, 2); m(3, 7); l(9.5, 12); l(16, 7); m(19.5, 8); l(19.5, 14); m(16.5, 11); l(22.5, 11)
        case .qr:
            rr(3.5, 3.5, 6.5, 6.5, 1.5); rr(14, 3.5, 6.5, 6.5, 1.5); rr(3.5, 14, 6.5, 6.5, 1.5)
            m(14, 14); l(14, 16.5); m(17, 14); l(20.5, 14); m(17, 17.5); l(17, 20.5); m(20.5, 17.5); l(20.5, 20.5); dot(14, 20.5)
        case .homeBase:
            m(3.5, 11); l(12, 4); l(20.5, 11); m(6, 9.2); l(6, 19); q(7, 20, 6, 20); l(17, 20); q(18, 19, 18, 20); l(18, 9.2); circ(12, 14, 1.6)
        case .plane:
            m(21, 4); l(3, 11); l(10, 13.5); l(12.5, 21); l(21, 4); m(10, 13.5); l(15, 9)
        case .safe:
            m(12, 20); p.addCurve(to: CGPoint(x: 3 * s, y: 9 * s), control1: CGPoint(x: 6 * s, y: 16 * s), control2: CGPoint(x: 3 * s, y: 13 * s))
            q(12, 7.5, 5, 3); q(21, 9, 19, 3)
            p.addCurve(to: CGPoint(x: 12 * s, y: 20 * s), control1: CGPoint(x: 21 * s, y: 13 * s), control2: CGPoint(x: 18 * s, y: 16 * s))
            for i in 0..<3 { let y = 10 + CGFloat(i) * 2.4; m(14, y); l(18 - CGFloat(i), y) }
        case .bell:
            m(6, 16.5); l(6, 11); q(12, 4.5, 6, 4.5); q(18, 11, 18, 4.5); l(18, 16.5); m(4.5, 16.5); l(19.5, 16.5); m(10, 19.5); q(14, 19.5, 12, 21)
            m(12, 3); l(12, 4.5)
        case .reply:
            m(20.5, 11.5); q(12, 4, 20.5, 4); q(3.5, 11.5, 3.5, 4); q(8, 17.5, 3.5, 15.5); l(6.5, 20.5); l(10.5, 18.6); q(20.5, 11.5, 20.5, 19)
            dot(8.5, 11.5); dot(12, 11.5); dot(15.5, 11.5)
        case .settings:
            m(4, 7); l(20, 7); m(4, 17); l(20, 17); circ(9, 7, 2.3); circ(15, 17, 2.3)
        case .globe:
            circ(12, 12, 9); p.addEllipse(in: CGRect(x: 8 * s, y: 3 * s, width: 8 * s, height: 18 * s))
            m(3, 12); l(21, 12); m(5, 7.5); q(19, 7.5, 12, 9.3); m(5, 16.5); q(19, 16.5, 12, 14.7)
        case .friends:
            circ(9, 8.5, 3.3); m(3, 19.5); q(15, 19.5, 9, 12.5); circ(16.5, 9.5, 2.6); m(15.5, 14); q(21, 19, 20.5, 14)
        }
        return p
    }
}

// MARK: - Passport textures

/// Paper grain without image assets: seeded dots, drawn once.
struct PaperGrain: View {
    var tint: Color = .white
    var density = 0.012
    var seed: UInt64 = 7
    var body: some View {
        Canvas { ctx, size in
            var g = GrainRandom(seed: seed)
            let n = Int(size.width * size.height * density)
            for _ in 0..<n {
                let x = g.unit() * size.width, y = g.unit() * size.height
                ctx.fill(Path(CGRect(x: x, y: y, width: 1, height: 1)), with: .color(tint.opacity(0.03 + g.unit() * 0.05)))
            }
        }
        .drawingGroup()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

struct GrainRandom {
    var s: UInt64
    init(seed: UInt64) { s = seed }
    mutating func unit() -> Double {
        s &+= 0x9E3779B97F4A7C15
        var z = s
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return Double((z ^ (z >> 31)) >> 11) / Double(UInt64(1) << 53)
    }
}

/// Banknote-style rosette for the passport cover and data page.
struct Guilloche: Shape {
    var R: CGFloat = 1, r: CGFloat = 0.31, d: CGFloat = 0.55
    var loops = 3
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let c = CGPoint(x: rect.midX, y: rect.midY)
        let k = min(rect.width, rect.height) / 2 / (R - r + d)
        for j in 0..<loops {
            let ph = Double(j) * .pi / Double(loops * 6)
            for i in 0...900 {
                let t = Double(i) / 900 * 2 * .pi * 10 + ph
                let x = ((R - r) * cos(t) + d * cos((R - r) / r * t)) * k
                let y = ((R - r) * sin(t) - d * sin((R - r) / r * t)) * k
                let pt = CGPoint(x: c.x + x, y: c.y + y)
                if i == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
            }
        }
        return p
    }
}

/// Gentle wave bands across the top of a passport page.
struct WaveBand: Shape {
    var lines = 7
    func path(in rect: CGRect) -> Path {
        var p = Path()
        for j in 0..<lines {
            let y0 = rect.minY + CGFloat(j) * rect.height / CGFloat(max(lines - 1, 1))
            for i in 0...120 {
                let x = rect.minX + rect.width * CGFloat(i) / 120
                let y = y0 + sin(Double(i) / 120 * .pi * 6 + Double(j) * 0.6) * 3
                if i == 0 { p.move(to: CGPoint(x: x, y: y)) } else { p.addLine(to: CGPoint(x: x, y: y)) }
            }
        }
        return p
    }
}

/// A dotted perforation line (boarding pass stub, stamp pages).
struct Perforation: Shape {
    var spacing: CGFloat = 7
    var radius: CGFloat = 1.6
    var horizontal = false
    func path(in rect: CGRect) -> Path {
        var p = Path()
        var t = spacing / 2
        let length = horizontal ? rect.width : rect.height
        while t < length {
            let c = horizontal ? CGPoint(x: t, y: rect.midY) : CGPoint(x: rect.midX, y: t)
            p.addEllipse(in: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius))
            t += spacing
        }
        return p
    }
}

/// The decorative machine-readable lines at the foot of the passport page (made from the
/// username, never real document data).
enum MRZ {
    static func lines(handle: String, name: String, home: String, issued: Date) -> (String, String) {
        func clean(_ s: String) -> String {
            s.uppercased().map { ($0.isLetter && $0.isASCII) || $0.isNumber ? String($0) : "<" }.joined()
        }
        let n = clean(name.replacingOccurrences(of: " ", with: "<"))
        let homeCode = String(clean(home).prefix(3)).padding(toLength: 3, withPad: "<", startingAt: 0)
        let l1 = ("P<" + homeCode + n + "<<").padding(toLength: 44, withPad: "<", startingAt: 0)
        let f = DateFormatter(); f.dateFormat = "yyMMdd"; f.locale = Locale(identifier: "en_US_POSIX")
        let l2 = (String(clean(handle).prefix(9)).padding(toLength: 9, withPad: "<", startingAt: 0) + "0" + homeCode + f.string(from: issued) + "<<POSTCARD")
            .padding(toLength: 44, withPad: "<", startingAt: 0)
        return (l1, l2)
    }
}

// MARK: - Motion additions

extension Motion {
    static let thunk = Animation.spring(response: 0.28, dampingFraction: 0.55)
    static let flip = Animation.spring(response: 0.55, dampingFraction: 0.82)
    static let tick = Animation.snappy(duration: 0.35)
}

/// Spacing scale (4-point grid).
enum Space {
    static let xs: CGFloat = 4, s: CGFloat = 8, m: CGFloat = 12, l: CGFloat = 16, xl: CGFloat = 24, xxl: CGFloat = 32
}

extension Font {
    /// Uppercase field labels ("HOME BASE"): use with `.tracking(1.2)`.
    static let pcLabel = Font.system(.caption2, design: .rounded, weight: .bold)
    static func pcMono(_ size: CGFloat, weight: Font.Weight = .semibold) -> Font { .system(size: size, weight: weight, design: .monospaced) }
}

/// A stamp landing on paper: drops in big and tilted, settles with a thunk and a haptic.
struct StampLand: ViewModifier {
    let landed: Bool
    var tilt: Double = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content
            .scaleEffect(landed || reduceMotion ? 1 : 1.35)
            .rotationEffect(.degrees(landed || reduceMotion ? tilt : tilt - 14))
            .opacity(landed ? 1 : 0)
            .animation(reduceMotion ? Motion.appear : Motion.thunk, value: landed)
            .sensoryFeedback(.impact(weight: .heavy), trigger: landed) { _, new in new }
    }
}

extension View {
    func stampLand(_ landed: Bool, tilt: Double = 0) -> some View { modifier(StampLand(landed: landed, tilt: tilt)) }
}

/// Soft shimmer over loading placeholders. Static with Reduce Motion.
struct Shimmer: ViewModifier {
    @State private var phase: CGFloat = -1
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.overlay {
            if !reduceMotion {
                GeometryReader { g in
                    LinearGradient(colors: [.clear, .white.opacity(0.08), .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: g.size.width * 0.6)
                        .offset(x: phase * g.size.width)
                        .onAppear { withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1.4 } }
                }
                .mask(content)
                .allowsHitTesting(false)
            }
        }
    }
}

extension View {
    func shimmer() -> some View { modifier(Shimmer()) }
}
