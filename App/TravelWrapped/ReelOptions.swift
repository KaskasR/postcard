import SwiftUI
import UIKit
import TripCore

/// Everything the user can customise about the video. Saved as one JSON blob so the
/// preview, the exporter and the Customise sheet always agree.
struct ReelOptions: Codable, Equatable, Sendable {
    var pace: Pace = .normal
    /// A polaroid of the stop pops up when you arrive.
    var showPhotos = true
    /// The little flip-date ticker that runs along with the trip.
    var showDate = true
    /// Repeat flights (and the way back) each get their own arc, like mult.dev. Ground
    /// trips never split: a repeat drive brightens the same road instead.
    var separateTrails = true
    /// Trace and flash a country's border the first time the video enters it.
    var countryGlow = true
    var vehicles: VehicleSet = .classic
    var palette: RoutePalette = .postcard

    enum Pace: String, Codable, CaseIterable, Identifiable, Sendable {
        case relaxed, normal, quick, rapid
        var id: String { rawValue }
        var title: String {
            switch self { case .relaxed: return "Relaxed"; case .normal: return "Normal"; case .quick: return "Quick"; case .rapid: return "Rapid" }
        }
        var symbol: String {
            switch self { case .relaxed: return "tortoise.fill"; case .normal: return "figure.walk"; case .quick: return "hare.fill"; case .rapid: return "bolt.fill" }
        }
        /// How much faster than the original (relaxed) timing.
        var speed: Double {
            switch self { case .relaxed: return 1.0; case .normal: return 1.35; case .quick: return 1.8; case .rapid: return 2.4 }
        }
    }

    static let storageKey = "reelOptions.v1"

    static var current: ReelOptions {
        get {
            guard let data = UserDefaults.standard.data(forKey: storageKey),
                  let o = try? JSONDecoder().decode(ReelOptions.self, from: data) else { return ReelOptions() }
            return o
        }
        set {
            if let data = try? JSONEncoder().encode(newValue) { UserDefaults.standard.set(data, forKey: storageKey) }
        }
    }

    init() {}

    /// How many times this path has been drawn before (0 = a fresh line). Flights with
    /// separate arcs on always get a fresh arc; everything else brightens one shared line.
    func repeatLevel(_ transport: Transport, trailIndex: Int) -> Int {
        transport == .flight && separateTrails ? 0 : min(trailIndex, 3)
    }

    // Tolerant decoding: options added later fall back to their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = ReelOptions.defaults
        pace = (try? c.decode(Pace.self, forKey: .pace)) ?? d.pace
        showPhotos = (try? c.decode(Bool.self, forKey: .showPhotos)) ?? d.showPhotos
        showDate = (try? c.decode(Bool.self, forKey: .showDate)) ?? d.showDate
        separateTrails = (try? c.decode(Bool.self, forKey: .separateTrails)) ?? d.separateTrails
        countryGlow = (try? c.decode(Bool.self, forKey: .countryGlow)) ?? d.countryGlow
        vehicles = (try? c.decode(VehicleSet.self, forKey: .vehicles)) ?? d.vehicles
        palette = (try? c.decode(RoutePalette.self, forKey: .palette)) ?? d.palette
    }

    private static let defaults: ReelOptions = { var o = ReelOptions(); o.pace = .normal; return o }()
}

// MARK: - Vehicle sets

/// Matching plane / car / train / boat models. Every set uses the app's soft, rounded,
/// white-and-accent look so it works with every palette and globe style.
enum VehicleSet: String, Codable, CaseIterable, Identifiable, Sendable {
    case classic, toy, paper, retro

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: return "Jetset"
        case .toy: return "Toybox"
        case .paper: return "Origami"
        case .retro: return "Vintage"
        }
    }

    var subtitle: String {
        switch self {
        case .classic: return "Sleek and modern"
        case .toy: return "Chunky and cute"
        case .paper: return "Folded paper"
        case .retro: return "Old-school charm"
        }
    }
}

// MARK: - Route palettes

/// Curated colour sets for the trails, vehicle accents, flags and glow. Each one is pastel
/// on dark, so it sits well on every globe style and next to the app's plum UI.
enum RoutePalette: String, Codable, CaseIterable, Identifiable, Sendable {
    case postcard, sunset, lagoon, aurora, mono

    var id: String { rawValue }

    var title: String {
        switch self {
        case .postcard: return "Postcard"
        case .sunset: return "Sunset"
        case .lagoon: return "Lagoon"
        case .aurora: return "Aurora"
        case .mono: return "Moonlight"
        }
    }

    /// (start, end) of a trail's gradient, per transport.
    func colors(for t: Transport) -> (UIColor, UIColor) {
        switch (self, t) {
        case (.postcard, .flight): return (Theme.lilac, Theme.pink)
        case (.postcard, .drive): return (Theme.lime, UIColor(hex: 0xF1FFB0))
        case (.postcard, .train): return (Theme.sky, UIColor(hex: 0xD8F1FF))
        case (.postcard, .boat): return (Theme.aqua, UIColor(hex: 0xD6FFF6))

        case (.sunset, .flight): return (UIColor(hex: 0xFF8FA3), UIColor(hex: 0xFFC27A))
        case (.sunset, .drive): return (UIColor(hex: 0xFFD36E), UIColor(hex: 0xFFF1B8))
        case (.sunset, .train): return (UIColor(hex: 0xFFA9C9), UIColor(hex: 0xFFE0EC))
        case (.sunset, .boat): return (UIColor(hex: 0xFFB59E), UIColor(hex: 0xFFE6DA))

        case (.lagoon, .flight): return (UIColor(hex: 0x7FD8FF), UIColor(hex: 0x9CF2E4))
        case (.lagoon, .drive): return (UIColor(hex: 0xA6F0B4), UIColor(hex: 0xE2FFD9))
        case (.lagoon, .train): return (UIColor(hex: 0x9FB8FF), UIColor(hex: 0xDCE6FF))
        case (.lagoon, .boat): return (UIColor(hex: 0x6FE3E0), UIColor(hex: 0xD2FFFB))

        case (.aurora, .flight): return (UIColor(hex: 0xB49CFF), UIColor(hex: 0x7CF5C8))
        case (.aurora, .drive): return (UIColor(hex: 0x8DF7A8), UIColor(hex: 0xE4FFB0))
        case (.aurora, .train): return (UIColor(hex: 0x8EC9FF), UIColor(hex: 0xC9A8FF))
        case (.aurora, .boat): return (UIColor(hex: 0x7CF5E4), UIColor(hex: 0xB49CFF))

        case (.mono, .flight): return (UIColor(white: 1, alpha: 1), UIColor(hex: 0xD9D2E6))
        case (.mono, .drive): return (UIColor(hex: 0xF4EFE6), UIColor(white: 1, alpha: 1))
        case (.mono, .train): return (UIColor(hex: 0xE6ECF4), UIColor(white: 1, alpha: 1))
        case (.mono, .boat): return (UIColor(hex: 0xE3F2F0), UIColor(white: 1, alpha: 1))
        }
    }

    /// A repeat over the same road (or the same arc, with separate arcs off) isn't a new
    /// line: the line just gets subtly brighter each time.
    func colors(for t: Transport, repeat level: Int) -> (UIColor, UIColor) {
        let (a, b) = colors(for: t)
        guard level > 0 else { return (a, b) }
        let k = CGFloat(min(level, 3)) * 0.14
        return (a.mixed(with: .white, k), b.mixed(with: .white, k))
    }

    /// The vehicle's accent (fin, roof, stripe): the trail's starting colour.
    func accent(for t: Transport) -> UIColor { colors(for: t).0 }

    /// Highlight used for the border trace and place dots.
    var glow: UIColor {
        switch self {
        case .postcard: return Theme.lilac
        case .sunset: return UIColor(hex: 0xFFB38A)
        case .lagoon: return UIColor(hex: 0x8FE9FF)
        case .aurora: return UIColor(hex: 0x9CF7D2)
        case .mono: return UIColor(white: 0.95, alpha: 1)
        }
    }

    /// Small preview swatch: the four transport colours.
    var swatch: [Color] { Transport.allCases.map { Color(colors(for: $0).0) } }
}
