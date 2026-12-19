// make_test_photos.swift
//
// Generates a deterministic, realistic fake camera roll for 2026 (owner lives in
// Cupertino, CA) as JPEGs with EXIF date/offset, GPS and TIFF make/model metadata.
//
// Usage:  swift tools/make_test_photos.swift <outdir>
//
// Writes IMG_0001.JPG ... in chronological (UTC) order plus manifest.csv.
// See tools/README.md for the scenario and the expected detection results.

import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - Deterministic RNG

struct SplitMix64 {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
    mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }
    mutating func range(_ lo: Double, _ hi: Double) -> Double { lo + (hi - lo) * unit() }
    mutating func int(_ lo: Int, _ hi: Int) -> Int { lo + Int(next() % UInt64(hi - lo + 1)) }
    mutating func chance(_ p: Double) -> Bool { unit() < p }
}

var rng = SplitMix64(state: 2026_0101)

// MARK: - Places

enum Shape { case sun, mountains, waves }

struct Place {
    let name: String
    let lat: Double
    let lon: Double
    let alt: Double
    let tz: String
    let shape: Shape
}

let LA_TZ = "America/Los_Angeles"
let cupertino = Place(name: "Cupertino", lat: 37.3230, lon: -122.0322, alt: 72, tz: LA_TZ, shape: .mountains)
let paloAlto = Place(name: "Palo Alto", lat: 37.4419, lon: -122.1430, alt: 9, tz: LA_TZ, shape: .sun)
let sanJose = Place(name: "San Jose", lat: 37.3382, lon: -121.8863, alt: 25, tz: LA_TZ, shape: .sun)
let sjcAirport = Place(name: "SJC Airport", lat: 37.3639, lon: -121.9289, alt: 19, tz: LA_TZ, shape: .sun)
let sfoAirport = Place(name: "SFO Airport", lat: 37.6213, lon: -122.3790, alt: 4, tz: LA_TZ, shape: .sun)
let sanFrancisco = Place(name: "San Francisco", lat: 37.7749, lon: -122.4194, alt: 16, tz: LA_TZ, shape: .waves)
let carmel = Place(name: "Carmel-by-the-Sea", lat: 36.5552, lon: -121.9233, alt: 20, tz: LA_TZ, shape: .waves)
let santaCruz = Place(name: "Santa Cruz", lat: 36.9741, lon: -122.0308, alt: 10, tz: LA_TZ, shape: .waves)
let newYork = Place(name: "New York", lat: 40.7128, lon: -74.0060, alt: 10, tz: "America/New_York", shape: .sun)
let inFlightUS = Place(name: "In flight", lat: 39.5, lon: -98.0, alt: 10900, tz: LA_TZ, shape: .sun)
let kettleman = Place(name: "Kettleman City", lat: 35.99, lon: -119.96, alt: 90, tz: LA_TZ, shape: .sun)
let lebec = Place(name: "Lebec", lat: 34.84, lon: -118.86, alt: 1080, tz: LA_TZ, shape: .mountains)
let losAngeles = Place(name: "Los Angeles", lat: 34.0522, lon: -118.2437, alt: 89, tz: LA_TZ, shape: .sun)
let santaMonica = Place(name: "Santa Monica", lat: 34.0195, lon: -118.4912, alt: 15, tz: LA_TZ, shape: .waves)
let honolulu = Place(name: "Honolulu", lat: 21.3069, lon: -157.8583, alt: 5, tz: "Pacific/Honolulu", shape: .waves)
let maui = Place(name: "Maui", lat: 20.7984, lon: -156.3319, alt: 300, tz: "Pacific/Honolulu", shape: .mountains)
let tokyo = Place(name: "Tokyo", lat: 35.6762, lon: 139.6503, alt: 40, tz: "Asia/Tokyo", shape: .sun)
let shinkansen1 = Place(name: "Shinkansen", lat: 35.1, lon: 138.0, alt: 30, tz: "Asia/Tokyo", shape: .mountains)
let shinkansen2 = Place(name: "Shinkansen", lat: 35.2, lon: 136.9, alt: 20, tz: "Asia/Tokyo", shape: .mountains)
let kyoto = Place(name: "Kyoto", lat: 35.0116, lon: 135.7681, alt: 50, tz: "Asia/Tokyo", shape: .mountains)
let osaka = Place(name: "Osaka", lat: 34.6937, lon: 135.5023, alt: 10, tz: "Asia/Tokyo", shape: .sun)
let kixAirport = Place(name: "Kansai Airport", lat: 34.4320, lon: 135.2304, alt: 5, tz: "Asia/Tokyo", shape: .waves)
let tahoe = Place(name: "Lake Tahoe", lat: 39.0968, lon: -120.0324, alt: 1900, tz: LA_TZ, shape: .mountains)
let paris = Place(name: "Paris", lat: 48.8566, lon: 2.3522, alt: 35, tz: "Europe/Paris", shape: .sun)
let mexicoCity = Place(name: "Mexico City", lat: 19.4326, lon: -99.1332, alt: 2240, tz: "America/Mexico_City", shape: .sun)

// MARK: - Shots

struct Device { let make: String; let model: String }
let ownerPhone = Device(make: "Apple", model: "iPhone 16")
let samsung = Device(make: "samsung", model: "SM-S928B")
let oldIPhone = Device(make: "Apple", model: "iPhone 13")

struct Shot {
    let place: Place
    let date: Date          // absolute instant
    let lat: Double
    let lon: Double
    let alt: Double
    let speedKmh: Double?
    let device: Device
    let tag: String         // scenario tag for the manifest
}

var shots: [Shot] = []

func tz(_ id: String) -> TimeZone { TimeZone(identifier: id)! }

func makeDate(_ m: Int, _ d: Int, _ hour: Int, _ minute: Int, _ second: Int = 0, tzID: String) -> Date {
    var cal = Calendar(identifier: .gregorian)
    cal.timeZone = tz(tzID)
    return cal.date(from: DateComponents(year: 2026, month: m, day: d, hour: hour, minute: minute, second: second))!
}

/// Random point within `km` of the place (uniform over the disc).
func jitter(_ p: Place, km: Double) -> (Double, Double) {
    let r = km * sqrt(rng.unit())
    let theta = rng.range(0, 2 * .pi)
    let dLat = (r * cos(theta)) / 111.0
    let dLon = (r * sin(theta)) / (111.0 * cos(p.lat * .pi / 180))
    return (p.lat + dLat, p.lon + dLon)
}

/// One photo at an exact local time.
func shot(_ p: Place, _ m: Int, _ d: Int, _ h: Int, _ mi: Int, speed: Double? = nil, jitterKm: Double = 3,
          device: Device = ownerPhone, tag: String = "", tzOverride: String? = nil) {
    let sec = rng.int(0, 59)
    let date = makeDate(m, d, h, mi, sec, tzID: tzOverride ?? p.tz)
    let (la, lo) = jitterKm > 0 ? jitter(p, km: jitterKm) : (p.lat, p.lon)
    let alt = p.alt + (p.alt > 5000 ? 0 : rng.range(-4, 12))
    shots.append(Shot(place: p, date: date, lat: la, lon: lo, alt: max(alt, 0), speedKmh: speed,
                      device: device, tag: tag))
}

/// `count` photos at random local times within [fromHour, toHour).
func burst(_ p: Place, _ m: Int, _ d: Int, from: Double, to: Double, count: Int, tag: String = "") {
    var minutes: [Int] = []
    for _ in 0..<count { minutes.append(Int(rng.range(from * 60, to * 60))) }
    for t in minutes.sorted() { shot(p, m, d, t / 60, t % 60, tag: tag) }
}

/// Typical day count: mostly 3-4, sometimes 2 or 5.
func dayCount() -> Int {
    let u = rng.unit()
    if u < 0.30 { return 2 }
    if u < 0.70 { return 3 }
    if u < 0.92 { return 4 }
    return 5
}

// MARK: - Scenario

typealias DayPlan = () -> Void
var special: [String: DayPlan] = [:]
func key(_ m: Int, _ d: Int) -> String { String(format: "%02d-%02d", m, d) }
func on(_ m: Int, _ d: Int, _ plan: @escaping DayPlan) { special[key(m, d)] = plan }

// Local outings (NOT travel)
for (m, d) in [(1, 24), (6, 13), (9, 5)] {
    on(m, d) {
        burst(cupertino, m, d, from: 8, to: 9.5, count: 1, tag: "local")
        burst(sanFrancisco, m, d, from: 11, to: 18, count: rng.int(3, 4), tag: "sf-daytrip")
        burst(cupertino, m, d, from: 20, to: 22, count: 1, tag: "local")
    }
}
on(5, 16) {
    burst(cupertino, 5, 16, from: 8, to: 9.5, count: 1, tag: "local")
    burst(carmel, 5, 16, from: 12, to: 21.5, count: 4, tag: "carmel-weekend")
}
on(5, 17) {
    burst(carmel, 5, 17, from: 8.5, to: 15, count: 4, tag: "carmel-weekend")
    burst(cupertino, 5, 17, from: 18.5, to: 21.5, count: 1, tag: "local")
}
on(8, 15) {
    burst(cupertino, 8, 15, from: 8, to: 9.5, count: 1, tag: "local")
    burst(santaCruz, 8, 15, from: 11, to: 18, count: 4, tag: "santacruz-daytrip")
    burst(cupertino, 8, 15, from: 19.5, to: 22, count: 1, tag: "local")
}

// Trip 1: New York by air, Feb 12-16
on(2, 12) {
    shot(cupertino, 2, 12, 8, 5, tag: "trip1-nyc")
    shot(sfoAirport, 2, 12, 9, 40, jitterKm: 0.5, tag: "trip1-nyc")
    shot(inFlightUS, 2, 12, 12, 30, speed: 850, jitterKm: 0, tag: "trip1-nyc")
    burst(newYork, 2, 12, from: 19.5, to: 22, count: 2, tag: "trip1-nyc")
}
for d in 13...15 { on(2, d) { burst(newYork, 2, d, from: 8.5, to: 22, count: rng.int(4, 6), tag: "trip1-nyc") } }
on(2, 16) {
    burst(newYork, 2, 16, from: 8, to: 10.5, count: 2, tag: "trip1-nyc")
    shot(cupertino, 2, 16, 20, 45, tag: "trip1-nyc")
}

// Received photo: Mar 10, Paris, samsung. 14:00 Pacific (PDT; = 22:00 Paris local),
// sandwiched between the owner's own Cupertino photos.
on(3, 10) {
    shot(cupertino, 3, 10, 9, 12, tag: "local")
    shot(cupertino, 3, 10, 11, 48, tag: "local")
    shot(paris, 3, 10, 14, 0, jitterKm: 1, device: samsung, tag: "received-paris", tzOverride: LA_TZ)
    shot(cupertino, 3, 10, 16, 25, tag: "local")
    shot(cupertino, 3, 10, 19, 50, tag: "local")
}

// Trip 2: drive to Los Angeles, Apr 3-6
on(4, 3) {
    shot(cupertino, 4, 3, 8, 20, tag: "trip2-la")
    shot(kettleman, 4, 3, 11, 5, speed: 105, jitterKm: 0.5, tag: "trip2-la")
    shot(lebec, 4, 3, 12, 50, speed: 104, jitterKm: 0.5, tag: "trip2-la")
    burst(losAngeles, 4, 3, from: 15, to: 22, count: 3, tag: "trip2-la")
}
on(4, 4) { burst(losAngeles, 4, 4, from: 9, to: 22, count: 5, tag: "trip2-la") }
on(4, 5) {
    burst(santaMonica, 4, 5, from: 10, to: 19, count: 4, tag: "trip2-la")
    burst(losAngeles, 4, 5, from: 20, to: 22, count: 1, tag: "trip2-la")
}
on(4, 6) {
    burst(losAngeles, 4, 6, from: 8, to: 10, count: 2, tag: "trip2-la")
    shot(cupertino, 4, 6, 18, 40, tag: "trip2-la")
}

// Trip 3: Honolulu + Maui, Jul 18-25
on(7, 18) {
    shot(cupertino, 7, 18, 8, 0, tag: "trip3-hawaii")
    shot(sfoAirport, 7, 18, 9, 30, jitterKm: 0.5, tag: "trip3-hawaii")
    burst(honolulu, 7, 18, from: 15, to: 21, count: 3, tag: "trip3-hawaii")
}
for d in 19...21 { on(7, d) { burst(honolulu, 7, d, from: 8, to: 21.5, count: rng.int(4, 6), tag: "trip3-hawaii") } }
on(7, 22) {
    burst(honolulu, 7, 22, from: 8, to: 9.5, count: 1, tag: "trip3-hawaii")
    burst(maui, 7, 22, from: 12, to: 21, count: 4, tag: "trip3-hawaii")
}
on(7, 23) {
    burst(maui, 7, 23, from: 8, to: 17, count: 4, tag: "trip3-hawaii")
    burst(honolulu, 7, 23, from: 19.5, to: 21.5, count: 1, tag: "trip3-hawaii")
}
on(7, 24) { burst(honolulu, 7, 24, from: 8.5, to: 21.5, count: 4, tag: "trip3-hawaii") }
on(7, 25) {
    burst(honolulu, 7, 25, from: 8, to: 9.5, count: 2, tag: "trip3-hawaii")
    shot(cupertino, 7, 25, 20, 30, tag: "trip3-hawaii")
}

// Doubtful: Aug 3, Mexico City, different iPhone, no owner photos within 12 h.
on(8, 3) {
    shot(mexicoCity, 8, 3, 14, 0, jitterKm: 1, device: oldIPhone, tag: "doubtful-mexicocity")
}

// Trip 4: Japan, Oct 8-20 (leave SFO Oct 7 PDT, land Tokyo Oct 8 JST)
on(10, 7) {
    burst(cupertino, 10, 7, from: 8, to: 9, count: 1, tag: "local")
    shot(sfoAirport, 10, 7, 10, 35, jitterKm: 0.5, tag: "local")
}
on(10, 8) { burst(tokyo, 10, 8, from: 15.5, to: 22, count: 3, tag: "trip4-japan") }
for d in 9...12 { on(10, d) { burst(tokyo, 10, d, from: 8.5, to: 22, count: rng.int(4, 6), tag: "trip4-japan") } }
on(10, 13) {
    burst(tokyo, 10, 13, from: 8, to: 9, count: 1, tag: "trip4-japan")
    shot(shinkansen1, 10, 13, 10, 12, speed: 280, jitterKm: 0.3, tag: "trip4-japan")
    shot(shinkansen2, 10, 13, 10, 52, speed: 278, jitterKm: 0.3, tag: "trip4-japan")
    burst(kyoto, 10, 13, from: 12.5, to: 21.5, count: 3, tag: "trip4-japan")
}
for d in 14...16 { on(10, d) { burst(kyoto, 10, d, from: 8, to: 21.5, count: rng.int(4, 6), tag: "trip4-japan") } }
for d in 17...19 { on(10, d) { burst(osaka, 10, d, from: 9, to: 22, count: rng.int(3, 5), tag: "trip4-japan") } }
on(10, 20) {
    burst(osaka, 10, 20, from: 8, to: 9.5, count: 1, tag: "trip4-japan")
    shot(kixAirport, 10, 20, 15, 10, jitterKm: 0.5, tag: "trip4-japan")
    // KIX 17:00 JST -> SFO ~10:30 PDT same calendar day
    burst(cupertino, 10, 20, from: 15, to: 21.5, count: 2, tag: "trip4-japan")
}

// Trip 5: drive to Lake Tahoe, Dec 12-15
on(12, 12) {
    shot(cupertino, 12, 12, 8, 15, tag: "trip5-tahoe")
    burst(tahoe, 12, 12, from: 13.5, to: 21, count: 3, tag: "trip5-tahoe")
}
for d in 13...14 { on(12, d) { burst(tahoe, 12, d, from: 8.5, to: 21, count: rng.int(4, 6), tag: "trip5-tahoe") } }
on(12, 15) {
    burst(tahoe, 12, 15, from: 8, to: 11, count: 2, tag: "trip5-tahoe")
    shot(cupertino, 12, 15, 18, 30, tag: "trip5-tahoe")
}

// Walk the year (up to yesterday, Dec 18). Ordinary days: skip ~25%, else 2-5 home-area photos.
var cal = Calendar(identifier: .gregorian)
cal.timeZone = tz(LA_TZ)
var day = makeDate(1, 1, 12, 0, tzID: LA_TZ)
let lastDay = makeDate(12, 18, 12, 0, tzID: LA_TZ)
while day <= lastDay {
    let c = cal.dateComponents([.month, .day], from: day)
    let m = c.month!, d = c.day!
    let skipRoll = rng.chance(0.25)   // always consume so special days don't shift the sequence
    if let plan = special[key(m, d)] {
        plan()
    } else if !skipRoll {
        let n = dayCount()
        if rng.chance(0.2) {
            // an errand in Palo Alto / San Jose: still the home area
            let other = rng.chance(0.5) ? paloAlto : sanJose
            burst(cupertino, m, d, from: 8, to: 12, count: 1, tag: "local")
            burst(other, m, d, from: 12, to: 18, count: max(1, n - 2), tag: "local")
            burst(cupertino, m, d, from: 18, to: 22, count: 1, tag: "local")
        } else {
            burst(cupertino, m, d, from: 8, to: 22, count: n, tag: "local")
        }
    }
    day = cal.date(byAdding: .day, value: 1, to: day)!
}

shots.sort { $0.date < $1.date }

// MARK: - Rendering

let W = 720, H = 960

func hsb(_ h: Double, _ s: Double, _ b: Double) -> CGColor {
    let hh = (h.truncatingRemainder(dividingBy: 1) + 1).truncatingRemainder(dividingBy: 1) * 6
    let i = Int(hh), f = hh - Double(i)
    let p = b * (1 - s), q = b * (1 - s * f), t = b * (1 - s * (1 - f))
    let (r, g, bl): (Double, Double, Double)
    switch i {
    case 0: (r, g, bl) = (b, t, p)
    case 1: (r, g, bl) = (q, b, p)
    case 2: (r, g, bl) = (p, b, t)
    case 3: (r, g, bl) = (p, q, b)
    case 4: (r, g, bl) = (t, p, b)
    default: (r, g, bl) = (b, p, q)
    }
    return CGColor(srgbRed: r, green: g, blue: bl, alpha: 1)
}

func placeHue(_ name: String) -> Double {
    var h: UInt64 = 1469598103934665603
    for b in name.utf8 { h = (h ^ UInt64(b)) &* 1099511628211 }
    return Double(h % 1000) / 1000
}

func drawText(_ ctx: CGContext, _ text: String, size: CGFloat, bold: Bool, centerY: CGFloat, alpha: CGFloat = 1) {
    var fontSize = size
    var line: CTLine
    var width: Double
    repeat {
        let font = CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, fontSize, nil)
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): CGColor(gray: 1, alpha: alpha),
        ]
        line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attrs))
        width = CTLineGetTypographicBounds(line, nil, nil, nil)
        fontSize -= 2
    } while width > Double(W) - 60 && fontSize > 10
    // soft shadow for legibility
    ctx.saveGState()
    ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 8, color: CGColor(gray: 0, alpha: 0.35))
    ctx.textPosition = CGPoint(x: (CGFloat(W) - CGFloat(width)) / 2, y: centerY)
    CTLineDraw(line, ctx)
    ctx.restoreGState()
}

func render(_ s: Shot, index: Int) -> CGImage {
    let ctx = CGContext(data: nil, width: W, height: H, bitsPerComponent: 8, bytesPerRow: 0,
                        space: CGColorSpace(name: CGColorSpace.sRGB)!,
                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
    let hue = placeHue(s.place.name) + Double(index % 7) * 0.012
    let top = hsb(hue, 0.55, 0.92)
    let bottom = hsb(hue + 0.12, 0.65, 0.55)
    let grad = CGGradient(colorsSpace: CGColorSpace(name: CGColorSpace.sRGB)!, colors: [bottom, top] as CFArray,
                          locations: [0, 1])!
    ctx.drawLinearGradient(grad, start: CGPoint(x: 0, y: 0), end: CGPoint(x: Double(W) * 0.3, y: Double(H)),
                           options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])

    // shape: preferred for the place most of the time, otherwise anything
    var local = SplitMix64(state: UInt64(index) &* 7919 &+ 17)
    let shapes: [Shape] = [.sun, .mountains, .waves]
    let shape = local.chance(0.65) ? s.place.shape : shapes[local.int(0, 2)]
    let white = { (a: CGFloat) in CGColor(gray: 1, alpha: a) }

    // a sun in most pictures
    let sunX = local.range(120, 600), sunY = local.range(560, 820), sunR = local.range(45, 95)
    ctx.setFillColor(white(0.35))
    ctx.fillEllipse(in: CGRect(x: sunX - sunR, y: sunY - sunR, width: sunR * 2, height: sunR * 2))
    if shape == .sun {
        ctx.setStrokeColor(white(0.25)); ctx.setLineWidth(6)
        for k in 0..<12 {
            let a = Double(k) * .pi / 6
            ctx.move(to: CGPoint(x: sunX + cos(a) * (sunR + 18), y: sunY + sin(a) * (sunR + 18)))
            ctx.addLine(to: CGPoint(x: sunX + cos(a) * (sunR + 45), y: sunY + sin(a) * (sunR + 45)))
        }
        ctx.strokePath()
    }
    switch shape {
    case .mountains:
        ctx.setFillColor(white(0.22))
        ctx.move(to: CGPoint(x: 0, y: 0))
        var x = 0.0
        ctx.addLine(to: CGPoint(x: 0, y: local.range(250, 380)))
        while x < Double(W) {
            x += local.range(90, 180)
            ctx.addLine(to: CGPoint(x: x - local.range(30, 60), y: local.range(330, 520)))
            ctx.addLine(to: CGPoint(x: x, y: local.range(220, 320)))
        }
        ctx.addLine(to: CGPoint(x: Double(W), y: 0))
        ctx.closePath(); ctx.fillPath()
    case .waves:
        for row in 0..<4 {
            ctx.setStrokeColor(white(0.18 + 0.06 * CGFloat(row))); ctx.setLineWidth(7)
            let baseY = 120.0 + Double(row) * 70, amp = local.range(12, 26), phase = local.range(0, 6)
            ctx.move(to: CGPoint(x: 0, y: baseY))
            for xi in stride(from: 0.0, through: Double(W), by: 12) {
                ctx.addLine(to: CGPoint(x: xi, y: baseY + amp * sin(xi / 55 + phase)))
            }
            ctx.strokePath()
        }
    case .sun:
        ctx.setFillColor(white(0.15))
        ctx.fill(CGRect(x: 0, y: 0, width: W, height: Int(local.range(140, 220))))
    }

    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = tz(s.place.tz)
    f.dateFormat = "EEE d MMM yyyy · HH:mm"
    drawText(ctx, s.place.name, size: 84, bold: true, centerY: 470)
    drawText(ctx, f.string(from: s.date), size: 32, bold: false, centerY: 410)
    let speedNote = s.speedKmh.map { String(format: " · %.0f km/h", $0) } ?? ""
    drawText(ctx, String(format: "IMG_%04d%@", index, speedNote), size: 22, bold: false, centerY: 60, alpha: 0.75)
    return ctx.makeImage()!
}

// MARK: - Metadata

func offsetString(_ zone: TimeZone, _ date: Date) -> String {
    let secs = zone.secondsFromGMT(for: date)
    let sign = secs < 0 ? "-" : "+"
    let a = abs(secs)
    return String(format: "%@%02d:%02d", sign, a / 3600, (a % 3600) / 60)
}

func fmt(_ pattern: String, _ zone: TimeZone, _ date: Date) -> String {
    let f = DateFormatter()
    f.locale = Locale(identifier: "en_US_POSIX")
    f.timeZone = zone
    f.dateFormat = pattern
    return f.string(from: date)
}

func properties(_ s: Shot) -> [CFString: Any] {
    let zone = tz(s.place.tz)
    let utc = TimeZone(identifier: "UTC")!
    let local = fmt("yyyy:MM:dd HH:mm:ss", zone, s.date)
    let off = offsetString(zone, s.date)
    let exif: [CFString: Any] = [
        kCGImagePropertyExifDateTimeOriginal: local,
        kCGImagePropertyExifDateTimeDigitized: local,
        kCGImagePropertyExifOffsetTimeOriginal: off,
        kCGImagePropertyExifOffsetTimeDigitized: off,
        kCGImagePropertyExifOffsetTime: off,
        kCGImagePropertyExifPixelXDimension: W,
        kCGImagePropertyExifPixelYDimension: H,
    ]
    var gps: [CFString: Any] = [
        kCGImagePropertyGPSLatitude: abs(s.lat),
        kCGImagePropertyGPSLatitudeRef: s.lat >= 0 ? "N" : "S",
        kCGImagePropertyGPSLongitude: abs(s.lon),
        kCGImagePropertyGPSLongitudeRef: s.lon >= 0 ? "E" : "W",
        kCGImagePropertyGPSAltitude: s.alt,
        kCGImagePropertyGPSAltitudeRef: 0,
        kCGImagePropertyGPSDateStamp: fmt("yyyy:MM:dd", utc, s.date),
        kCGImagePropertyGPSTimeStamp: fmt("HH:mm:ss", utc, s.date),
        kCGImagePropertyGPSHPositioningError: 5.0,
    ]
    if let v = s.speedKmh {
        gps[kCGImagePropertyGPSSpeed] = v
        gps[kCGImagePropertyGPSSpeedRef] = "K"
    }
    let tiff: [CFString: Any] = [
        kCGImagePropertyTIFFMake: s.device.make,
        kCGImagePropertyTIFFModel: s.device.model,
        kCGImagePropertyTIFFDateTime: local,
        kCGImagePropertyTIFFSoftware: s.device.make == "Apple" ? "26.0" : "S928BXXU1AXXX",
    ]
    return [
        kCGImagePropertyExifDictionary: exif,
        kCGImagePropertyGPSDictionary: gps,
        kCGImagePropertyTIFFDictionary: tiff,
        kCGImagePropertyOrientation: 1,
        kCGImageDestinationLossyCompressionQuality: 0.7,
    ]
}

// MARK: - Main

let args = CommandLine.arguments
guard args.count >= 2 else {
    FileHandle.standardError.write("usage: swift make_test_photos.swift <outdir>\n".data(using: .utf8)!)
    exit(2)
}
let outDir = URL(fileURLWithPath: args[1], isDirectory: true)
try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)

var manifest = "file,utc,local,offset,place,lat,lon,alt_m,speed_kmh,make,model,tag\n"
var totalBytes = 0
var maxBytes = 0
for (i, s) in shots.enumerated() {
    let idx = i + 1
    let name = String(format: "IMG_%04d.JPG", idx)
    let url = outDir.appendingPathComponent(name)
    let image = render(s, index: idx)
    guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil) else {
        fatalError("cannot create \(url.path)")
    }
    CGImageDestinationAddImage(dest, image, properties(s) as CFDictionary)
    guard CGImageDestinationFinalize(dest) else { fatalError("cannot write \(url.path)") }
    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    totalBytes += size
    maxBytes = max(maxBytes, size)
    let zone = tz(s.place.tz)
    manifest += [
        name,
        fmt("yyyy-MM-dd'T'HH:mm:ss'Z'", TimeZone(identifier: "UTC")!, s.date),
        fmt("yyyy-MM-dd HH:mm:ss", zone, s.date),
        offsetString(zone, s.date),
        "\"\(s.place.name)\"",
        String(format: "%.6f", s.lat), String(format: "%.6f", s.lon),
        String(format: "%.0f", s.alt),
        s.speedKmh.map { String(format: "%.0f", $0) } ?? "",
        s.device.make, "\"\(s.device.model)\"", s.tag,
    ].joined(separator: ",") + "\n"
}
try manifest.write(to: outDir.appendingPathComponent("manifest.csv"), atomically: true, encoding: .utf8)

var byTag: [String: Int] = [:]
for s in shots { byTag[s.tag, default: 0] += 1 }
print("Wrote \(shots.count) photos to \(outDir.path)  (total \(totalBytes / 1024) KB, largest \(maxBytes / 1024) KB)")
for (t, n) in byTag.sorted(by: { $0.key < $1.key }) { print("  \(t): \(n)") }
