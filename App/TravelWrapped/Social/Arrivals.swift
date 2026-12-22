import SwiftUI

enum SocialRoute: Hashable {
    case friend(Profile)
    case postcard(Postcard)
    case activity
    case friends
    case places
}

/// Shared navigation targets for every screen that shows friends and postcards.
struct SocialDestinations: ViewModifier {
    func body(content: Content) -> some View {
        content.navigationDestination(for: SocialRoute.self) { route in
            switch route {
            case .friend(let p): FriendProfileView(profile: p)
            case .postcard(let p): PostcardDetailView(postcard: p)
            case .activity: ActivityView()
            case .friends: FriendsView()
            case .places: PlacesView()
            }
        }
    }
}

/// Things the feed opens as sheets, shared by the feed and profiles.
enum SocialSheet: Identifiable {
    case compose(PostcardKind)
    case replies(Postcard)
    var id: String {
        switch self {
        case .compose(let k): return "compose-\(k.rawValue)"
        case .replies(let p): return "replies-\(p.id)"
        }
    }
}

struct StoryStart: Identifiable { let id: UUID }

// MARK: - Arrivals tab

struct ArrivalsView: View {
    @Environment(SocialStore.self) private var social
    @Environment(AppModel.self) private var model
    @State private var path = NavigationPath()
    @State private var sheet: SocialSheet?
    @State private var story: StoryStart?
    @State private var moreFor: Postcard?
    @State private var reportFor: Postcard?
    @State private var confirmBlock: Profile?
    @AppStorage("arrivalsAsList") private var asList = false

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                PCBackground()
                switch social.phase {
                case .loading: ProgressView().tint(.white)
                case .unavailable: unavailable
                case .signedOut: JoinView()
                case .needsProfile: CreatePassportView()
                case .ready: feed
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .modifier(SocialDestinations())
        }
        .sheet(item: $sheet) { s in
            switch s {
            case .compose(let k): ComposerView(startKind: k)
            case .replies(let p): RepliesSheet(postcard: p).presentationDetents([.medium, .large])
            }
        }
        .fullScreenCover(item: $story) { s in StoryPlayer(startAuthor: s.id) }
        .confirmationDialog(moreFor.map { social.profile($0.authorID)?.name ?? "" } ?? "", isPresented: Binding(get: { moreFor != nil }, set: { if !$0 { moreFor = nil } }), titleVisibility: .visible) {
            if let p = moreFor {
                if p.authorID == social.me?.id {
                    Button("Delete postcard", role: .destructive) { Task { await social.delete(p) } }
                } else {
                    Button("Report postcard") { reportFor = p }
                    if let author = social.profile(p.authorID) {
                        Button("Block \(author.name)", role: .destructive) { confirmBlock = author }
                    }
                }
            }
        }
        .sheet(item: $reportFor) { p in ReportSheet(postcard: p, user: social.profile(p.authorID)).presentationDetents([.medium]) }
        .alert("Block \(confirmBlock?.name ?? "")?", isPresented: Binding(get: { confirmBlock != nil }, set: { if !$0 { confirmBlock = nil } })) {
            Button("Block", role: .destructive) { if let p = confirmBlock { Task { await social.block(p) } } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("They won't see your postcards or find you, and you won't see theirs. They aren't told.")
        }
    }

    private var unavailable: some View {
        EmptyStateCard(icon: .arrivals, title: "Friends are coming soon", text: "This version of Postcard isn't connected to the friends server.")
            .padding(20)
    }

    // MARK: Feed

    private var feed: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                header
                bubbles
                if nudge { nudgeCard }
                if social.feed.isEmpty {
                    emptyFeed
                } else {
                    modeBar
                }
                if !social.feed.isEmpty && !asList {
                    ArrivalsMap { p in social.markSeen(p); path.append(SocialRoute.postcard(p)) }
                        .transition(.opacity)
                    guidesSection
                } else if !social.feed.isEmpty {
                    ForEach(social.feed) { p in
                        PostcardCard(postcard: p, author: social.profile(p.authorID),
                                     onOpen: { social.markSeen(p); path.append(SocialRoute.postcard(p)) },
                                     onAuthor: { if let a = social.profile(p.authorID) { path.append(SocialRoute.friend(a)) } },
                                     onReply: { sheet = .replies(p) },
                                     onMore: { moreFor = p })
                        .onAppear {
                            if p.id == social.feed.last?.id { Task { await social.loadMoreFeed() } }
                        }
                    }
                    if !social.feedEnd { ProgressView().tint(.white).frame(maxWidth: .infinity).padding() }
                    else if social.feed.count > 3 {
                        Text("You're all caught up").font(.footnote).foregroundStyle(Color.pcSecondary).frame(maxWidth: .infinity).padding()
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 110)
        }
        .scrollIndicators(.hidden)
        .refreshable { await social.refreshAll() }
        .task {
            // Light polling while Arrivals is on screen, so new postcards and requests show up.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(45))
                if Task.isCancelled { break }
                await social.refreshAll()
            }
        }
    }

    private var modeBar: some View {
        HStack(spacing: 8) {
            Chip(title: "Map", selected: !asList) { withAnimation(Motion.select) { asList = false } }
            Chip(title: "List", selected: asList) { withAnimation(Motion.select) { asList = true } }
            Spacer()
            Button { path.append(SocialRoute.places) } label: {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .bold))
                    Text("Places").font(.system(.subheadline, design: .rounded, weight: .bold))
                }
                .padding(.horizontal, 14).frame(height: 36)
                .background(Capsule().fill(Color.pcRaised))
                .overlay(Capsule().stroke(Color.pcStroke, lineWidth: 1))
            }
            .buttonStyle(PressScaleStyle(scale: 0.94))
            .foregroundStyle(.white)
            .accessibilityLabel("Search friends' places")
        }
    }

    /// Friends' trip guides, newest first, under the map.
    @ViewBuilder private var guidesSection: some View {
        let guides = social.feed.filter(\.isGuide)
        if !guides.isEmpty {
          // Its own container: the list below uses the same postcard ids, and a shared lazy stack would mix them up.
          VStack(alignment: .leading, spacing: 12) {
            SectionHeader(title: "Guides from friends")
            ForEach(guides.prefix(6)) { p in
                Button { social.markSeen(p); path.append(SocialRoute.postcard(p)) } label: {
                    HStack(spacing: 12) {
                        RemotePhoto(path: p.cover?.thumbPath ?? "")
                            .frame(width: 58, height: 58).clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        VStack(alignment: .leading, spacing: 3) {
                            Text("\(social.profile(p.authorID)?.name ?? "Friend")'s \(p.title)")
                                .font(.system(.headline, design: .rounded, weight: .bold)).lineLimit(1)
                            Text(guideLine(p)).font(.caption.weight(.semibold)).foregroundStyle(Color.pcSecondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.pcSecondary)
                    }
                    .padding(10).pcCard(radius: 20)
                }
                .buttonStyle(PressScaleStyle(scale: 0.98))
                .foregroundStyle(.white)
            }
          }
        }
    }

    private func guideLine(_ p: Postcard) -> String {
        let counts = GuideSection.allCases.compactMap { s -> String? in
            let n = p.stops.filter { $0.category.section == s }.count
            return n > 0 ? "\(n) \(s.rawValue.lowercased())" : nil
        }
        return ([p.startDate.pcRange(to: p.endDate)] + counts.prefix(3)).joined(separator: " · ")
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text("Arrivals").font(.pcDisplay(30))
            if social.isDemo {
                Text("SAMPLE").font(.caption2.weight(.heavy)).foregroundStyle(Color.pcInk)
                    .padding(.horizontal, 8).padding(.vertical, 5).background(Capsule().fill(Color.pcLime))
            }
            Spacer()
            Button { path.append(SocialRoute.friends) } label: {
                PMIcon(kind: .invite, size: 22).frame(width: 44, height: 44).background(Circle().fill(Color.pcRaised))
            }
            .buttonStyle(PressScaleStyle(scale: 0.92))
            .accessibilityLabel("Friends")
            Button {
                social.markActivitySeen()
                path.append(SocialRoute.activity)
            } label: {
                PMIcon(kind: .bell, size: 22).frame(width: 44, height: 44).background(Circle().fill(Color.pcRaised))
                    .overlay(alignment: .topTrailing) {
                        if social.unreadActivity > 0 {
                            Text("\(min(social.unreadActivity, 9))").font(.system(size: 11, weight: .heavy, design: .rounded))
                                .foregroundStyle(Color.pcInk).frame(minWidth: 18, minHeight: 18)
                                .background(Circle().fill(Color.pcPink)).offset(x: 2, y: -2)
                                .transition(.scale)
                        }
                    }
            }
            .buttonStyle(PressScaleStyle(scale: 0.92))
            .accessibilityLabel(social.unreadActivity > 0 ? "Activity, \(social.unreadActivity) new" : "Activity")
        }
        .foregroundStyle(.white)
        .padding(.top, 8)
    }

    private var bubbles: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 12) {
                Button { sheet = .compose(.week) } label: {
                    StoryBubble(profile: social.me, title: "Post", unseen: false, isMe: true, hasPlus: true)
                }
                .buttonStyle(PressScaleStyle(scale: 0.94))
                .accessibilityLabel("New postcard")
                ForEach(social.bubbleFriends, id: \.profile.id) { f in
                    Button { story = StoryStart(id: f.profile.id) } label: {
                        StoryBubble(profile: f.profile, title: f.profile.name.split(separator: " ").first.map(String.init) ?? f.profile.name, unseen: f.unseen)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.94))
                    .accessibilityLabel("\(f.profile.name)'s postcards\(f.unseen ? ", new" : "")")
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.horizontal, -16)
    }

    /// Weekly nudge: nothing posted for 6 days and the composer would have photos.
    private var nudge: Bool {
        guard let last = Posted.lastPostedAt else { return social.myPostcards.isEmpty }
        return Date().timeIntervalSince(last) > 6 * 86400
    }

    private var nudgeCard: some View {
        Button { sheet = .compose(.week) } label: {
            HStack(spacing: 14) {
                PMIcon(kind: .postcard, size: 30, color: .pcInk)
                    .frame(width: 54, height: 54)
                    .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.pcLime))
                    .rotationEffect(.degrees(-6))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Send your week").font(.system(.headline, design: .rounded, weight: .heavy))
                    Text("Your photos from the last 7 days are ready to pick from.").font(.subheadline).foregroundStyle(Color.pcSecondary)
                        .multilineTextAlignment(.leading)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.subheadline.bold()).foregroundStyle(Color.pcSecondary)
            }
            .padding(16)
            .pcCard(radius: 24)
        }
        .buttonStyle(PressScaleStyle())
        .foregroundStyle(.white)
    }

    @ViewBuilder private var emptyFeed: some View {
        if social.friends.isEmpty {
            EmptyStateCard(icon: .invite, title: "Bring your people", text: "Postcards are only for friends you add. Send an invite link or add them by username.",
                           action: ("Add friends", { path.append(SocialRoute.friends) }))
        } else {
            EmptyStateCard(icon: .arrivals, title: "Quiet skies", text: "Nobody has posted yet. Be the first: send your week.",
                           action: ("Make a postcard", { sheet = .compose(.week) }))
        }
    }
}

// MARK: - Replies

struct RepliesSheet: View {
    let postcard: Postcard
    @Environment(SocialStore.self) private var social
    @State private var replies: [Reply] = []
    @State private var text = ""
    @State private var loading = true
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            Text("Replies").font(.system(.headline, design: .rounded, weight: .bold)).padding(.top, 18).padding(.bottom, 10)
            Divider().overlay(Color.pcStroke)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if loading { ProgressView().tint(.white).frame(maxWidth: .infinity).padding(30) }
                    else if replies.isEmpty {
                        Text("No replies yet. Only \(social.profile(postcard.authorID)?.name ?? "they") and their friends can see what you write.")
                            .font(.subheadline).foregroundStyle(Color.pcSecondary).multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity).padding(30)
                    }
                    ForEach(replies) { r in
                        HStack(alignment: .top, spacing: 10) {
                            AvatarView(profile: social.profile(r.authorID), size: 32)
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(social.profile(r.authorID)?.name ?? "Friend").font(.system(.subheadline, design: .rounded, weight: .bold))
                                    Text(r.createdAt.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Color.pcSecondary)
                                }
                                Text(r.body).font(.subheadline)
                            }
                        }
                        .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .padding(16)
            }
            HStack(spacing: 10) {
                TextField("Reply to \(social.profile(postcard.authorID)?.name ?? "them")…", text: $text, axis: .vertical)
                    .lineLimit(1...4)
                    .focused($focused)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(Capsule().fill(Color.pcRaised))
                    .onChange(of: text) { _, n in if n.count > 500 { text = String(n.prefix(500)) } }
                Button {
                    let body = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    text = ""
                    Task { if let r = await social.reply(postcard, body) { withAnimation(Motion.pop) { replies.append(r) } } }
                } label: {
                    PMIcon(kind: .plane, size: 20, color: .pcInk).frame(width: 44, height: 44).background(Circle().fill(Color.pcLime))
                }
                .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.4 : 1)
                .accessibilityLabel("Send reply")
            }
            .padding(12)
        }
        .foregroundStyle(.white)
        .background(Color.pcPlum.ignoresSafeArea())
        .task {
            replies = await social.replies(postcard)
            loading = false
        }
    }
}

// MARK: - Report

struct ReportSheet: View {
    let postcard: Postcard?
    let user: Profile?
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    private let reasons = ["It's spam", "It's hurtful or harassing", "It's inappropriate", "It shares someone's private information", "Something else"]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Why are you reporting this?").font(.system(.title3, design: .rounded, weight: .heavy)).padding(.bottom, 6)
            ForEach(reasons, id: \.self) { r in
                Button {
                    Task { await social.report(postcard: postcard, user: user, reason: r); dismiss() }
                } label: {
                    HStack { Text(r); Spacer(); Image(systemName: "chevron.right").foregroundStyle(Color.pcSecondary) }
                        .padding(.vertical, 12).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider().overlay(Color.pcStroke)
            }
            Text("Reports are private. \(user?.name ?? "They") won't know it was you.").font(.caption).foregroundStyle(Color.pcSecondary).padding(.top, 6)
        }
        .padding(22)
        .foregroundStyle(.white)
        .frame(maxHeight: .infinity, alignment: .top)
        .background(Color.pcPlum.ignoresSafeArea())
    }
}

// MARK: - Activity

struct ActivityView: View {
    @Environment(SocialStore.self) private var social
    var body: some View {
        ZStack {
            PCBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if !social.incoming.isEmpty {
                        SectionHeader(title: "Friend requests")
                        ForEach(social.incoming) { r in RequestRow(request: r) }
                    }
                    if social.activity.isEmpty && social.incoming.isEmpty {
                        EmptyStateCard(icon: .bell, title: "Nothing yet", text: "When friends react or reply to your postcards, you'll see it here.")
                    } else if !social.activity.isEmpty {
                        SectionHeader(title: "Recent")
                        VStack(spacing: 0) {
                            ForEach(social.activity) { a in
                                row(a)
                                if a.id != social.activity.last?.id { Divider().overlay(Color.pcStroke).padding(.leading, 66) }
                            }
                        }
                        .pcCard(radius: 22)
                    }
                }
                .padding(16)
                .padding(.bottom, 100)
            }
            .refreshable { await social.refreshActivity(); await social.refreshFriends() }
        }
        .navigationTitle("Activity")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .onAppear { social.markActivitySeen() }
    }

    private func row(_ a: ActivityItem) -> some View {
        NavigationLink(value: SocialRoute.friend(a.actor)) {
            HStack(spacing: 12) {
                AvatarView(profile: a.actor, size: 42)
                    .overlay(alignment: .bottomTrailing) { badge(a.kind).offset(x: 4, y: 4) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(text(a)).font(.subheadline).multilineTextAlignment(.leading)
                    Text(a.date.formatted(.relative(presentation: .named))).font(.caption).foregroundStyle(Color.pcSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func badge(_ k: ActivityItem.Kind) -> some View {
        let (icon, tint): (PMIcon.Kind, Color) = {
            switch k {
            case .reaction(let r): return (r.icon, r.tint)
            case .reply: return (.reply, .pcSky)
            case .friendAccepted: return (.friends, .pcLime)
            }
        }()
        return PMIcon(kind: icon, size: 12, color: .pcInk).frame(width: 22, height: 22).background(Circle().fill(tint))
            .overlay(Circle().stroke(Color.pcPlum, lineWidth: 2))
    }

    private func text(_ a: ActivityItem) -> AttributedString {
        var name = AttributedString(a.actor.name)
        name.font = .system(.subheadline, design: .rounded, weight: .bold)
        let title = a.postcardTitle.map { "“\($0)”" } ?? "your postcard"
        switch a.kind {
        case .reaction(let r): return name + AttributedString(" reacted \(r.title.lowercased()) to \(title)")
        case .reply(let body): return name + AttributedString(" replied: \(body)")
        case .friendAccepted: return name + AttributedString(" and you are now friends")
        }
    }
}

struct RequestRow: View {
    let request: FriendRequest
    @Environment(SocialStore.self) private var social
    var body: some View {
        HStack(spacing: 12) {
            AvatarView(profile: request.from, size: 46)
            VStack(alignment: .leading, spacing: 2) {
                Text(request.from.name).font(.system(.subheadline, design: .rounded, weight: .bold))
                Text("@\(request.from.username)").font(.caption).foregroundStyle(Color.pcSecondary)
            }
            Spacer(minLength: 4)
            Button("Accept") { Task { await social.respond(request, accept: true) } }
                .font(.system(.subheadline, design: .rounded, weight: .bold)).foregroundStyle(Color.pcInk)
                .padding(.horizontal, 14).frame(minHeight: 36).background(Capsule().fill(Color.pcLime))
            Button { Task { await social.respond(request, accept: false) } } label: {
                Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 36, height: 36).background(Circle().fill(Color.pcRaised))
            }
            .accessibilityLabel("Decline \(request.from.name)")
        }
        .buttonStyle(PressScaleStyle(scale: 0.94))
        .foregroundStyle(.white)
        .padding(12)
        .pcCard(radius: 22)
    }
}
