import SwiftUI
import TripCore

/// Turn a trip into a real-looking postcard: photo + "Greetings from" on the front,
/// stamp, postmark and a handwritten note on the back. Flip it, pick the photo,
/// pick a style, then share both sides as one image.
struct PostcardMakerView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let summary: TripSummary

    enum Style: String, CaseIterable, Identifiable {
        case classic = "Classic", retro = "Retro", minimal = "Minimal"
        var id: String { rawValue }
    }

    @State private var photoIDs: [String] = []
    @State private var photoID: String?
    @State private var photo: UIImage?
    @State private var style: Style = .classic
    @State private var flipped = false
    @State private var message = ""
    @State private var to = "Future me"
    @State private var shareImage: UIImage?
    @FocusState private var editing: Bool

    private var place: String { summary.destinations.first.map { model.label($0) } ?? summary.title }
    private var flag: String { summary.flags.first ?? "🌍" }

    var body: some View {
        ZStack {
            PCBackground()
            ScrollView {
                VStack(spacing: 18) {
                    HStack {
                        Text("Postcard").font(.pcDisplay(26))
                        Spacer()
                        CircleIconButton(systemName: "xmark") { dismiss() }
                    }

                    card
                        .onTapGesture { flip() }

                    HStack(spacing: 8) {
                        Chip(title: "Front", systemImage: "photo", selected: !flipped) { if flipped { flip() } }
                        Chip(title: "Back", systemImage: "envelope", selected: flipped) { if !flipped { flip() } }
                        Spacer()
                        Text("Tap the card to flip").font(.caption).foregroundStyle(Color.pcSecondary)
                    }

                    if flipped { backControls } else { frontControls }

                    if let shareImage {
                        ShareLink(item: Image(uiImage: shareImage),
                                  preview: SharePreview("Postcard from \(place)", image: Image(uiImage: shareImage))) {
                            Label("Share postcard", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(PCAccentButtonStyle())
                    } else {
                        ProgressView().tint(.white).frame(height: 54)
                    }
                }
                .padding(20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .task { await setUp() }
        .onChange(of: photo) { renderShare() }
        .onChange(of: style) { renderShare() }
        .onChange(of: editing) { if !editing { renderShare() } }
    }

    // MARK: Card

    private var card: some View {
        ZStack {
            PostcardFront(photo: photo, place: place, flag: flag, style: style)
                .opacity(flipped ? 0 : 1)
            PostcardBack(place: place, flag: flag, date: summary.trip.start, message: message, to: to, km: summary.km)
                .rotation3DEffect(.degrees(180), axis: (0, 1, 0))
                .opacity(flipped ? 1 : 0)
        }
        .frame(width: PostcardFront.size.width, height: PostcardFront.size.height)
        .rotation3DEffect(.degrees(flipped ? 180 : 0), axis: (0, 1, 0), perspective: 0.5)
        .scaleEffect(cardScale)
        .frame(height: PostcardFront.size.height * cardScale)
        .shadow(color: .black.opacity(0.45), radius: 18, y: 10)
    }

    private var cardScale: CGFloat { min((UIScreen.main.bounds.width - 40) / PostcardFront.size.width, 1.2) }

    private func flip() {
        editing = false
        withAnimation(.spring(response: 0.6, dampingFraction: 0.8)) { flipped.toggle() }
    }

    // MARK: Controls

    private var frontControls: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionHeader(title: "Photo")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(photoIDs, id: \.self) { id in
                        Button { Task { await choose(id) } } label: {
                            LibraryPhoto(id: id, size: CGSize(width: 140, height: 140))
                                .frame(width: 70, height: 70)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .stroke(id == photoID ? Color.pcLime : .clear, lineWidth: 3))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            SectionHeader(title: "Style")
            HStack(spacing: 8) {
                ForEach(Style.allCases) { s in Chip(title: s.rawValue, selected: s == style) { style = s } }
            }
        }
    }

    private var backControls: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Your note")
            TextField("Write something…", text: $message, axis: .vertical)
                .lineLimit(3...5)
                .focused($editing)
                .padding(14).pcCard(radius: 18)
            SectionHeader(title: "To")
            TextField("Who's it for?", text: $to)
                .focused($editing)
                .padding(14).pcCard(radius: 18)
        }
    }

    // MARK: Data

    private func setUp() async {
        guard let tl = model.timeline else { return }
        let visits = summary.trip.visitIDs.compactMap { tl.visit($0) }.filter { $0.placeID != tl.homePlaceID }
        var ids: [String] = []
        for v in visits {
            // A spread of each stop's photos, not just the first few.
            let step = max(v.photoIDs.count / 8, 1)
            ids += stride(from: 0, to: v.photoIDs.count, by: step).map { v.photoIDs[$0] }
        }
        photoIDs = Array(ids.prefix(40))
        if message.isEmpty {
            let days = summary.trip.daysAway
            let where_ = summary.destinations.count > 1 ? summary.title.replacingOccurrences(of: " · ", with: ", ") : place
            message = "\(days) day\(days == 1 ? "" : "s") in \(where_). Wish you were here! \(summary.flags.joined())"
        }
        await choose(summary.heroPhotoID ?? photoIDs.first)
    }

    private func choose(_ id: String?) async {
        guard let id else { renderShare(); return }
        photoID = id
        photo = await PhotoLoader.shared.image(id: id, size: CGSize(width: 1200, height: 800))
    }

    /// Both sides, stacked, as one image.
    @MainActor private func renderShare() {
        let sheet = VStack(spacing: 24) {
            PostcardFront(photo: photo, place: place, flag: flag, style: style)
            PostcardBack(place: place, flag: flag, date: summary.trip.start, message: message, to: to, km: summary.km)
        }
        .padding(24)
        .background(Color.pcInk)
        let r = ImageRenderer(content: sheet)
        r.scale = 3
        shareImage = r.uiImage
    }
}

// MARK: - Front

struct PostcardFront: View {
    static let size = CGSize(width: 360, height: 240)
    let photo: UIImage?
    let place: String
    let flag: String
    let style: PostcardMakerView.Style

    var body: some View {
        ZStack {
            if let photo {
                Image(uiImage: photo).resizable().scaledToFill()
                    .frame(width: Self.size.width, height: Self.size.height).clipped()
            } else {
                LinearGradient.pcAccent
            }
            switch style {
            case .classic: classic
            case .retro: retro
            case .minimal: minimal
            }
        }
        .frame(width: Self.size.width, height: Self.size.height)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(.white, lineWidth: style == .classic ? 8 : 0))
    }

    private var classic: some View {
        VStack(spacing: -4) {
            Text("Greetings from").font(.custom("Noteworthy-Bold", size: 22)).foregroundStyle(.white)
                .shadow(color: .black.opacity(0.5), radius: 4)
            Text(place.uppercased())
                .font(.system(size: place.count > 10 ? 38 : 52, weight: .black, design: .rounded))
                .lineLimit(1).minimumScaleFactor(0.4)
                .foregroundStyle(LinearGradient(colors: [Color.pcLime, Color.pcPink], startPoint: .top, endPoint: .bottom))
                .shadow(color: Color.pcInk, radius: 0, x: 3, y: 3)
                .shadow(color: .black.opacity(0.4), radius: 8)
                .padding(.horizontal, 20)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(LinearGradient(colors: [.clear, Color.pcInk.opacity(0.35), .clear], startPoint: .top, endPoint: .bottom))
    }

    private var retro: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: [.clear, Color(red: 0.95, green: 0.45, blue: 0.2).opacity(0.35)], startPoint: .top, endPoint: .bottom)
                .blendMode(.multiply)
            VStack(alignment: .leading, spacing: 0) {
                Text("WISH YOU WERE IN").font(.system(size: 11, weight: .heavy, design: .serif)).tracking(3)
                Text(place).font(.system(size: 40, weight: .bold, design: .serif)).italic()
                    .lineLimit(1).minimumScaleFactor(0.5)
            }
            .foregroundStyle(Color(red: 1, green: 0.96, blue: 0.88))
            .shadow(color: .black.opacity(0.5), radius: 6)
            .padding(18)
        }
        .saturation(0.85)
    }

    private var minimal: some View {
        VStack {
            Spacer()
            HStack {
                Text("\(flag) \(place)").font(.system(size: 15, weight: .bold, design: .rounded))
                    .padding(.horizontal, 12).padding(.vertical, 7)
                    .background(Capsule().fill(.ultraThinMaterial))
                Spacer()
                HStack(spacing: 4) {
                    Image("postcard-mark").resizable().renderingMode(.template).scaledToFit().frame(height: 12)
                    Text("postcard.").font(.system(size: 12, weight: .heavy, design: .rounded))
                }
                .foregroundStyle(.white.opacity(0.9))
            }
            .padding(14)
        }
        .foregroundStyle(.white)
    }
}

// MARK: - Back

struct PostcardBack: View {
    let place: String
    let flag: String
    let date: Date
    let message: String
    let to: String
    let km: Double

    private let paper = Color(red: 0.97, green: 0.94, blue: 0.89)
    private let ink = Color(red: 0.2, green: 0.17, blue: 0.3)

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                Text(message.isEmpty ? " " : message)
                    .font(.custom("Noteworthy-Light", size: 15))
                    .foregroundStyle(ink)
                    .lineLimit(6)
                    .minimumScaleFactor(0.6)
                Spacer(minLength: 0)
                HStack(spacing: 4) {
                    Image("postcard-mark").resizable().renderingMode(.template).scaledToFit().frame(height: 10)
                    Text("postcard. · \(Int(km).formatted()) km").font(.system(size: 9, weight: .bold, design: .rounded))
                }
                .foregroundStyle(ink.opacity(0.45))
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            Rectangle().fill(ink.opacity(0.2)).frame(width: 1).padding(.vertical, 18)

            VStack(alignment: .trailing, spacing: 0) {
                ZStack(alignment: .topTrailing) {
                    postmark.offset(x: -42, y: 22)
                    stamp
                }
                Spacer()
                VStack(alignment: .leading, spacing: 12) {
                    addressLine(to)
                    addressLine("")
                    addressLine("")
                }
            }
            .padding(16)
            .frame(width: 170)
        }
        .frame(width: PostcardFront.size.width, height: PostcardFront.size.height)
        .background(paper)
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var stamp: some View {
        VStack(spacing: 2) {
            Text(flag).font(.system(size: 26))
            Text(place.uppercased()).font(.system(size: 7, weight: .heavy, design: .rounded)).lineLimit(1).minimumScaleFactor(0.5)
        }
        .foregroundStyle(ink)
        .frame(width: 54, height: 64)
        .background(Color.pcLilac.opacity(0.35))
        .overlay(Rectangle().stroke(paper, style: StrokeStyle(lineWidth: 4, dash: [3, 3])))
        .overlay(Rectangle().inset(by: 4).stroke(ink.opacity(0.3), lineWidth: 0.5))
    }

    private var postmark: some View {
        ZStack {
            Circle().stroke(ink.opacity(0.55), lineWidth: 1.5)
            Circle().inset(by: 5).stroke(ink.opacity(0.35), lineWidth: 0.8)
            VStack(spacing: 1) {
                Text(place.uppercased()).font(.system(size: 6, weight: .heavy, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.5)
                Text(date.formatted(.dateTime.day().month(.abbreviated)).uppercased())
                    .font(.system(size: 7, weight: .bold, design: .monospaced))
                Text(date.formatted(.dateTime.year()))
                    .font(.system(size: 7, weight: .bold, design: .monospaced))
            }
            .padding(8)
            .foregroundStyle(ink.opacity(0.6))
            // Wavy cancellation lines.
            VStack(spacing: 4) {
                ForEach(0..<4, id: \.self) { _ in Capsule().fill(ink.opacity(0.35)).frame(width: 46, height: 1.2) }
            }
            .offset(x: 40)
        }
        .frame(width: 52, height: 52)
        .rotationEffect(.degrees(-12))
    }

    private func addressLine(_ text: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(text.isEmpty ? " " : text).font(.custom("Noteworthy-Bold", size: 13)).foregroundStyle(ink).lineLimit(1)
            Rectangle().fill(ink.opacity(0.3)).frame(height: 1)
        }
    }
}
