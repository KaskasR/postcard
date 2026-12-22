import SwiftUI
import TripCore

@main
struct PostcardApp: App {
    @State private var model = AppModel()
    @State private var social = SocialStore()
    @Environment(\.scenePhase) private var scenePhase
    @State private var lastRefresh = Date()
    var body: some Scene {
        WindowGroup {
            RootView().environment(model).environment(social).preferredColorScheme(.dark).tint(.pcLilac)
                .onOpenURL { url in
                    Task {
                        if InviteLink.token(from: url) != nil { model.tab = .arrivals }
                        await social.handleLink(url)
                        if social.phase == .ready || social.phase == .needsProfile { model.tab = .arrivals }
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    guard phase == .active, social.phase == .ready, Date().timeIntervalSince(lastRefresh) > 60 else { return }
                    lastRefresh = Date()
                    Task { await social.refreshAll() }
                }
                .task {
                    let args = ProcessInfo.processInfo.arguments
                    Task { await social.start(demo: (args.contains("-demo") && !args.contains("-realFriends")) || args.contains("-demoFriends")) }
                    if let i = args.firstIndex(of: "-renderFrames"), i + 1 < args.count {
                        await FrameDump.run(to: URL(fileURLWithPath: args[i + 1]))
                    } else if args.contains("-demo") {
                        await model.loadDemo()
                    } else {
                        await PhotoStats.shared.refresh()
                    }
                    // UI-testing shortcuts: -tab arrivals|explore|you|year|stamps|settings, -reel, -review
                    if let i = args.firstIndex(of: "-tab"), i + 1 < args.count {
                        switch args[i + 1] {
                        case "explore": model.tab = .explore
                        case "you": model.tab = .you; UserDefaults.standard.set(YouView.Page.postcards.rawValue, forKey: "youPage")
                        case "year", "trips": model.tab = .you; UserDefaults.standard.set(YouView.Page.year.rawValue, forKey: "youPage")
                        case "stamps", "passport": model.tab = .you; UserDefaults.standard.set(YouView.Page.passport.rawValue, forKey: "youPage")
                        case "settings": model.tab = .settings
                        default: model.tab = .arrivals
                        }
                    }
                    if args.contains("-reel") { model.showReel = true }
                    if args.contains("-review") { model.showReview = true }
                }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        ZStack {
            PCBackground()
            switch model.phase {
            case .onboarding: OnboardingView()
            case .scanning(let message, let progress): ScanningView(message: message, progress: progress)
            case .denied:
                MessageView(icon: "lock.fill", title: "No photo access",
                            text: "Postcard needs to read where your photos were taken. Turn on access in Settings → Privacy & Security → Photos.",
                            primary: ("Open Settings", { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }))
            case .limited:
                MessageView(icon: "photo.stack", title: "Full access needed",
                            text: "With limited access Postcard only sees the few photos you picked, so it would miss most trips. Choose “Full Access” in Settings → Privacy & Security → Photos. Only locations and dates are read, on your phone.",
                            primary: ("Open Settings", { if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) } }))
            case .empty:
                MessageView(icon: "location.slash", title: "Not enough geotagged photos",
                            text: "We found fewer than 5 photos with a location in \(model.isAllYears ? "your library" : String(model.year)). Turn on Location for the Camera (Settings → Privacy → Location Services → Camera) and your next trips will show up.",
                            primary: ("Try the sample year", { Task { await model.loadDemo() } }))
            case .ready: MainTabs()
            }
        }
        .animation(.easeInOut(duration: 0.3), value: model.phase)
        .sheet(isPresented: $model.showReview) { ReviewView() }
        .fullScreenCover(isPresented: $model.showReel) {
            ReelPlayerView(source: .year)
        }
    }
}

struct MainTabs: View {
    @Environment(AppModel.self) private var model
    @Environment(SocialStore.self) private var social
    var body: some View {
        @Bindable var model = model
        ZStack(alignment: .bottom) {
            Group {
                switch model.tab {
                case .arrivals: ArrivalsView()
                case .explore: ExploreView()
                case .you: YouView()
                case .settings: SettingsView()
                }
            }
            .transition(.opacity)
            VStack(spacing: 8) {
                SocialToast()
                Spacer()
            }
            .padding(.top, 4)
            PCTabBar(tab: $model.tab, badge: social.unreadActivity).padding(.bottom, 6).ignoresSafeArea(.keyboard)
        }
    }
}

struct MessageView: View {
    let icon: String, title: String, text: String
    var primary: (String, () -> Void)? = nil
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(spacing: 18) {
            Spacer()
            Image(systemName: icon).font(.system(size: 34, weight: .bold)).foregroundStyle(Color.pcLilac)
                .frame(width: 84, height: 84).background(Circle().fill(Color.pcRaised))
            Text(title).font(.pcDisplay(26)).multilineTextAlignment(.center)
            Text(text).multilineTextAlignment(.center).foregroundStyle(Color.pcSecondary).padding(.horizontal, 8)
            Spacer()
            if let primary { Button(primary.0, action: primary.1).buttonStyle(PCPrimaryButtonStyle()) }
            Button("Back") { model.phase = .onboarding }.buttonStyle(PCSecondaryButtonStyle())
        }
        .padding(28)
    }
}

// MARK: - Onboarding

struct OnboardingView: View {
    @Environment(AppModel.self) private var model
    @State private var appear = false

    var body: some View {
        @Bindable var model = model
        VStack(spacing: 0) {
            Spacer(minLength: 20)
            Image("postcard-logo").renderingMode(.template).resizable().scaledToFit()
                .frame(width: 170).foregroundStyle(.white)
                .opacity(appear ? 1 : 0).offset(y: appear ? 0 : 12)
            Spacer(minLength: 24)
            VStack(spacing: 12) {
                Text("Your year of travel,\nas a postcard.")
                    .font(.pcDisplay(32)).multilineTextAlignment(.center)
                Text("Postcard finds your trips from where your photos were taken and turns them into a cinematic globe video. Everything happens on your phone.")
                    .font(.system(.body, design: .rounded)).foregroundStyle(Color.pcSecondary)
                    .multilineTextAlignment(.center)
            }
            .opacity(appear ? 1 : 0)
            Spacer(minLength: 24)
            VStack(spacing: 12) {
                HStack(spacing: 10) {
                    feature("airplane", "Flights & drives", .pcLilac)
                    feature("photo.on.rectangle", "Your photos", .pcPink)
                    feature("lock.fill", "Private", .pcLime)
                }
                yearPicker
            }
            Spacer(minLength: 20)
            VStack(spacing: 10) {
                Button { Task { await model.start() } } label: {
                    Label("Find my trips", systemImage: "sparkles")
                }
                .buttonStyle(PCPrimaryButtonStyle())
                Button("Try with a sample year") { Task { await model.loadDemo() } }
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .foregroundStyle(Color.pcLilac)
                    .padding(.vertical, 6)
            }
        }
        .padding(.horizontal, 24).padding(.bottom, 12)
        .onAppear { withAnimation(.easeOut(duration: 0.7)) { appear = true } }
    }

    private func feature(_ icon: String, _ title: String, _ tint: Color) -> some View {
        VStack(spacing: 8) {
            Image(systemName: icon).font(.system(size: 17, weight: .bold)).foregroundStyle(tint)
                .frame(width: 40, height: 40).background(Circle().fill(tint.opacity(0.15)))
            Text(title).font(.system(.caption, design: .rounded, weight: .semibold))
        }
        .frame(maxWidth: .infinity).padding(.vertical, 14).pcCard(radius: 20)
    }

    private var yearPicker: some View {
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(YearChoices.years, id: \.self) { y in
                    Chip(title: String(y), selected: model.year == y) { model.year = y }
                }
                Chip(title: "All years", selected: model.isAllYears) { model.year = AppModel.allYears }
            }
            .padding(.horizontal, 2)
        }
    }
}

// MARK: - Scanning

struct ScanningView: View {
    let message: String
    let progress: Double?
    @State private var spin = false
    var body: some View {
        VStack(spacing: 26) {
            Spacer()
            ZStack {
                Circle().stroke(Color.pcRaised, lineWidth: 10).frame(width: 150, height: 150)
                Circle().trim(from: 0, to: progress ?? 0.25)
                    .stroke(.pcAccent, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                    .frame(width: 150, height: 150)
                    .rotationEffect(.degrees(progress == nil ? (spin ? 360 : 0) : -90))
                    .animation(progress == nil ? .linear(duration: 1.2).repeatForever(autoreverses: false) : .easeInOut, value: spin)
                    .animation(.easeInOut, value: progress)
                Image("postcard-mark").renderingMode(.template).resizable().scaledToFit()
                    .frame(width: 66).foregroundStyle(.white)
            }
            Text(message).font(.system(.headline, design: .rounded)).multilineTextAlignment(.center)
                .contentTransition(.opacity)
            Text("Only dates and locations are read, on your phone.")
                .font(.system(.footnote, design: .rounded)).foregroundStyle(Color.pcSecondary)
                .multilineTextAlignment(.center)
            Spacer()
        }
        .padding(32)
        .onAppear { spin = true }
    }
}
