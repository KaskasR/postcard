import SwiftUI
import TripCore

/// The You tab: your passport and postcards, your year (reel, trips, highlights) and your
/// stamps, behind one switch at the top.
struct YouView: View {
    enum Page: String, CaseIterable, Identifiable {
        case postcards = "Postcards", year = "My year", passport = "Stamps"
        var id: String { rawValue }
    }
    @AppStorage("youPage") private var page: Page = .postcards
    @Namespace private var ns
    @State private var pushed = false

    var body: some View {
        VStack(spacing: 0) {
            if !pushed { switcher.transition(.move(edge: .top).combined(with: .opacity)) }
            Group {
                switch page {
                case .postcards: MyPostcardsView()
                case .year: HomeView()
                case .passport: PassportView()
                }
            }
            .frame(maxHeight: .infinity)
        }
        .background(PCBackground())
        // A screen pushed inside a page has its own back button: the switch steps out of the way.
        .onPreferenceChange(YouDepthKey.self) { depth in withAnimation(Motion.select) { pushed = depth > 0 } }
        .onChange(of: page) { _, _ in pushed = false }
    }

    private var switcher: some View {
        HStack(spacing: 4) {
            ForEach(Page.allCases) { p in
                Button {
                    withAnimation(Motion.select) { page = p }
                } label: {
                    Text(p.rawValue)
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                        .foregroundStyle(page == p ? Color.pcInk : .white.opacity(0.8))
                        .frame(maxWidth: .infinity, minHeight: 38)
                        .background {
                            if page == p { Capsule().fill(Color.white).matchedGeometryEffect(id: "page", in: ns) }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(page == p ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.pcRaised))
        .overlay(Capsule().stroke(Color.pcStroke, lineWidth: 1))
        .padding(.horizontal, 20)
        .padding(.top, 6)
        .padding(.bottom, 4)
        .sensoryFeedback(.selection, trigger: page)
    }
}

/// How deep the page under the You switch has navigated (0 = its top screen).
struct YouDepthKey: PreferenceKey {
    static let defaultValue = 0
    static func reduce(value: inout Int, nextValue: () -> Int) { value = max(value, nextValue()) }
}

/// Your passport page and every postcard you've sent.
struct MyPostcardsView: View {
    @Environment(SocialStore.self) private var social
    @Environment(AppModel.self) private var model
    @State private var path = NavigationPath()
    @State private var composing: PostcardKind?
    @State private var editing = false

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                PCBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        if let me = social.me, social.phase == .ready {
                            PassportDataPage(profile: me, stats: stats)
                                .onTapGesture { editing = true }
                                .accessibilityAddTraits(.isButton)
                                .accessibilityHint("Edit your passport")
                            HStack(spacing: 10) {
                                Button { composing = .week } label: {
                                    Label { Text("Post").lineLimit(1) } icon: { PMIcon(kind: .postcard, size: 18, color: .pcInk) }
                                }
                                .buttonStyle(PCPrimaryButtonStyle())
                                Button { editing = true } label: { Text("Edit") }
                                    .buttonStyle(PCSecondaryButtonStyle())
                                Button { path.append(SocialRoute.friends) } label: { PMIcon(kind: .friends, size: 20) }
                                    .buttonStyle(PCSecondaryButtonStyle())
                                    .accessibilityLabel("Friends")
                                Button { path.append(SocialRoute.places) } label: { PMIcon(kind: .save, size: 20) }
                                    .buttonStyle(PCSecondaryButtonStyle())
                                    .accessibilityLabel("Saved places")
                            }
                            SectionHeader(title: social.myPostcards.isEmpty ? "Your postcards" : "Your postcards · \(social.myPostcards.count)")
                            if social.myPostcards.isEmpty {
                                EmptyStateCard(icon: .postcard, title: "Your first postcard", text: "Pick a few photos from today, this week or a trip. Friends see them on a map.",
                                               action: ("Make one", { composing = .week }))
                            } else {
                                PostcardGrid(postcards: social.myPostcards)
                            }
                        } else {
                            signedOut
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 110)
                }
                .scrollIndicators(.hidden)
                .refreshable { await social.refreshMine() }
            }
            .toolbar(.hidden, for: .navigationBar)
            .modifier(SocialDestinations())
        }
        .preference(key: YouDepthKey.self, value: path.count)
        .sheet(item: $composing) { ComposerView(startKind: $0) }
        .sheet(isPresented: $editing) {
            NavigationStack {
                CreatePassportView(editing: social.me)
                    .navigationTitle("Edit passport")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editing = false } } }
            }
        }
    }

    private var stats: [(String, String)] {
        var out: [(String, String)] = [("\(social.myPostcards.count)", "postcards"), ("\(social.friends.count)", "friends")]
        if let tl = model.timeline { out.append(("\(tl.stats.countries.count)", "countries")) }
        return out
    }

    private var signedOut: some View {
        EmptyStateCard(icon: .passport, title: "Get your passport",
                       text: "Make a free account to send postcards to friends and see theirs. Your trips and stats stay on your phone either way.",
                       action: ("Get started", { model.tab = .arrivals }),
                       secondary: ("See my year", { UserDefaults.standard.set(YouView.Page.year.rawValue, forKey: "youPage") }))
            .padding(.top, 30)
    }
}

extension PostcardKind: Identifiable { var id: String { rawValue } }
