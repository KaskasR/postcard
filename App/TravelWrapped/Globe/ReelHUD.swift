import SwiftUI
import TripCore

/// The overlay on top of the globe: km counter, place label, arrival polaroid, finale card.
/// One SwiftUI view used twice: live over the preview, and rendered with `ImageRenderer`
/// into every exported video frame, so the video looks exactly like the preview.
/// Laid out on a 9:16 canvas; `unit` scales everything from a 360-pt-wide design.
struct ReelHUD: View {
    let frame: Story.Frame
    let story: Story
    let photos: [String: UIImage]
    var showsWatermark = true

    var body: some View {
        GeometryReader { geo in
            let u = geo.size.width / 360
            ZStack {
                if !frame.isOutro {
                    VStack(spacing: 0) {
                        counter(u).padding(.top, geo.size.height * 0.075)
                        Spacer()
                        label(u).padding(.bottom, geo.size.height * 0.13)
                    }
                    if let id = frame.photoID, let img = photos[id] {
                        polaroid(img, u: u)
                            .scaleEffect(0.85 + 0.15 * frame.photoAlpha)
                            .opacity(frame.photoAlpha)
                            .offset(y: -geo.size.height * 0.08)
                    }
                } else {
                    finale(u).opacity(frame.outroAlpha)
                }
                if showsWatermark {
                    VStack {
                        Spacer()
                        Image("postcard-wordmark").renderingMode(.template).resizable().scaledToFit()
                            .frame(width: 64 * u).foregroundStyle(.white.opacity(0.75))
                            .padding(.bottom, geo.size.height * 0.035)
                    }
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
        }
        .foregroundStyle(.white)
        .allowsHitTesting(false)
    }

    @ViewBuilder private func counter(_ u: CGFloat) -> some View {
        if frame.km > 0 {
            HStack(spacing: 6 * u) {
                if let tr = frame.transport {
                    Image(systemName: tr.symbol).font(.system(size: 13 * u, weight: .bold))
                        .foregroundStyle(Color(Theme.color(for: tr.kind)))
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

    @ViewBuilder private func label(_ u: CGFloat) -> some View {
        if !frame.title.isEmpty && frame.titleAlpha > 0.001 {
            VStack(spacing: 2 * u) {
                Text(frame.title)
                    .font(.system(size: 30 * u, weight: .heavy, design: .rounded))
                    .lineLimit(1).minimumScaleFactor(0.5)
                if !frame.subtitle.isEmpty {
                    Text(frame.subtitle.uppercased())
                        .font(.system(size: 10.5 * u, weight: .bold, design: .rounded)).tracking(1.6 * u)
                        .foregroundStyle(Color.pcLilac)
                }
            }
            .padding(.horizontal, 22 * u).padding(.vertical, 12 * u)
            .background(RoundedRectangle(cornerRadius: 22 * u, style: .continuous).fill(Color.pcInk.opacity(0.6)))
            .overlay(RoundedRectangle(cornerRadius: 22 * u, style: .continuous).stroke(Color.white.opacity(0.12), lineWidth: 1))
            .shadow(color: .black.opacity(0.35), radius: 12 * u)
            .padding(.horizontal, 24 * u)
            .opacity(frame.titleAlpha)
            .offset(y: 8 * u * (1 - frame.titleAlpha))
        }
    }

    private func polaroid(_ img: UIImage, u: CGFloat) -> some View {
        VStack(spacing: 6 * u) {
            Image(uiImage: img).resizable().scaledToFill()
                .frame(width: 150 * u, height: 150 * u).clipped()
            if let d = frame.date {
                Text(d.formatted(.dateTime.month(.abbreviated).day().year()))
                    .font(.custom("Noteworthy-Bold", size: 13 * u))
                    .foregroundStyle(Color(white: 0.25))
            }
        }
        .padding(.top, 8 * u).padding(.horizontal, 8 * u).padding(.bottom, 10 * u)
        .background(Color(white: 0.98))
        .rotationEffect(.degrees(-4))
        .shadow(color: .black.opacity(0.45), radius: 14 * u, y: 6 * u)
    }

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
        .scaleEffect(0.94 + 0.06 * frame.outroAlpha)
    }
}
