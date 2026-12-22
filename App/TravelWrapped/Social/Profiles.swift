import SwiftUI
import MapKit

// MARK: - Passport data page

/// A profile drawn as the photo page of a passport: guilloche paper, the photo, typed fields
/// and the machine-readable lines at the bottom.
struct PassportDataPage: View {
    let profile: Profile
    var stats: [(String, String)] = []
    var compact = false

    var body: some View {
        let color = profile.color
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("POSTCARD · PASSPORT").font(.pcMono(10, weight: .bold)).tracking(2)
                Spacer()
                PMIcon(kind: .passport, size: 16, color: color.accent)
            }
            .foregroundStyle(color.accent)
            .padding(.bottom, 14)
            HStack(alignment: .top, spacing: 16) {
                AvatarView(profile: profile, size: compact ? 76 : 92, square: true)
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.white.opacity(0.25), lineWidth: 1))
                VStack(alignment: .leading, spacing: 8) {
                    field("Name", profile.name, big: true)
                    HStack(spacing: 18) {
                        field("Handle", "@" + profile.username)
                        if !profile.homeBase.isEmpty { field("Home base", profile.homeCode.isEmpty ? profile.homeBase : "\(profile.homeBase) · \(profile.homeCode)") }
                    }
                    if !profile.nextStop.isEmpty { field("Next stop", profile.nextStop) }
                }
                Spacer(minLength: 0)
            }
            if !profile.bio.isEmpty {
                Text(profile.bio).font(.subheadline).foregroundStyle(.white.opacity(0.9)).padding(.top, 14)
            }
            if !stats.isEmpty {
                HStack(spacing: 0) {
                    ForEach(Array(stats.enumerated()), id: \.offset) { i, s in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.0).font(.system(.title3, design: .rounded, weight: .heavy)).monospacedDigit()
                                .contentTransition(.numericText())
                            Text(s.1.uppercased()).font(.pcLabel).tracking(1).foregroundStyle(.white.opacity(0.6))
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .accessibilityElement(children: .combine)
                    }
                }
                .padding(.top, 16)
            }
            let mrz = MRZ.lines(handle: profile.username, name: profile.name, home: profile.homeCode, issued: profile.createdAt)
            VStack(alignment: .leading, spacing: 2) {
                Text(mrz.0)
                Text(mrz.1)
            }
            .font(.pcMono(compact ? 9 : 10.5, weight: .medium))
            .foregroundStyle(.white.opacity(0.45))
            .lineLimit(1)
            .minimumScaleFactor(0.6)
            .padding(.top, 16)
            .accessibilityHidden(true)
        }
        .padding(18)
        .foregroundStyle(.white)
        .background {
            ZStack {
                color.color
                Guilloche().stroke(color.accent.opacity(0.07), lineWidth: 0.6)
                PaperGrain(seed: UInt64(abs(profile.username.hashValue % 9999))).opacity(0.5)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.white.opacity(0.14), lineWidth: 1))
        .shadow(color: color.color.opacity(0.5), radius: 24, y: 12)
    }

    private func field(_ label: String, _ value: String, big: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label.uppercased()).font(.pcLabel).tracking(1).foregroundStyle(.white.opacity(0.55))
            Text(value).font(big ? .system(.title3, design: .rounded, weight: .heavy) : .system(.subheadline, design: .rounded, weight: .semibold))
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Postcard grid

/// Postcards as a tidy grid of tilted cards, newest first.
struct PostcardGrid: View {
    let postcards: [Postcard]
    var body: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 14) {
            ForEach(postcards) { p in
                NavigationLink(value: SocialRoute.postcard(p)) { PostcardTile(postcard: p) }
                    .buttonStyle(PressScaleStyle())
            }
        }
    }
}

struct PostcardTile: View {
    let postcard: Postcard
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Color.clear.aspectRatio(0.95, contentMode: .fit)
                .overlay(RemotePhoto(path: postcard.cover?.thumbPath))
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(alignment: .topLeading) { KindBadge(kind: postcard.kind).padding(8) }
                .overlay(alignment: .bottomTrailing) {
                    if postcard.photos.count > 1 {
                        Text("\(postcard.photos.count)").font(.system(size: 11, weight: .heavy, design: .rounded))
                            .padding(.horizontal, 7).padding(.vertical, 3).background(Capsule().fill(Color.black.opacity(0.55))).padding(8)
                    }
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(postcard.title).font(.system(.subheadline, design: .rounded, weight: .bold)).lineLimit(1)
                Text(postcard.startDate.pcRange(to: postcard.endDate)).font(.caption2).foregroundStyle(Color.pcSecondary).lineLimit(1)
            }
            .padding(.horizontal, 4).padding(.top, 8).padding(.bottom, 4)
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.pcPlum))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Color.pcStroke, lineWidth: 1))
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(postcard.kind.title): \(postcard.title), \(postcard.photos.count) photos")
    }
}

// MARK: - Friend profile

struct FriendProfileView: View {
    let profile: Profile
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var postcards: [Postcard] = []
    @State private var loading = true
    @State private var confirmRemove = false
    @State private var confirmBlock = false
    @State private var reporting = false
    @State private var requested = false

    private var isFriend: Bool { social.friends.contains { $0.id == profile.id } }
    private var isMe: Bool { profile.id == social.me?.id }

    var body: some View {
        ZStack {
            PCBackground(glow: profile.color.accent.opacity(0.6))
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    PassportDataPage(profile: profile, stats: [("\(postcards.count)", "postcards"),
                                                               ("\(Set(postcards.map(\.place).filter { !$0.isEmpty }).count)", "places")])
                    if !profile.favourites.isEmpty { favourites }
                    if !isFriend && !isMe {
                        Button(requested ? "Request sent" : "Add friend") {
                            Task { if await social.sendRequest(username: profile.username) != nil { requested = true } }
                        }
                        .buttonStyle(PCPrimaryButtonStyle()).disabled(requested)
                    }
                    SectionHeader(title: "Postcards")
                    if loading {
                        ProgressView().tint(.white).frame(maxWidth: .infinity).padding(30)
                    } else if postcards.isEmpty {
                        Text(isFriend || isMe ? "No postcards yet." : "Only friends can see \(profile.name)'s postcards.")
                            .font(.subheadline).foregroundStyle(Color.pcSecondary).frame(maxWidth: .infinity).padding(30).pcCard(radius: 20)
                    } else {
                        PostcardGrid(postcards: postcards)
                    }
                }
                .padding(16)
                .padding(.bottom, 100)
            }
        }
        .navigationTitle("@" + profile.username)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            if isFriend {
                Menu {
                    Button("Report \(profile.name)", systemImage: "flag") { reporting = true }
                    Button("Remove friend", systemImage: "person.badge.minus") { confirmRemove = true }
                    Button("Block", systemImage: "hand.raised", role: .destructive) { confirmBlock = true }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 16, weight: .bold)).frame(width: 44, height: 44)
                }
                .accessibilityLabel("More options")
            }
        }
        .confirmationDialog("Remove \(profile.name) as a friend?", isPresented: $confirmRemove, titleVisibility: .visible) {
            Button("Remove friend", role: .destructive) { Task { await social.removeFriend(profile); dismiss() } }
        } message: { Text("You'll stop seeing each other's postcards. They aren't told.") }
        .alert("Block \(profile.name)?", isPresented: $confirmBlock) {
            Button("Block", role: .destructive) { Task { await social.block(profile); dismiss() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("They won't see your postcards or find you, and you won't see theirs. They aren't told.") }
        .sheet(isPresented: $reporting) { ReportSheet(postcard: nil, user: profile).presentationDetents([.medium]) }
        .task {
            postcards = await social.postcards(of: profile.id)
            loading = false
        }
    }

    private var favourites: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("FAVOURITE PLACES").font(.pcLabel).tracking(1).foregroundStyle(Color.pcSecondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(profile.favourites) { f in
                        HStack(spacing: 8) {
                            PMIcon(kind: .stamp, size: 16, color: profile.color.accent)
                            Text(f.name).font(.system(.subheadline, design: .rounded, weight: .bold))
                            Text(f.countryCode).font(.pcMono(11)).foregroundStyle(Color.pcSecondary)
                        }
                        .padding(.horizontal, 12).padding(.vertical, 9).background(Capsule().fill(Color.pcRaised))
                    }
                }
            }
        }
    }
}

// MARK: - Postcard detail

struct PostcardDetailView: View {
    let postcard: Postcard
    /// A place to show first (opening a guide from search).
    var focusStop: UUID? = nil
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var selected: UUID?
    @State private var replies: [Reply] = []
    @State private var replyText = ""
    @State private var confirmDelete = false
    @State private var picking = false
    @State private var position: MapCameraPosition = .automatic
    @State private var stopSelected: UUID?
    @StateObject private var player = GuidePlayer()

    private var live: Postcard { social.feed.first { $0.id == postcard.id } ?? social.myPostcards.first { $0.id == postcard.id } ?? postcard }
    private var author: Profile? { social.profile(postcard.authorID) }
    private var isMine: Bool { postcard.authorID == social.me?.id }

    var body: some View {
        ZStack {
            PCBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    if live.isGuide {
                        GuideMap(postcard: live, selected: $stopSelected, position: $position)
                            .overlay(alignment: .bottomTrailing) { playButton }
                    } else {
                        map
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            KindBadge(kind: postcard.kind)
                            if live.isGuide {
                                Text("GUIDE · \(live.stops.count) PLACES").font(.pcLabel).tracking(1.1).foregroundStyle(Color.pcLime)
                            }
                            Text(postcard.startDate.pcRange(to: postcard.endDate)).font(.caption.weight(.semibold)).foregroundStyle(Color.pcSecondary)
                        }
                        Text(postcard.title).font(.pcDisplay(28))
                        if !postcard.caption.isEmpty { Text(postcard.caption).font(.body) }
                        if let author, !isMine {
                            NavigationLink(value: SocialRoute.friend(author)) {
                                HStack(spacing: 8) {
                                    AvatarView(profile: author, size: 28)
                                    Text(author.name).font(.system(.subheadline, design: .rounded, weight: .bold))
                                    Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.pcSecondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .padding(.top, 4)
                        }
                    }
                    if live.isGuide {
                        GuideStopsSection(postcard: live, selected: $stopSelected) { s in focus(s) }
                    } else {
                        photos
                    }
                    reactions
                    repliesSection
                }
                .padding(16)
                .padding(.bottom, 100)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .foregroundStyle(.white)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .toolbar {
            if isMine {
                Button(role: .destructive) { confirmDelete = true } label: { Image(systemName: "trash") }
                    .accessibilityLabel("Delete postcard")
            }
        }
        .confirmationDialog("Delete this postcard?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await social.delete(postcard); dismiss() } }
        } message: { Text("It's removed for everyone, photos included. This can't be undone.") }
        .task {
            social.markSeen(postcard)
            if live.isGuide { position = .around(live.stops) }
            if let focusStop, stopSelected == nil { try? await Task.sleep(for: .milliseconds(400)); stopSelected = focusStop }
            replies = await social.replies(postcard)
        }
        .onChange(of: stopSelected) { _, id in
            if let id, let s = live.stops.first(where: { $0.id == id }) { withAnimation(.easeInOut(duration: 1.1)) { position = .close(s) } }
        }
        .onDisappear { player.stop() }
    }

    private func focus(_ s: GuideStop) {
        player.stop()
        withAnimation(Motion.select) { stopSelected = s.id }
    }

    private var playButton: some View {
        Button {
            player.toggle(live, select: { s in withAnimation(Motion.select) { stopSelected = s.id } },
                          done: { withAnimation(.easeInOut(duration: 1.2)) { stopSelected = nil; position = .around(live.stops) } })
        } label: {
            HStack(spacing: 6) {
                Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 13, weight: .bold))
                Text(player.playing ? "Pause" : "Play the trip").font(.system(.subheadline, design: .rounded, weight: .bold))
            }
            .foregroundStyle(Color.pcInk)
            .padding(.horizontal, 14).frame(height: 40)
            .background(Capsule().fill(Color.pcLime))
        }
        .buttonStyle(PressScaleStyle())
        .padding(12)
    }

    private var map: some View {
        Map(position: $position, selection: $selected) {
            ForEach(postcard.photos) { p in
                if let c = p.coordinate {
                    Annotation("", coordinate: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lng)) {
                        RemotePhoto(path: p.thumbPath)
                            .frame(width: selected == p.id ? 64 : 44, height: selected == p.id ? 64 : 44)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(Color.white, lineWidth: 2.5))
                            .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
                            .rotationEffect(.degrees(Double((p.position * 37) % 11) - 5))
                            .animation(Motion.pop, value: selected)
                    }
                    .tag(p.id)
                }
            }
            if postcard.photos.compactMap(\.coordinate).count > 1 {
                MapPolyline(coordinates: postcard.photos.compactMap { $0.coordinate.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng) } })
                    .stroke(Color.pcLime.opacity(0.6), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 6]))
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .environment(\.colorScheme, .dark)
        .frame(height: 300)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Color.pcStroke, lineWidth: 1))
        .overlay(alignment: .bottomLeading) {
            if postcard.photos.contains(where: { !$0.precise }) {
                Text("Neighbourhood pins").font(.pcLabel).padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(Color.pcInk.opacity(0.7))).padding(10)
            }
        }
    }

    private var photos: some View {
        VStack(spacing: 12) {
            ForEach(postcard.photos) { p in
                RemotePhoto(path: p.path)
                    .aspectRatio(CGFloat(max(p.width, 1)) / CGFloat(max(p.height, 1)), contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(selected == p.id ? Color.pcLime : .clear, lineWidth: 3))
                    .onTapGesture {
                        withAnimation(Motion.select) {
                            selected = p.id
                            if let c = p.coordinate {
                                position = .camera(MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lng), distance: 3000))
                            }
                        }
                    }
                    .accessibilityLabel("Photo \(p.position + 1). Tap to show it on the map")
            }
        }
    }

    private var reactions: some View {
        HStack(spacing: 8) {
            ForEach(ReactionKind.allCases) { k in
                let count = live.reactions.first { $0.kind == k }?.count ?? 0
                Button {
                    Task { await social.react(live, live.myReaction == k ? nil : k) }
                } label: {
                    HStack(spacing: 4) {
                        ReactionGlyph(kind: k, selected: live.myReaction == k || count > 0, size: 18)
                        if count > 0 { Text("\(count)").font(.system(.caption, design: .rounded, weight: .bold)).monospacedDigit() }
                    }
                    .padding(.horizontal, 10).frame(minHeight: 38)
                    .background(Capsule().fill(live.myReaction == k ? k.tint.opacity(0.22) : Color.pcRaised))
                    .overlay(Capsule().stroke(live.myReaction == k ? k.tint : Color.pcStroke, lineWidth: 1))
                }
                .buttonStyle(PressScaleStyle(scale: 0.9))
                .disabled(isMine)
                .accessibilityLabel("\(k.title), \(count)")
            }
        }
        .sensoryFeedback(.selection, trigger: live.myReaction)
    }

    private var repliesSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: replies.isEmpty ? "Replies" : "Replies · \(replies.count)")
            ForEach(replies) { r in
                HStack(alignment: .top, spacing: 10) {
                    AvatarView(profile: social.profile(r.authorID), size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(social.profile(r.authorID)?.name ?? "Friend").font(.system(.subheadline, design: .rounded, weight: .bold))
                        Text(r.body).font(.subheadline)
                    }
                }
            }
            HStack(spacing: 10) {
                TextField("Write a reply…", text: $replyText, axis: .vertical)
                    .lineLimit(1...4)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Capsule().fill(Color.pcRaised))
                Button {
                    let body = replyText.trimmingCharacters(in: .whitespacesAndNewlines)
                    replyText = ""
                    Task { if let r = await social.reply(postcard, body) { withAnimation(Motion.pop) { replies.append(r) } } }
                } label: {
                    PMIcon(kind: .plane, size: 18, color: .pcInk).frame(width: 42, height: 42).background(Circle().fill(Color.pcLime))
                }
                .disabled(replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(replyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.4 : 1)
                .accessibilityLabel("Send reply")
            }
        }
    }
}
