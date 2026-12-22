import SwiftUI
import MapKit

// MARK: - Avatar

/// A person's photo, or their initials on their passport colour.
struct AvatarView: View {
    let profile: Profile?
    var size: CGFloat = 44
    var square = false
    var body: some View {
        let shape = AnyShape(square ? AnyShape(RoundedRectangle(cornerRadius: size * 0.16, style: .continuous)) : AnyShape(Circle()))
        ZStack {
            shape.fill(Color.white.opacity(0.06))
            shape.fill(profile?.color.color.opacity(0.9) ?? Color.pcRaised)
            Text(profile?.initials ?? "")
                .font(.system(size: size * 0.38, weight: .heavy, design: .rounded))
                .foregroundStyle(profile?.color.accent ?? .white)
            if let path = profile?.avatarPath, !path.hasPrefix("local:") {
                RemotePhoto(path: path).clipShape(shape)
            }
        }
        .frame(width: size, height: size)
        .clipShape(shape)
        .overlay(shape.stroke(Color.white.opacity(0.14), lineWidth: 1))
        .accessibilityLabel(profile?.name ?? "")
    }
}

/// A friend in the top row: a ring that glows when they've posted something you haven't seen.
struct StoryBubble: View {
    let profile: Profile?
    var title: String
    var unseen: Bool
    var isMe = false
    var hasPlus = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var spin = false

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .bottomTrailing) {
                AvatarView(profile: profile, size: 62)
                    .padding(5)
                    .background {
                        Circle()
                            .stroke(unseen ? AnyShapeStyle(AngularGradient(colors: [.pcLilac, .pcPink, .pcLime, .pcLilac], center: .center))
                                           : AnyShapeStyle(Color.pcStroke), lineWidth: unseen ? 3 : 1.5)
                            .rotationEffect(.degrees(spin ? 360 : 0))
                    }
                if hasPlus {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .heavy))
                        .foregroundStyle(Color.pcInk)
                        .frame(width: 24, height: 24)
                        .background(Circle().fill(Color.pcLime))
                        .overlay(Circle().stroke(Color.pcInk, lineWidth: 3))
                        .offset(x: 2, y: 2)
                }
            }
            Text(title)
                .font(.system(.caption, design: .rounded, weight: unseen ? .bold : .medium))
                .foregroundStyle(unseen || isMe ? .white : Color.pcSecondary)
                .lineLimit(1)
                .frame(width: 76)
        }
        .onAppear {
            guard unseen, !reduceMotion else { return }
            withAnimation(.linear(duration: 8).repeatForever(autoreverses: false)) { spin = true }
        }
    }
}

// MARK: - Reactions

struct ReactionGlyph: View {
    let kind: ReactionKind
    var selected = false
    var size: CGFloat = 22
    var body: some View {
        PMIcon(kind: kind.icon, size: size, color: selected ? kind.tint : Color.pcSecondary)
    }
}

/// The five reactions, shown when you press and hold the react button.
struct ReactionPicker: View {
    let current: ReactionKind?
    let pick: (ReactionKind?) -> Void
    @State private var shown = false
    var body: some View {
        HStack(spacing: 6) {
            ForEach(Array(ReactionKind.allCases.enumerated()), id: \.element) { i, kind in
                Button {
                    pick(current == kind ? nil : kind)
                } label: {
                    ReactionGlyph(kind: kind, selected: true, size: 24)
                        .frame(width: 46, height: 46)
                        .background(Circle().fill(current == kind ? kind.tint.opacity(0.22) : Color.pcRaised))
                }
                .buttonStyle(PressScaleStyle(scale: 0.88))
                .accessibilityLabel(kind.title)
                .scaleEffect(shown ? 1 : 0.4)
                .opacity(shown ? 1 : 0)
                .animation(Motion.pop.delay(Double(i) * 0.03), value: shown)
            }
        }
        .padding(8)
        .background(Capsule().fill(Color.pcPlum))
        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
        .shadow(color: .black.opacity(0.4), radius: 18, y: 8)
        .onAppear { shown = true }
    }
}

/// A small burst of dots when a reaction lands.
struct ReactionBurst: View {
    let tint: Color
    let trigger: Int
    @State private var go = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            ForEach(0..<6, id: \.self) { i in
                Circle().fill(tint).frame(width: 5, height: 5)
                    .offset(x: go ? cos(Double(i) * .pi / 3) * 20 : 0, y: go ? sin(Double(i) * .pi / 3) * 20 : 0)
                    .scaleEffect(go ? 0.2 : 1)
                    .opacity(go ? 0 : (trigger == 0 ? 0 : 1))
            }
        }
        .allowsHitTesting(false)
        .onChange(of: trigger) { _, _ in
            guard !reduceMotion else { return }
            go = false
            withAnimation(.easeOut(duration: 0.45)) { go = true }
        }
    }
}

// MARK: - Mini map

/// Where a postcard's photos were taken, on a small dark map.
struct PostcardMiniMap: View {
    let photos: [PostcardPhoto]
    var tint: Color = .pcLilac
    var interactive = false
    var body: some View {
        let pts = photos.compactMap { p in p.coordinate.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng) } }
        Map(initialPosition: .region(Self.region(pts)), interactionModes: interactive ? .all : []) {
            ForEach(Array(photos.enumerated()), id: \.element.id) { i, p in
                if let c = p.coordinate {
                    Annotation("", coordinate: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lng)) {
                        ZStack {
                            if !p.precise {
                                Circle().fill(tint.opacity(0.18)).frame(width: 34, height: 34)
                                    .overlay(Circle().stroke(tint.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3, 3])))
                            }
                            Circle().fill(tint).frame(width: 12, height: 12)
                                .overlay(Circle().stroke(Color.pcInk, lineWidth: 2.5))
                        }
                        .accessibilityHidden(true)
                    }
                }
            }
            if pts.count > 1 {
                MapPolyline(coordinates: pts).stroke(tint.opacity(0.55), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 5]))
            }
        }
        .mapStyle(.standard(elevation: .flat, pointsOfInterest: .excludingAll))
        .environment(\.colorScheme, .dark)
        .allowsHitTesting(interactive)
    }

    static func region(_ pts: [CLLocationCoordinate2D]) -> MKCoordinateRegion {
        guard let first = pts.first else {
            return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: 20, longitude: 0), span: MKCoordinateSpan(latitudeDelta: 120, longitudeDelta: 160))
        }
        var minLat = first.latitude, maxLat = first.latitude, minLng = first.longitude, maxLng = first.longitude
        for p in pts { minLat = min(minLat, p.latitude); maxLat = max(maxLat, p.latitude); minLng = min(minLng, p.longitude); maxLng = max(maxLng, p.longitude) }
        let span = MKCoordinateSpan(latitudeDelta: max(0.02, (maxLat - minLat) * 1.6), longitudeDelta: max(0.02, (maxLng - minLng) * 1.6))
        return MKCoordinateRegion(center: CLLocationCoordinate2D(latitude: (minLat + maxLat) / 2, longitude: (minLng + maxLng) / 2), span: span)
    }
}

// MARK: - Postcard card (feed)

struct PostcardCard: View {
    let postcard: Postcard
    let author: Profile?
    var onOpen: () -> Void
    var onAuthor: () -> Void
    var onReply: () -> Void
    var onMore: () -> Void
    @Environment(SocialStore.self) private var social
    @State private var page = 0
    @State private var picking = false
    @State private var burst = 0
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            photos
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    KindBadge(kind: postcard.kind)
                    Text(postcard.title).font(.system(.headline, design: .rounded, weight: .bold)).lineLimit(1)
                }
                if !postcard.caption.isEmpty {
                    Text(postcard.caption)
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(expanded ? nil : 2)
                        .onTapGesture { withAnimation(Motion.select) { expanded.toggle() } }
                }
            }
            .padding(.horizontal, 16)
            actions
        }
        .padding(.vertical, 14)
        .pcCard(radius: 28)
        .overlay(alignment: .bottomLeading) {
            if picking {
                ReactionPicker(current: postcard.myReaction) { kind in
                    picking = false
                    if kind != nil { burst += 1 }
                    Task { await social.react(postcard, kind) }
                }
                .padding(.leading, 10).padding(.bottom, 54)
                .transition(.scale(scale: 0.6, anchor: .bottomLeading).combined(with: .opacity))
            }
        }
        .animation(Motion.pop, value: picking)
        .sensoryFeedback(.selection, trigger: burst)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Button(action: onAuthor) {
                HStack(spacing: 10) {
                    AvatarView(profile: author, size: 38)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(author?.name ?? "Friend").font(.system(.subheadline, design: .rounded, weight: .bold))
                        Text([postcard.place, postcard.createdAt.formatted(.relative(presentation: .named))].filter { !$0.isEmpty }.joined(separator: " · "))
                            .font(.caption).foregroundStyle(Color.pcSecondary).lineLimit(1)
                    }
                }
            }
            .buttonStyle(.plain)
            .accessibilityHint("Opens \(author?.name ?? "their") passport")
            Spacer()
            Button(action: onMore) {
                Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold)).foregroundStyle(Color.pcSecondary)
                    .frame(width: 44, height: 44)
            }
            .accessibilityLabel("More options")
        }
        .padding(.leading, 16).padding(.trailing, 6)
    }

    private var photos: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $page) {
                ForEach(Array(postcard.photos.enumerated()), id: \.element.id) { i, p in
                    RemotePhoto(path: p.path).tag(i)
                        .accessibilityLabel("Photo \(i + 1) of \(postcard.photos.count) by \(author?.name ?? "a friend")")
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 380)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .onTapGesture(count: 2) {
                burst += 1
                Task { await social.react(postcard, postcard.myReaction ?? .wish) }
            }
            .onTapGesture(perform: onOpen)
            if postcard.photos.count > 1 {
                HStack(spacing: 5) {
                    ForEach(0..<min(postcard.photos.count, 10), id: \.self) { i in
                        Capsule().fill(i == page ? Color.white : Color.white.opacity(0.4))
                            .frame(width: i == page ? 16 : 6, height: 6)
                    }
                }
                .animation(Motion.select, value: page)
                .padding(.bottom, 12)
            }
        }
        .padding(.horizontal, 10)
    }

    private var actions: some View {
        HStack(spacing: 4) {
            Button {
                picking.toggle()
            } label: {
                HStack(spacing: 6) {
                    ZStack {
                        ReactionGlyph(kind: postcard.myReaction ?? .wish, selected: postcard.myReaction != nil)
                        ReactionBurst(tint: (postcard.myReaction ?? .wish).tint, trigger: burst)
                    }
                    if postcard.totalReactions > 0 {
                        Text("\(postcard.totalReactions)").font(.system(.subheadline, design: .rounded, weight: .bold)).monospacedDigit()
                            .contentTransition(.numericText(value: Double(postcard.totalReactions)))
                    }
                }
                .frame(minWidth: 44, minHeight: 44).padding(.horizontal, 6)
            }
            .buttonStyle(PressScaleStyle(scale: 0.9))
            .accessibilityLabel(postcard.myReaction.map { "Reacted \($0.title). Change reaction" } ?? "React to \(author?.name ?? "this")'s postcard")
            Button(action: onReply) {
                HStack(spacing: 6) {
                    PMIcon(kind: .reply, size: 22, color: Color.pcSecondary)
                    if postcard.replyCount > 0 {
                        Text("\(postcard.replyCount)").font(.system(.subheadline, design: .rounded, weight: .bold)).monospacedDigit()
                    }
                }
                .frame(minWidth: 44, minHeight: 44).padding(.horizontal, 6)
            }
            .buttonStyle(PressScaleStyle(scale: 0.9))
            .accessibilityLabel("Reply to \(author?.name ?? "this postcard")")
            Spacer()
            Button(action: onOpen) {
                HStack(spacing: 6) {
                    PMIcon(kind: .beenHere, size: 20, color: Color.pcSecondary)
                    Text("Map").font(.system(.subheadline, design: .rounded, weight: .semibold)).foregroundStyle(Color.pcSecondary)
                }
                .frame(minHeight: 44).padding(.horizontal, 10)
            }
            .buttonStyle(PressScaleStyle(scale: 0.9))
            .accessibilityLabel("Show on the map")
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
    }
}

struct KindBadge: View {
    let kind: PostcardKind
    var body: some View {
        Text(kind.title.uppercased())
            .font(.system(size: 10, weight: .heavy, design: .rounded)).tracking(1)
            .foregroundStyle(Color.pcInk)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(Capsule().fill(kind == .trip ? Color.pcLilac : kind == .week ? Color.pcLime : Color.pcSky))
    }
}

// MARK: - Toast

/// "Sent to 4 friends" pill that fades away by itself.
struct SocialToast: View {
    @Environment(SocialStore.self) private var social
    var body: some View {
        @Bindable var social = social
        VStack(spacing: 8) {
            if let text = social.toast {
                toast(text, icon: .postcard, tint: .pcLime)
                    .task(id: text) {
                        try? await Task.sleep(for: .seconds(2.6))
                        withAnimation(Motion.appear) { social.toast = nil }
                    }
            }
            if let err = social.lastError {
                toast(err, icon: .bell, tint: .pcPink)
                    .onTapGesture { social.lastError = nil }
                    .task(id: err) {
                        try? await Task.sleep(for: .seconds(4))
                        withAnimation(Motion.appear) { social.lastError = nil }
                    }
            }
        }
        .animation(Motion.pop, value: social.toast)
        .animation(Motion.pop, value: social.lastError)
    }

    private func toast(_ text: String, icon: PMIcon.Kind, tint: Color) -> some View {
        HStack(spacing: 10) {
            PMIcon(kind: icon, size: 18, color: tint)
            Text(text).font(.system(.subheadline, design: .rounded, weight: .semibold)).lineLimit(2)
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .pcGlass(radius: 22)
        .shadow(color: .black.opacity(0.35), radius: 18, y: 10)
        .padding(.horizontal, 24)
        .transition(.move(edge: .top).combined(with: .opacity))
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// Empty states share one look: a big icon, a line, and one action.
struct EmptyStateCard: View {
    let icon: PMIcon.Kind
    let title: String
    let text: String
    var action: (String, () -> Void)? = nil
    var secondary: (String, () -> Void)? = nil
    var body: some View {
        VStack(spacing: 14) {
            PMIcon(kind: icon, size: 40, color: .pcLilac)
                .frame(width: 84, height: 84)
                .background(Circle().fill(Color.pcRaised))
            Text(title).font(.system(.title3, design: .rounded, weight: .heavy)).multilineTextAlignment(.center)
            Text(text).font(.subheadline).foregroundStyle(Color.pcSecondary).multilineTextAlignment(.center)
            if let action {
                Button(action.0, action: action.1).buttonStyle(PCPrimaryButtonStyle()).padding(.top, 4)
            }
            if let secondary {
                Button(secondary.0, action: secondary.1).font(.system(.subheadline, design: .rounded, weight: .semibold)).foregroundStyle(Color.pcLilac)
            }
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .pcCard(radius: 28)
    }
}
