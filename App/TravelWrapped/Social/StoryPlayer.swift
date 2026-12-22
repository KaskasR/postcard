import SwiftUI

/// Friends' postcards as full-screen stories: one photo at a time with a little map of where
/// it was taken. Tap right/left to move, hold to pause, swipe down to close.
struct StoryPlayer: View {
    let startAuthor: UUID
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var authors: [(profile: Profile, postcards: [Postcard])] = []
    @State private var a = 0       // author
    @State private var c = 0       // postcard
    @State private var p = 0       // photo
    @State private var progress: Double = 0
    @State private var paused = false
    @State private var drag: CGFloat = 0
    @State private var replyText = ""
    @State private var showPicker = false
    @State private var burst = 0
    @FocusState private var replying: Bool

    private let perPhoto: Double = 4.5

    private var card: Postcard? {
        guard authors.indices.contains(a), authors[a].postcards.indices.contains(c) else { return nil }
        return authors[a].postcards[c]
    }
    private var live: Postcard? { card.flatMap { cur in social.feed.first { $0.id == cur.id } ?? cur } }
    private var photo: PostcardPhoto? { card.flatMap { $0.photos.indices.contains(p) ? $0.photos[p] : nil } }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if let card, let photo {
                RemotePhoto(path: photo.path, contentMode: .fit)
                    .background(Color.black)
                    .id(photo.id)
                    .transition(.opacity)
                    .ignoresSafeArea()
                    .accessibilityLabel("Photo \(p + 1) of \(card.photos.count)")
                LinearGradient(colors: [Color.black.opacity(0.6), .clear, .clear, Color.black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                    .ignoresSafeArea().allowsHitTesting(false)
                tapZones
                VStack(spacing: 0) {
                    top(card)
                    Spacer()
                    bottom(card, photo: photo)
                }
            } else {
                ProgressView().tint(.white)
            }
        }
        .foregroundStyle(.white)
        .offset(y: max(0, drag))
        .scaleEffect(1 - max(0, drag) / 3000)
        .gesture(DragGesture(minimumDistance: 20).onChanged { v in
            if v.translation.height > 0 { drag = v.translation.height; paused = true }
        }.onEnded { v in
            if v.translation.height > 140 { dismiss() } else { withAnimation(Motion.pop) { drag = 0 }; paused = false }
        })
        .statusBarHidden()
        .task { setup() }
        .task(id: "\(a)-\(c)-\(p)") { await tick() }
        .onChange(of: replying) { _, r in paused = r || showPicker }
        .onChange(of: showPicker) { _, s in paused = s || replying }
        .sensoryFeedback(.impact(weight: .light), trigger: burst)
    }

    // MARK: Layout

    private func top(_ card: Postcard) -> some View {
        VStack(spacing: 10) {
            HStack(spacing: 3) {
                ForEach(card.photos.indices, id: \.self) { i in
                    GeometryReader { g in
                        Capsule().fill(Color.white.opacity(0.3))
                            .overlay(alignment: .leading) {
                                Capsule().fill(Color.white).frame(width: g.size.width * (i < p ? 1 : i == p ? progress : 0))
                            }
                    }
                    .frame(height: 3)
                }
            }
            HStack(spacing: 10) {
                AvatarView(profile: authors[a].profile, size: 36)
                VStack(alignment: .leading, spacing: 1) {
                    Text(authors[a].profile.name).font(.system(.subheadline, design: .rounded, weight: .bold))
                    Text([card.title, card.createdAt.formatted(.relative(presentation: .named))].joined(separator: " · "))
                        .font(.caption).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                }
                Spacer()
                CircleIconButton(systemName: "xmark", size: 38) { dismiss() }
                    .accessibilityLabel("Close")
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 8)
    }

    private func bottom(_ card: Postcard, photo: PostcardPhoto) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .bottom, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    if p == 0, !card.caption.isEmpty {
                        Text(card.caption).font(.subheadline.weight(.medium)).lineLimit(4)
                    } else if !photo.caption.isEmpty {
                        Text(photo.caption).font(.subheadline.weight(.medium)).lineLimit(3)
                    }
                    if !card.place.isEmpty {
                        HStack(spacing: 4) {
                            PMIcon(kind: .beenHere, size: 13, color: .pcLime)
                            Text(card.place).font(.caption.weight(.bold))
                            Text("· " + photo.takenAt.formatted(.dateTime.weekday(.abbreviated).hour().minute())).font(.caption).foregroundStyle(.white.opacity(0.7))
                        }
                    }
                }
                Spacer(minLength: 0)
                if photo.coordinate != nil {
                    PostcardMiniMap(photos: [photo], tint: authors[a].profile.color.accent)
                        .id(photo.id)
                        .frame(width: 92, height: 92)
                        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.white.opacity(0.3), lineWidth: 1))
                        .accessibilityLabel("Where this photo was taken")
                }
            }
            if showPicker, let live {
                ReactionPicker(current: live.myReaction) { kind in
                    showPicker = false
                    if kind != nil { burst += 1 }
                    Task { await social.react(live, kind) }
                }
                .transition(.scale(scale: 0.6, anchor: .bottomLeading).combined(with: .opacity))
            }
            HStack(spacing: 10) {
                TextField("Reply to \(authors[a].profile.name.split(separator: " ").first.map(String.init) ?? "")…", text: $replyText)
                    .focused($replying)
                    .submitLabel(.send)
                    .onSubmit(sendReply)
                    .padding(.horizontal, 16).frame(height: 46)
                    .background(Capsule().stroke(Color.white.opacity(0.5), lineWidth: 1))
                Button { withAnimation(Motion.pop) { showPicker.toggle() } } label: {
                    ZStack {
                        ReactionGlyph(kind: live?.myReaction ?? .wish, selected: live?.myReaction != nil, size: 24)
                        ReactionBurst(tint: (live?.myReaction ?? .wish).tint, trigger: burst)
                    }
                    .frame(width: 46, height: 46)
                    .background(Circle().fill(Color.white.opacity(0.15)))
                }
                .accessibilityLabel("React")
            }
        }
        .padding(.horizontal, 14)
        .padding(.bottom, 10)
    }

    private var tapZones: some View {
        HStack(spacing: 0) {
            Color.clear.contentShape(Rectangle()).frame(maxWidth: .infinity)
                .onTapGesture { back() }
                .accessibilityLabel("Previous").accessibilityAddTraits(.isButton)
            Color.clear.contentShape(Rectangle()).frame(maxWidth: .infinity)
                .onTapGesture { next() }
                .accessibilityLabel("Next").accessibilityAddTraits(.isButton)
        }
        .padding(.top, 90).padding(.bottom, 170)
        .onLongPressGesture(minimumDuration: 0.25, perform: {}, onPressingChanged: { pressing in paused = pressing || replying || showPicker })
    }

    // MARK: Playback

    private func setup() {
        let list = social.bubbleFriends.map { ($0.profile, $0.postcards.sorted { $0.createdAt < $1.createdAt }) }
        authors = list
        a = list.firstIndex { $0.0.id == startAuthor } ?? 0
        // Start on the first postcard they haven't seen.
        if authors.indices.contains(a) { c = authors[a].postcards.firstIndex { !social.seen.contains($0.id) } ?? 0 }
        if authors.isEmpty { dismiss() }
    }

    private func tick() async {
        progress = 0
        if let card { social.markSeen(card) }
        let step = 0.05
        while progress < 1 {
            try? await Task.sleep(for: .seconds(step))
            if Task.isCancelled { return }
            if !paused { progress = min(1, progress + step / perPhoto) }
        }
        next()
    }

    private func next() {
        guard let card else { return }
        showPicker = false
        if p + 1 < card.photos.count { withAnimation(.easeOut(duration: 0.15)) { p += 1 } }
        else if c + 1 < authors[a].postcards.count { c += 1; p = 0 }
        else if a + 1 < authors.count { withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.25)) { a += 1; c = 0; p = 0 } }
        else { dismiss() }
    }

    private func back() {
        showPicker = false
        if p > 0 { p -= 1 }
        else if c > 0 { c -= 1; p = 0 }
        else if a > 0 { a -= 1; c = max(0, authors[a].postcards.count - 1); p = 0 }
        else { progress = 0 }
    }

    private func sendReply() {
        let body = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !body.isEmpty, let card else { return }
        replyText = ""
        replying = false
        Task {
            if await social.reply(card, body) != nil { social.toast = "Reply sent to \(authors[a].profile.name)" }
        }
    }
}
