import SwiftUI
import PhotosUI
import TripCore

struct HomeView: View {
    @Environment(AppModel.self) private var model
    @State private var path = NavigationPath()
    @State private var coverItem: PhotosPickerItem?

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                PCBackground()
                if let tl = model.timeline {
                    content(tl)
                } else {
                    ProgressView().tint(.white)
                }
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: TripRoute.self) { TripDetailView(route: $0) }
            .navigationDestination(for: AllTripsRoute.self) { _ in TripEditorView(isSheet: false) }
        }
        .preference(key: YouDepthKey.self, value: path.count)
    }

    @ViewBuilder private func content(_ tl: TravelTimeline) -> some View {
        let trips = Insights.trips(tl, picks: model.pickedPhotos) { model.label($0) }
        let insights = Insights.compute(tl) { model.label($0) }
        let story = model.story
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                header
                hero(tl, trips: trips, story: story)
                if !model.reviewQueue.isEmpty { reviewBanner }
                stats(tl, story: story)
                if !insights.isEmpty {
                    SectionHeader(title: "Highlights")
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(insights) { InsightCard(insight: $0).carouselTransition() }
                        }
                        .padding(.horizontal, 20)
                    }
                    .padding(.horizontal, -20)
                }
                if !trips.isEmpty {
                    SectionHeader(title: "Your trips", action: "See all") { path.append(AllTripsRoute()) }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 12) {
                            ForEach(trips) { t in
                                NavigationLink(value: TripRoute(t)) { TripCard(summary: t) }
                                    .buttonStyle(PressScaleStyle()).carouselTransition()
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .padding(.horizontal, -20)
                }
                exploreCard(tl)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 110)
        }
        .scrollIndicators(.hidden)
    }

    private var header: some View {
        HStack(spacing: 10) {
            Text(model.isAllYears ? "All years" : "Your \(String(model.year))").font(.pcDisplay(26))
            Spacer()
            if model.isDemo {
                Text("SAMPLE").font(.caption2.weight(.heavy)).foregroundStyle(Color.pcInk)
                    .padding(.horizontal, 8).padding(.vertical, 5).background(Capsule().fill(Color.pcLime))
            }
            Menu {
                Button { open(AppModel.allYears) } label: {
                    Label("All years", systemImage: "infinity")
                }
                Divider()
                ForEach(YearChoices.years, id: \.self) { y in
                    Button { open(y) } label: {
                        if let n = PhotoStats.shared.perYear[y] {
                            Text("\(String(y))  ·  \(n.formatted()) \(n == 1 ? "photo" : "photos")")
                        } else {
                            Text(String(y))
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(model.yearTitle).lineLimit(1).fixedSize()
                    Image(systemName: "chevron.down").font(.caption.bold())
                }
                .font(.system(.subheadline, design: .rounded, weight: .bold))
                .padding(.horizontal, 14).padding(.vertical, 8)
                .background(Capsule().fill(Color.pcRaised))
                .overlay(Capsule().stroke(Color.pcStroke, lineWidth: 1))
            }
            .foregroundStyle(.white)
        }
        .foregroundStyle(.white)
        .padding(.top, 8)
    }

    private func hero(_ tl: TravelTimeline, trips: [TripSummary], story: Story?) -> some View {
        let photo = model.coverPhoto
        return ZStack(alignment: .topTrailing) {
        Button { model.showReel = true } label: {
            ZStack(alignment: .bottomLeading) {
                LibraryPhoto(id: photo, size: CGSize(width: 400, height: 460))
                    .frame(height: 400)
                    .blur(radius: 1.5)
                    .overlay(LinearGradient(colors: [Color.pcInk.opacity(0.1), Color.pcGlow.opacity(0.35), Color.pcInk.opacity(0.95)],
                                            startPoint: .top, endPoint: .bottom))
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(model.isAllYears ? "YOUR ALL-TIME REEL" : "YOUR \(String(model.year)) REEL").font(.caption.weight(.heavy)).tracking(1.5)
                            .foregroundStyle(Color.pcInk)
                            .padding(.horizontal, 10).padding(.vertical, 5).background(Capsule().fill(Color.pcLime))
                        Spacer()
                        if let story {
                            Text(ReelPlayerView.time(story.duration)).font(.caption.weight(.bold))
                                .padding(.horizontal, 10).padding(.vertical, 5).background(Capsule().fill(Color.pcInk.opacity(0.6)))
                        }
                    }
                    Spacer()
                    Text(model.reelTitle).font(.pcDisplay(34))
                    Text("\(tl.stats.trips) trips · \(tl.stats.countries.count) countries · \(Int(story?.totalKm ?? 0).formatted()) km")
                        .font(.system(.subheadline, design: .rounded, weight: .semibold)).foregroundStyle(.white.opacity(0.8))
                    HStack {
                        Label("Play", systemImage: "play.fill")
                            .font(.system(.headline, design: .rounded, weight: .bold)).foregroundStyle(Color.pcInk)
                            .padding(.horizontal, 22).padding(.vertical, 12).background(Capsule().fill(Color.white))
                        Spacer()
                        FlagRow(flags: trips.flatMap(\.flags).reduce(into: [String]()) { if !$0.contains($1) { $0.append($1) } })
                    }
                    .padding(.top, 4)
                }
                .padding(20)
            }
            .frame(height: 400)
            .clipShape(RoundedRectangle(cornerRadius: 32, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 32, style: .continuous).stroke(Color.pcStroke, lineWidth: 1))
            .foregroundStyle(.white)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityLabel("Play your \(model.yearTitle) travel reel")
            CoverPickerButton(item: $coverItem).padding(.top, 52).padding(.trailing, 16)
        }
    }

    private func open(_ y: Int) {
        guard !model.isDemo || y != model.year else { return }
        model.year = y
        Task { await model.start() }
    }

    private var reviewBanner: some View {
        Button { model.showReview = true } label: {
            HStack(spacing: 12) {
                Image(systemName: "questionmark.circle.fill").font(.title2).foregroundStyle(Color.pcPink)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Check \(model.reviewQueue.count) stop\(model.reviewQueue.count == 1 ? "" : "s")").font(.headline)
                    Text("Some photos might be ones you were sent").font(.caption).foregroundStyle(Color.pcSecondary)
                }
                Spacer()
                Image(systemName: "chevron.right").foregroundStyle(Color.pcSecondary)
            }
            .padding(16).pcCard(radius: 22)
        }
        .buttonStyle(.plain)
    }

    private func stats(_ tl: TravelTimeline, story: Story?) -> some View {
        let p = Insights.personality(tl)
        return VStack(spacing: 10) {
            HStack(spacing: 10) {
                StatTile(value: "\(tl.stats.trips)", label: "trips", systemImage: "suitcase.fill", tint: .pcLilac)
                StatTile(value: "\(tl.stats.countries.count)", label: "countries", systemImage: "flag.fill", tint: .pcPink)
                StatTile(value: "\(tl.stats.daysAway)", label: "days away", systemImage: "sun.max.fill", tint: .pcLime)
            }
            HStack(spacing: 14) {
                Text(p.emoji).font(.system(size: 34)).frame(width: 58, height: 58).background(Circle().fill(Color.pcRaised))
                VStack(alignment: .leading, spacing: 3) {
                    Text("YOUR TRAVEL TYPE").font(.caption2.weight(.heavy)).tracking(1.2).foregroundStyle(Color.pcLilac)
                    Text(p.name).font(.system(.title3, design: .rounded, weight: .heavy))
                    Text(p.blurb).font(.caption).foregroundStyle(Color.pcSecondary)
                }
                Spacer()
            }
            .padding(14).pcCard(radius: 22)
        }
    }

    private func exploreCard(_ tl: TravelTimeline) -> some View {
        Button { model.tab = .explore } label: {
            HStack(spacing: 14) {
                Image(systemName: "globe.americas.fill").font(.system(size: 26)).foregroundStyle(.pcAccent)
                    .frame(width: 56, height: 56).background(Circle().fill(Color.pcRaised))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Explore your globe").font(.headline)
                    Text("Spin it, tap a pin, see your photos from \(tl.usedPlaceIDs.count) places")
                        .font(.caption).foregroundStyle(Color.pcSecondary)
                }
                Spacer()
                Image(systemName: "arrow.up.right").foregroundStyle(Color.pcSecondary)
            }
            .padding(16).pcCard(radius: 24)
        }
        .buttonStyle(.plain)
    }
}


struct InsightCard: View {
    let insight: Insight
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: insight.icon).font(.system(size: 15, weight: .bold)).foregroundStyle(insight.tint)
                .frame(width: 34, height: 34).background(Circle().fill(insight.tint.opacity(0.15)))
            Spacer(minLength: 0)
            Text(insight.value).font(.pcDisplay(26)).lineLimit(1).minimumScaleFactor(0.6)
            Text(insight.title).font(.system(.subheadline, design: .rounded, weight: .semibold))
            Text(insight.detail).font(.caption).foregroundStyle(Color.pcSecondary).lineLimit(2)
        }
        .padding(16)
        .frame(width: 168, height: 190, alignment: .leading)
        .pcCard(radius: 24)
    }
}

struct TripCard: View {
    let summary: TripSummary
    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LibraryPhoto(id: summary.heroPhotoID, size: CGSize(width: 220, height: 280))
                .frame(width: 210, height: 260)
                .overlay(LinearGradient(colors: [.clear, Color.pcInk.opacity(0.9)], startPoint: .center, endPoint: .bottom))
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    ForEach(summary.transports, id: \.self) { t in
                        Image(systemName: t.symbol).font(.caption2.bold()).foregroundStyle(Color(Theme.color(for: t.kind)))
                            .frame(width: 24, height: 24).background(Circle().fill(Color.pcInk.opacity(0.7)))
                    }
                }
                Spacer()
                Text(summary.flags.joined(separator: " ")).font(.caption)
                Text(summary.title).font(.system(.headline, design: .rounded, weight: .bold)).lineLimit(2)
                Text(summary.trip.start.pcRange(to: summary.trip.end)).font(.caption).foregroundStyle(.white.opacity(0.75))
            }
            .padding(14)
        }
        .frame(width: 210, height: 260)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Color.pcStroke, lineWidth: 1))
        .foregroundStyle(.white)
    }
}

/// The years to offer: every year the library has geotagged photos in (newest first), or
/// the last six years before the library has been counted.
enum YearChoices {
    @MainActor static var years: [Int] {
        let found = PhotoStats.shared.years
        if !found.isEmpty { return found }
        let current = Calendar.current.component(.year, from: Date())
        return Array((current - 5...current).reversed())
    }
}

/// "Cover" chip: pick the reel's cover from the camera roll (shown on Home and as the video
/// opens), or go back to the automatic one.
struct CoverPickerButton: View {
    @Environment(AppModel.self) private var model
    @Binding var item: PhotosPickerItem?
    var body: some View {
        Menu {
            PhotosPicker(selection: $item, matching: .images, photoLibrary: .shared()) {
                Label("Choose from camera roll", systemImage: "photo.on.rectangle")
            }
            if model.hasCustomCover {
                Button { model.setCover(nil) } label: { Label("Use the automatic cover", systemImage: "arrow.uturn.backward") }
            }
        } label: {
            Label("Cover", systemImage: "photo.badge.plus")
                .font(.system(.caption, design: .rounded, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(Capsule().fill(Color.pcInk.opacity(0.6)))
                .overlay(Capsule().stroke(Color.white.opacity(0.15), lineWidth: 1))
        }
        .accessibilityLabel("Change reel cover")
        .onChange(of: item) { _, new in
            guard let id = new?.itemIdentifier else { return }
            model.setCover(id)
            item = nil
        }
    }
}
