import SwiftUI
import TripCore

/// The overlay on top of the globe: km counter, place labels pinned to the map, arrival
/// polaroid, the flip-date ticker and the finale card. One SwiftUI view used twice: live
/// over the preview, and rendered with `ImageRenderer` into every exported video frame, so
/// the video looks exactly like the preview. Every value is computed from `t` (no implicit
/// animations, which wouldn't survive frame-by-frame export).
/// Laid out on a 9:16 canvas; `u` scales everything from a 360-pt-wide design.
struct ReelHUD: View {
    let t: Double
    let director: ReelDirector
    let photos: [String: UIImage]
    var showsWatermark = true
    /// Small credit on the finale (e.g. "Maps © Apple" when close-up imagery was used).
    var credit: String?

    private var story: Story { director.story }

    var body: some View {
        let frame = story.frame(at: t)
        let overlay = director.overlay(at: t)
        GeometryReader { geo in
            let u = geo.size.width / 360
            let size = geo.size
            ZStack(alignment: .topLeading) {
                // Place dots and labels, glued to the globe.
                ForEach(overlay.dots) { d in dot(d, u: u).position(x: d.point.x * size.width, y: d.point.y * size.height) }
                ForEach(overlay.pins) { p in pin(p, u: u, size: size) }

                VStack(spacing: 0) {
                    if !frame.isOutro { counter(frame, u).padding(.top, size.height * 0.075) }
                    Spacer()
                    if let id = frame.photoID, let img = photos[id], frame.photoAlpha > 0 {
                        polaroid(img, date: frame.arrival, u: u)
                            .scaleEffect(0.82 + 0.18 * ReelDirector.spring(frame.photoAlpha * 0.6, from: 0))
                            .rotationEffect(.degrees(-4 - 3 * (1 - frame.photoAlpha)))
                            .opacity(frame.photoAlpha)
                            .padding(.bottom, size.height * 0.03)
                    }
                    if story.options.showDate, !frame.isOutro, let date = frame.date {
                        DateTicker(t: t, story: story, date: date, u: u)
                            .padding(.bottom, size.height * 0.022)
                    }
                    if showsWatermark {
                        Image("postcard-wordmark").renderingMode(.template).resizable().scaledToFit()
                            .frame(width: 64 * u).foregroundStyle(.white.opacity(0.75))
                            .padding(.bottom, size.height * 0.035)
                    }
                }
                .frame(width: size.width, height: size.height)

                if let id = story.cover, let img = photos[id], t < story.intro {
                    cover(img, u: u, alpha: Self.coverAlpha(t, intro: story.intro))
                        .frame(width: size.width, height: size.height)
                }

                if frame.isOutro {
                    finale(u).opacity(frame.outroAlpha)
                        .frame(width: size.width, height: size.height)
                    if let credit {
                        Text(credit).font(.system(size: 7 * u, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.45))
                            .frame(width: size.width, height: size.height, alignment: .bottom)
                            .padding(.bottom, size.height * 0.012)
                            .opacity(frame.outroAlpha)
                    }
                }
            }
            .frame(width: size.width, height: size.height)
        }
        .foregroundStyle(.white)
        .allowsHitTesting(false)
    }

    // MARK: Counter

    @ViewBuilder private func counter(_ frame: Story.Frame, _ u: CGFloat) -> some View {
        if frame.km > 0 {
            HStack(spacing: 6 * u) {
                if let tr = frame.transport {
                    Image(systemName: tr.symbol).font(.system(size: 13 * u, weight: .bold))
                        .foregroundStyle(Color(story.options.palette.accent(for: tr)))
                }
                Text("+\(frame.km.formatted()) km")
                    .font(.system(size: 19 * u, weight: .heavy, design: .rounded)).monospacedDigit()
            }
            .padding(.horizontal, 14 * u).padding(.vertical, 7 * u)
            .background(Capsule().fill(Color.pcInk.opacity(0.55)))
            .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.3), radius: 8 * u)
        }
    }

    // MARK: Pins

    private func dot(_ d: ReelDirector.Dot, u: CGFloat) -> some View {
        let r = 5.4 * u * CGFloat(d.scale)
        return Circle()
            .fill(d.isHome ? Color.pcLime : Color.white)
            .frame(width: r, height: r)
            .overlay(Circle().stroke(Color.black.opacity(0.4), lineWidth: 1 * u))
            .shadow(color: .black.opacity(0.35), radius: 2 * u)
            .opacity(d.alpha)
    }

    private func pin(_ p: ReelDirector.Pin, u: CGFloat, size: CGSize) -> some View {
        let h = 22.7 * u
        let w = ReelDirector.pillWidth(p) * size.width
        let gap = 5.3 * u + h / 2
        let above = p.point.y * size.height - gap - CGFloat(p.lift) * 3.3 * u
        let below = p.point.y * size.height + gap + CGFloat(p.lift) * 3.3 * u
        // Keep clear of the km counter at the top: slide under the dot instead.
        let crowded = CGFloat(smoothstep(Float(size.height * 0.165), Float(size.height * 0.125), Float(above)))
        let y = above + (below - above) * max(CGFloat(p.below), crowded)
        // Keep the pill inside the frame; the dot stays put.
        let margin = 14 * u
        let x = min(max(p.point.x * size.width, margin + w / 2), size.width - margin - w / 2)
        return HStack(spacing: 3.3 * u) {
            if !p.flag.isEmpty { Text(p.flag).font(.system(size: 12 * u)) }
            Text(p.text).font(.system(size: 12.7 * u, weight: .semibold, design: .rounded))
                .tracking(-0.07 * u).lineLimit(1).minimumScaleFactor(0.6)
        }
        .padding(.horizontal, 7.3 * u)
        .frame(height: h)
        .fixedSize()
        .background(Capsule().fill(Color.black.opacity(p.isPrimary ? 0.55 : 0.45)))
        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.35), radius: 4.7 * u, y: 1.3 * u)
        .scaleEffect(p.scale, anchor: p.below > 0.5 ? .top : .bottom)
        .opacity(p.alpha)
        .position(x: x, y: y)
    }

    // MARK: Polaroid

    private func polaroid(_ img: UIImage, date: Date?, u: CGFloat) -> some View {
        VStack(spacing: 6 * u) {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: 124 * u, height: 124 * u).clipped()
            if let date {
                Text(date.formatted(.dateTime.month(.abbreviated).day().year()))
                    .font(.custom("Noteworthy-Bold", size: 12 * u))
                    .foregroundStyle(Color(white: 0.25))
            }
        }
        .padding(.top, 7 * u).padding(.horizontal, 7 * u).padding(.bottom, 9 * u)
        .background(Color(white: 0.98))
        .shadow(color: .black.opacity(0.45), radius: 14 * u, y: 6 * u)
    }

    // MARK: Cover

    /// Fully shown, then fades out over the last part of the intro as the globe takes over.
    static func coverAlpha(_ t: Double, intro: Double) -> Double {
        let a = intro * 0.5, b = intro * 0.92
        return t <= a ? 1 : t >= b ? 0 : 1 - Story.ease((t - a) / (b - a))
    }

    private func cover(_ img: UIImage, u: CGFloat, alpha: Double) -> some View {
        VStack(spacing: 16 * u) {
            VStack(spacing: 8 * u) {
                Image(uiImage: img).resizable().scaledToFill()
                    .frame(width: 210 * u, height: 250 * u).clipped()
                Text(story.title).font(.custom("Noteworthy-Bold", size: 17 * u))
                    .foregroundStyle(Color(white: 0.22)).lineLimit(1).minimumScaleFactor(0.6)
                    .frame(width: 200 * u)
            }
            .padding(.top, 10 * u).padding(.horizontal, 10 * u).padding(.bottom, 12 * u)
            .background(Color(white: 0.98))
            .shadow(color: .black.opacity(0.5), radius: 18 * u, y: 8 * u)
            .rotationEffect(.degrees(-3))
        }
        .scaleEffect(0.92 + 0.08 * alpha)
        .offset(y: -12 * u * (1 - alpha))
        .opacity(alpha)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.black.opacity(0.35 * alpha))
    }

    // MARK: Finale

    private func finale(_ u: CGFloat) -> some View {
        VStack(spacing: 18 * u) {
            Image("postcard-mark").renderingMode(.template).resizable().scaledToFit()
                .frame(width: 54 * u).foregroundStyle(.white)
            Text(story.title)
                .font(.system(size: 30 * u, weight: .heavy, design: .rounded))
                .multilineTextAlignment(.center)
            let lines = story.statLines
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 10 * u), GridItem(.flexible(), spacing: 10 * u)], spacing: 10 * u) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    VStack(spacing: 2 * u) {
                        Text(line.value)
                            .font(.system(size: 26 * u, weight: .heavy, design: .rounded)).monospacedDigit()
                            .foregroundStyle(.pcAccent)
                            .lineLimit(1).minimumScaleFactor(0.5)
                        Text(line.label)
                            .font(.system(size: 11 * u, weight: .semibold, design: .rounded))
                            .foregroundStyle(Color.pcSecondary)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 12 * u)
                    .background(RoundedRectangle(cornerRadius: 16 * u, style: .continuous).fill(Color.white.opacity(0.06)))
                }
            }
        }
        .padding(22 * u)
        .background(RoundedRectangle(cornerRadius: 28 * u, style: .continuous).fill(Color.pcInk.opacity(0.86)))
        .overlay(RoundedRectangle(cornerRadius: 28 * u, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
        .padding(.horizontal, 30 * u)
        .scaleEffect(0.94 + 0.06 * story.frame(at: t).outroAlpha)
    }
}

// MARK: - Date ticker

/// A tiny split-flap departures board: [sun/moon dial] [14] [MAR] [2026]. Tiles flip when
/// their value changes, so days visibly tick by during a flight and roll on through a stay.
/// The dial's sun (or moon) rides across the horizon with the time of day.
struct DateTicker: View {
    let t: Double
    let story: Story
    let date: Date
    let u: CGFloat

    static let flipDuration = 0.24

    var body: some View {
        let flip = flipState()
        HStack(spacing: 3 * u) {
            Dial(date: date, u: u)
            FlapTile(old: flip.old.map { Self.day($0) }, new: Self.day(date), progress: flip.progress, width: 22, u: u)
            FlapTile(old: flip.old.map { Self.month($0) }, new: Self.month(date), progress: flip.progress, width: 32, u: u)
            FlapTile(old: flip.old.map { Self.year($0) }, new: Self.year(date), progress: flip.progress, width: 38, u: u)
        }
        .padding(.horizontal, 5 * u).padding(.vertical, 4 * u)
        .background(Capsule().fill(Color.pcInk.opacity(0.5)))
        .overlay(Capsule().stroke(Color.white.opacity(0.1), lineWidth: 1))
        .shadow(color: .black.opacity(0.3), radius: 6 * u)
    }

    /// The date shown just before the latest day change, and how far through its flip we are.
    private func flipState() -> (old: Date?, progress: Double) {
        let cal = Calendar.current
        guard let back = story.date(at: t - Self.flipDuration), !cal.isDate(back, inSameDayAs: date) else { return (nil, 1) }
        // Find when the day last changed.
        var lo = t - Self.flipDuration, hi = t
        for _ in 0..<12 {
            let mid = (lo + hi) / 2
            if let d = story.date(at: mid), cal.isDate(d, inSameDayAs: date) { hi = mid } else { lo = mid }
        }
        let old = story.date(at: lo)
        return (old, min(max((t - hi) / Self.flipDuration, 0), 1))
    }

    static func day(_ d: Date) -> String { String(Calendar.current.component(.day, from: d)) }
    static func month(_ d: Date) -> String { d.formatted(.dateTime.month(.abbreviated)).uppercased() }
    static func year(_ d: Date) -> String { String(Calendar.current.component(.year, from: d)) }
}

private struct FlapTile: View {
    let old: String?
    let new: String
    let progress: Double
    let width: CGFloat
    let u: CGFloat

    var body: some View {
        let h = 19 * u
        let flipping = old != nil && old != new && progress < 1
        ZStack {
            // Static halves: the new top, and the old bottom until the flap covers it.
            half(new, top: true, h: h)
            half(flipping && progress < 0.5 ? old! : new, top: false, h: h)
            if flipping {
                if progress < 0.5 {
                    half(old!, top: true, h: h)
                        .rotation3DEffect(.degrees(-90 * progress * 2), axis: (1, 0, 0), anchor: .bottom, perspective: 0.6)
                        .brightness(-0.25 * progress * 2)
                } else {
                    half(new, top: false, h: h)
                        .rotation3DEffect(.degrees(90 * (1 - progress) * 2), axis: (1, 0, 0), anchor: .top, perspective: 0.6)
                        .brightness(-0.25 * (1 - progress) * 2)
                }
            }
            Rectangle().fill(Color.black.opacity(0.45)).frame(height: 0.7 * u)
        }
        .frame(width: width * u, height: h)
    }

    private func half(_ text: String, top: Bool, h: CGFloat) -> some View {
        Text(text)
            .font(.system(size: 11.5 * u, weight: .heavy, design: .rounded)).monospacedDigit()
            .foregroundStyle(.white)
            .frame(width: width * u, height: h)
            .background(RoundedRectangle(cornerRadius: 3.5 * u, style: .continuous).fill(Color(white: 0.16)))
            .frame(width: width * u, height: h / 2, alignment: top ? .top : .bottom)
            .clipped()
            .frame(width: width * u, height: h, alignment: top ? .top : .bottom)
    }
}

/// Sun by day, moon by night, riding a little arc over the horizon.
private struct Dial: View {
    let date: Date
    let u: CGFloat

    var body: some View {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        let hour = Double(c.hour ?? 12) + Double(c.minute ?? 0) / 60
        let isDay = hour >= 6 && hour < 18
        let phase = isDay ? (hour - 6) / 12 : ((hour - 18 + 24).truncatingRemainder(dividingBy: 24)) / 12
        let angle = Double.pi * (1 - phase)
        let s = 19 * u
        let r = s * 0.3
        ZStack {
            Circle().fill(isDay ? Color(hex: 0x3B2F55) : Color(hex: 0x1B1530))
            Image(systemName: isDay ? "sun.max.fill" : "moon.fill")
                .font(.system(size: 7.5 * u, weight: .bold))
                .foregroundStyle(isDay ? Color(hex: 0xFFD66E) : Color.pcLilac)
                .offset(x: CGFloat(cos(angle)) * r, y: -CGFloat(sin(angle)) * r + 1.5 * u)
            Rectangle().fill(Color.white.opacity(0.3)).frame(width: s * 0.78, height: 0.7 * u).offset(y: 4.2 * u)
        }
        .frame(width: s, height: s)
        .clipShape(Circle())
    }
}

extension Color {
    init(hex: UInt32) { self.init(UIColor(hex: hex)) }
}
