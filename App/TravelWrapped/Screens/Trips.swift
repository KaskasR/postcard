import SwiftUI
import TripCore

struct TripsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        NavigationStack {
            ZStack {
                PCBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Text("Trips").font(.pcDisplay(34)).padding(.top, 8)
                        if let tl = model.timeline {
                            let trips = Insights.trips(tl) { model.label($0) }
                            if trips.isEmpty {
                                Text("No trips beyond \(Int(model.homeRadiusKm)) km from home this year. You can shrink your local area in Settings.")
                                    .foregroundStyle(Color.pcSecondary).padding(.top, 20)
                            }
                            ForEach(Array(trips.enumerated()), id: \.element.id) { i, t in
                                NavigationLink(value: TripRoute(id: t.id)) { TripRow(summary: t, index: i + 1) }
                                    .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 110)
                }
                .scrollIndicators(.hidden)
            }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: TripRoute.self) { TripDetailView(tripID: $0.id) }
        }
    }
}

struct TripRow: View {
    let summary: TripSummary
    let index: Int
    var body: some View {
        HStack(spacing: 14) {
            LibraryPhoto(id: summary.heroPhotoID, size: CGSize(width: 90, height: 90))
                .frame(width: 78, height: 78)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text("TRIP \(index) · \(summary.trip.daysAway) DAY\(summary.trip.daysAway == 1 ? "" : "S")").font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(Color.pcLilac)
                Text(summary.title).font(.system(.headline, design: .rounded, weight: .bold)).lineLimit(1)
                Text(summary.trip.start.pcRange(to: summary.trip.end)).font(.caption).foregroundStyle(Color.pcSecondary)
                HStack(spacing: 6) {
                    ForEach(summary.transports, id: \.self) { t in
                        Image(systemName: t.symbol).font(.caption2.bold()).foregroundStyle(Color(Theme.color(for: t.kind)))
                    }
                    Text("\(Int(summary.km).formatted()) km").font(.caption.weight(.semibold)).foregroundStyle(Color.pcSecondary)
                }
            }
            Spacer()
            Text(summary.flags.first ?? "").font(.title2)
        }
        .padding(12).pcCard(radius: 24)
    }
}

struct TripDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let tripID: Int
    @State private var reel: Story?
    @State private var postcard = false
    @State private var viewer: PhotoViewerItem?

    var body: some View {
        ZStack {
            PCBackground()
            if let tl = model.timeline, let trip = tl.trips.first(where: { $0.id == tripID }),
               let summary = Insights.trips(tl, label: { model.label($0) }).first(where: { $0.id == tripID }) {
                content(tl, trip: trip, summary: summary)
            }
        }
        .overlay(alignment: .topLeading) {
            CircleIconButton(systemName: "chevron.left") { dismiss() }
                .shadow(color: .black.opacity(0.3), radius: 8)
                .padding(.leading, 18).padding(.top, 4)
        }
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(item: Binding(get: { reel.map(StoryBox.init) }, set: { reel = $0?.story })) { box in
            ReelPlayerView(story: box.story)
        }
        .sheet(isPresented: $postcard) {
            if let tl = model.timeline, let summary = Insights.trips(tl, label: { model.label($0) }).first(where: { $0.id == tripID }) {
                PostcardMakerView(summary: summary)
            }
        }
        .fullScreenCover(item: $viewer) { PhotoViewer(item: $0) }
    }

    private func content(_ tl: TravelTimeline, trip: Trip, summary: TripSummary) -> some View {
        let visits = tl.visits(in: trip).filter { $0.placeID != tl.homePlaceID }
        let legs = trip.legIDs.compactMap { id in tl.legs.first { $0.id == id } }
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ZStack(alignment: .topLeading) {
                    LibraryPhoto(id: summary.heroPhotoID, size: CGSize(width: 430, height: 380))
                        .frame(height: 340)
                        .overlay(LinearGradient(colors: [Color.pcInk.opacity(0.4), .clear, Color.pcInk], startPoint: .top, endPoint: .bottom))
                        .clipShape(RoundedRectangle(cornerRadius: 34, style: .continuous))
                    VStack(alignment: .leading, spacing: 4) {
                        Spacer()
                        Text(summary.flags.joined(separator: " ")).font(.title3)
                        Text(summary.title).font(.pcDisplay(30)).lineLimit(2)
                        Text(trip.start.pcRange(to: trip.end) + " · \(trip.daysAway) day\(trip.daysAway == 1 ? "" : "s")")
                            .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.8))
                    }
                    .padding(20)
                    .frame(height: 340)
                }
                HStack(spacing: 10) {
                    Button { reel = model.tripStory(trip) } label: { Label("Play trip", systemImage: "play.fill") }
                        .buttonStyle(PCPrimaryButtonStyle())
                    Button { postcard = true } label: { Label("Postcard", systemImage: "envelope.fill") }
                        .buttonStyle(PCAccentButtonStyle())
                }
                HStack(spacing: 10) {
                    StatTile(value: "\(Int(summary.km).formatted())", label: "km", systemImage: "point.topleft.down.to.point.bottomright.curvepath.fill", tint: .pcLilac)
                    StatTile(value: "\(summary.destinations.count)", label: summary.destinations.count == 1 ? "stop" : "stops", systemImage: "mappin.and.ellipse", tint: .pcPink)
                    StatTile(value: "\(summary.photoCount)", label: "photos", systemImage: "camera.fill", tint: .pcLime)
                }
                SectionHeader(title: "The route")
                VStack(spacing: 0) {
                    ForEach(Array(visits.enumerated()), id: \.element.id) { i, v in
                        let inbound = legs.first { $0.toVisitID == v.id }
                        StopRow(visit: v, inbound: inbound, isLast: i == visits.count - 1) { idx in
                            viewer = PhotoViewerItem(ids: v.photoIDs, index: idx)
                        }
                    }
                }
            }
            .padding(.horizontal, 16).padding(.bottom, 110)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
    }
}

struct StoryBox: Identifiable { let story: Story; var id: String { story.title + "\(story.legs.count)" } }

struct StopRow: View {
    @Environment(AppModel.self) private var model
    let visit: Visit
    let inbound: Leg?
    let isLast: Bool
    let onPhoto: (Int) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                Image(systemName: inbound?.transport.symbol ?? "mappin")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.pcInk)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color(Theme.color(for: (inbound?.transport ?? .flight).kind))))
                if !isLast { Rectangle().fill(Color.pcStroke).frame(width: 2).frame(maxHeight: .infinity) }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(model.place(visit.placeID)?.name?.flag ?? "") \(model.label(visit.placeID))")
                        .font(.system(.headline, design: .rounded, weight: .bold))
                    Spacer()
                    Text(visit.start.pcRange(to: visit.end)).font(.caption).foregroundStyle(Color.pcSecondary)
                }
                if let inbound {
                    Text("\(inbound.transport.rawValue.capitalized) · \(Int(inbound.distanceKm).formatted()) km")
                        .font(.caption).foregroundStyle(Color.pcSecondary)
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(visit.photoIDs.prefix(20).enumerated()), id: \.element) { i, id in
                            Button { onPhoto(i) } label: {
                                LibraryPhoto(id: id, size: CGSize(width: 90, height: 90))
                                    .frame(width: 78, height: 78)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
            .padding(.bottom, 18)
        }
    }
}
