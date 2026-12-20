import SwiftUI
import MapKit
import TripCore

/// "Wrapped" cards on the Passport: photo streak, landmarks collected, photos over the years.
struct WrappedSection: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            StreakCard()
            LandmarksSection()
            YearsChart()
        }
        .task(id: "\(model.scopeKey)-\(model.revision)") {
            let tl = model.timeline
            await Landmarks.shared.load(points: model.visiblePoints, key: "\(model.scopeKey)-\(model.rejectedPhotos.count)",
                                        home: tl?.homePlaceID.flatMap { model.place($0)?.center }, homeRadiusKm: model.homeRadiusKm)
        }
    }
}

// MARK: - Photo streak

struct StreakCard: View {
    @Environment(AppModel.self) private var model
    private var stats: PhotoStats { PhotoStats.shared }

    var body: some View {
        let cal = model.isDemo ? DemoData.utc : Calendar.current
        let range = yearRange(cal)
        let longest = stats.longestStreak(in: range, calendar: cal)
        let current = range.map { $0.contains(Date()) } ?? true ? stats.currentStreak(calendar: cal) : nil
        let headline = current ?? longest
        if let headline {
            VStack(alignment: .leading, spacing: 10) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(current != nil ? "CURRENT STREAK" : model.isAllYears ? "LONGEST STREAK" : "LONGEST STREAK IN \(model.yearTitle)")
                            .font(.caption2.weight(.heavy)).tracking(1.4).foregroundStyle(Color.pcInk.opacity(0.65))
                        Text("\(headline.days) Day Photo Streak").font(.pcDisplay(28)).foregroundStyle(Color.pcInk)
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    Spacer()
                    Image(systemName: "flame.fill").font(.system(size: 24, weight: .bold)).foregroundStyle(.orange)
                        .frame(width: 50, height: 50).background(Circle().fill(Color.white.opacity(0.85)))
                        .symbolEffect(.bounce, value: headline.days)
                }
                Text(current != nil ? "Take at least one photo every day to keep it going."
                                    : "\(headline.start.pcRange(to: headline.end)): a photo every single day.")
                    .font(.system(.subheadline, design: .rounded, weight: .medium)).foregroundStyle(Color.pcInk.opacity(0.75))
                if let current, let longest, longest.days > current.days {
                    Label("Longest: \(longest.days) days, \(longest.start.pcRange(to: longest.end))", systemImage: "trophy.fill")
                        .font(.system(.caption, design: .rounded, weight: .bold)).foregroundStyle(Color.pcInk)
                        .padding(.horizontal, 10).padding(.vertical, 6).background(Capsule().fill(Color.white.opacity(0.55)))
                }
            }
            .padding(18)
            .background(LinearGradient(colors: [.pcPink, .pcLilac], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 26, style: .continuous))
            .accessibilityElement(children: .combine)
        }
    }

    private func yearRange(_ cal: Calendar) -> ClosedRange<Date>? {
        guard !model.isAllYears,
              let start = cal.date(from: DateComponents(year: model.year, month: 1, day: 1)),
              let end = cal.date(from: DateComponents(year: model.year, month: 12, day: 31)) else { return nil }
        return start...end
    }
}

// MARK: - Landmarks

struct LandmarksSection: View {
    @Environment(AppModel.self) private var model
    @State private var index = 0
    @State private var showList = false
    @State private var viewer: PhotoViewerItem?
    private var landmarks: Landmarks { Landmarks.shared }

    var body: some View {
        let items = landmarks.collected
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionHeader(title: items.isEmpty ? "Landmarks" : "\(items.count) Landmark\(items.count == 1 ? "" : "s") Collected")
                if landmarks.isLoading { ProgressView().tint(.pcLilac).controlSize(.small) }
            }
            if items.isEmpty {
                Text(landmarks.isLoading ? "Looking for landmarks near your photos…" : "No landmarks near your photos yet. Museums, monuments, castles, parks and stadiums you photograph show up here.")
                    .font(.caption).foregroundStyle(Color.pcSecondary)
                    .padding(16).frame(maxWidth: .infinity, alignment: .leading).pcCard(radius: 22)
            } else {
                let i = min(index, items.count - 1)
                let item = items[i]
                VStack(spacing: 0) {
                    LandmarkMap(landmark: item.landmark)
                        .frame(height: 210)
                        .id(item.id)
                        .transition(.opacity)
                        .overlay(alignment: .topTrailing) {
                            Text("\(i + 1) / \(items.count)").font(.caption2.weight(.bold)).monospacedDigit()
                                .padding(.horizontal, 8).padding(.vertical, 4).background(Capsule().fill(Color.pcInk.opacity(0.7)))
                                .padding(10)
                        }
                    VStack(alignment: .leading, spacing: 12) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.landmark.name).font(.system(.headline, design: .rounded, weight: .bold)).lineLimit(2)
                                Text([item.landmark.city, item.firstVisit.formatted(date: .abbreviated, time: .omitted)]
                                    .compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(Color.pcSecondary)
                            }
                            Spacer()
                            Button { viewer = PhotoViewerItem(ids: item.photoIDs, index: 0) } label: {
                                Label("\(item.photoIDs.count)", systemImage: "photo.fill")
                                    .font(.system(.caption, design: .rounded, weight: .bold))
                                    .padding(.horizontal, 10).padding(.vertical, 6).background(Capsule().fill(Color.pcRaised))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(item.photoIDs.count) \(item.photoIDs.count == 1 ? "photo" : "photos") at \(item.landmark.name)")
                        }
                        HStack(spacing: 8) {
                            CircleIconButton(systemName: "chevron.left", size: 42) { step(-1, count: items.count) }
                                .accessibilityLabel("Previous landmark")
                            CircleIconButton(systemName: "chevron.right", size: 42) { step(1, count: items.count) }
                                .accessibilityLabel("Next landmark")
                            Button { showList = true } label: {
                                Text("View list").font(.system(.subheadline, design: .rounded, weight: .bold))
                                    .frame(maxWidth: .infinity).frame(height: 42)
                                    .background(Capsule().fill(Color.pcRaised))
                            }
                            .buttonStyle(PressScaleStyle())
                        }
                    }
                    .padding(14)
                }
                .pcCard(radius: 24)
                .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
                .sensoryFeedback(.selection, trigger: index)
            }
        }
        .onChange(of: model.scopeKey) { _, _ in index = 0 }
        .sheet(isPresented: $showList) {
            LandmarkListView { i in index = i; showList = false }
                .presentationDetents([.medium, .large]).presentationBackground(Color.pcInk)
        }
        .fullScreenCover(item: $viewer) { PhotoViewer(item: $0) }
    }

    private func step(_ d: Int, count: Int) {
        withAnimation(.smooth(duration: 0.3)) { index = (index + d + count) % count }
    }
}

/// Apple Maps' 3D close-up of a landmark, slowly circling.
struct LandmarkMap: View {
    let landmark: Landmarks.Landmark
    @State private var heading: Double = 20
    var body: some View {
        Map(position: .constant(.camera(MapCamera(centerCoordinate: landmark.coordinate, distance: 650, heading: heading, pitch: 62))),
            interactionModes: []) {
            Annotation("", coordinate: landmark.coordinate, anchor: .bottom) {
                Image(systemName: "star.fill").font(.system(size: 11, weight: .heavy)).foregroundStyle(Color.pcInk)
                    .frame(width: 24, height: 24).background(Circle().fill(Color.pcLime))
                    .overlay(Circle().stroke(Color.white, lineWidth: 2)).shadow(radius: 3)
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .mapControlVisibility(.hidden)
        // A picture, not a map to use: taps and drags go to the page (a tap would open Maps).
        .allowsHitTesting(false)
        .onAppear { withAnimation(.linear(duration: 40).repeatForever(autoreverses: false)) { heading = 380 } }
        .accessibilityLabel("3D map of \(landmark.name)")
    }
}

struct LandmarkListView: View {
    let onPick: (Int) -> Void
    var body: some View {
        NavigationStack {
            List {
                ForEach(Array(Landmarks.shared.collected.enumerated()), id: \.element.id) { i, item in
                    Button { onPick(i) } label: {
                        HStack(spacing: 12) {
                            LibraryPhoto(id: item.photoIDs.first, size: CGSize(width: 90, height: 90))
                                .frame(width: 46, height: 46).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.landmark.name).font(.headline).lineLimit(1)
                                Text([item.landmark.city, item.firstVisit.formatted(date: .abbreviated, time: .omitted)].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(Color.pcSecondary)
                            }
                            Spacer()
                            Text("\(item.photoIDs.count)").font(.caption.bold()).foregroundStyle(Color.pcLime)
                        }
                    }
                    .listRowBackground(Color.pcPlum)
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Landmarks").navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Photos over the years

struct YearsChart: View {
    @Environment(AppModel.self) private var model
    var body: some View {
        let counts = PhotoStats.shared.perYear.filter { $0.value > 0 }.sorted { $0.key > $1.key }
        if !counts.isEmpty {
            let maxCount = Double(counts.map(\.value).max() ?? 1)
            let total = counts.reduce(0) { $0 + $1.value }
            VStack(alignment: .leading, spacing: 12) {
                SectionHeader(title: "Photos Over the Years")
                VStack(spacing: 8) {
                    ForEach(counts, id: \.key) { year, n in
                        Button { open(year) } label: {
                            HStack(spacing: 10) {
                                Text(String(year)).font(.system(.caption, design: .rounded, weight: .bold)).monospacedDigit()
                                    .foregroundStyle(year == model.year ? Color.pcLime : Color.pcSecondary)
                                    .frame(width: 40, alignment: .leading)
                                GeometryReader { geo in
                                    HStack(spacing: 8) {
                                        Capsule().fill(year == model.year ? AnyShapeStyle(Color.pcLime) : AnyShapeStyle(.pcAccent))
                                            .frame(width: max(6, (geo.size.width - 56) * Double(n) / maxCount))
                                        Text(n.formatted()).font(.system(.caption, design: .rounded, weight: .bold)).monospacedDigit()
                                            .lineLimit(1).fixedSize()
                                    }
                                }
                                .frame(height: 18)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("\(String(year)): \(n) photos")
                        .accessibilityHint(model.isDemo ? "" : "Opens \(String(year))")
                    }
                }
                .padding(16).pcCard(radius: 22)
                Text("\(total.formatted()) photos with a location. Tap a year to open it.")
                    .font(.caption).foregroundStyle(Color.pcSecondary)
            }
        }
    }

    private func open(_ y: Int) {
        guard !model.isDemo, y != model.year else { return }
        model.year = y
        Task { await model.start() }
    }
}
