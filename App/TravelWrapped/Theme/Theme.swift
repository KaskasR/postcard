import SwiftUI
import UIKit

/// Postcard's look: deep plum night, soft lilac and pink light, a lime highlight.
/// One palette for SwiftUI screens, the SceneKit globe and the burned-in video HUD.
enum Theme {
    // Backgrounds
    static let ink = UIColor(hex: 0x120C15)          // app background
    static let plum = UIColor(hex: 0x1E1522)         // cards
    static let plumRaised = UIColor(hex: 0x2A1F30)   // raised cards, chips
    static let plumGlow = UIColor(hex: 0x5A3A66)     // hero gradients
    // Accents
    static let lilac = UIColor(hex: 0xC9A8FF)
    static let pink = UIColor(hex: 0xFF9BCF)
    static let lime = UIColor(hex: 0xDDF56B)
    static let sky = UIColor(hex: 0x9EDBFF)
    static let aqua = UIColor(hex: 0x86EAD8)
    // Text
    static let textSecondary = UIColor(hex: 0xA99BB0)

    static func color(for transport: TransportKind) -> UIColor {
        switch transport {
        case .flight: return lilac
        case .drive: return lime
        case .train: return sky
        case .boat: return aqua
        }
    }

    enum TransportKind { case flight, drive, train, boat }
}

extension Color {
    static let pcInk = Color(Theme.ink)
    static let pcPlum = Color(Theme.plum)
    static let pcRaised = Color(Theme.plumRaised)
    static let pcGlow = Color(Theme.plumGlow)
    static let pcLilac = Color(Theme.lilac)
    static let pcPink = Color(Theme.pink)
    static let pcLime = Color(Theme.lime)
    static let pcSky = Color(Theme.sky)
    static let pcAqua = Color(Theme.aqua)
    static let pcSecondary = Color(Theme.textSecondary)
    static let pcStroke = Color.white.opacity(0.08)
}

extension UIColor {
    convenience init(hex: UInt32, alpha: CGFloat = 1) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: alpha)
    }
}

extension ShapeStyle where Self == LinearGradient {
    /// Lilac → pink, the signature Postcard gradient (buttons, flight arcs, highlights).
    static var pcAccent: LinearGradient {
        LinearGradient(colors: [.pcLilac, .pcPink], startPoint: .leading, endPoint: .trailing)
    }
}
