import SwiftUI
import TripCore

/// Identifies a trip across edits: trip ids are renumbered when trips change, dates aren't.
struct TripRoute: Hashable {
    let start: Date
    let end: Date
    init(_ s: TripSummary) { start = s.trip.start; end = s.trip.end }
    init(_ t: Trip) { start = t.start; end = t.end }
    var middle: Date { start.addingTimeInterval(end.timeIntervalSince(start) / 2) }
}

extension AppModel {
    /// The current trip that best overlaps a trip the user opened (it may have changed shape).
    func trip(matching route: TripRoute) -> Trip? {
        timeline?.trips.max { a, b in overlap(a, route) < overlap(b, route) }.flatMap { overlap($0, route) > 0 ? $0 : nil }
    }

    private func overlap(_ t: Trip, _ r: TripRoute) -> Double {
        min(t.end, r.end).timeIntervalSince(max(t.start, r.start)) + (t.start <= r.middle && r.middle <= t.end ? 1 : 0)
    }
}

// MARK: - Trips tab

struct TripsView: View {
    var body: some View {
        NavigationStack {
            TripEditorView(isSheet: false)
        }
    }
}

struct RemovedBinRoute: Hashable {}
struct AllTripsRoute: Hashable {}

/// The list of detected trips, with "Not my trip" on every row and the removed-trips bin at
/// the bottom. Used as the Trips tab and as the "Edit trips" sheet from the video.
struct TripEditorView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let isSheet: Bool
    @State private var shown = false

    var body: some View {
        ZStack {
            PCBackground()
            List {
                Group {
                    header
                    if let tl = model.timeline {
                        let trips = Insights.trips(tl, picks: model.pickedPhotos) { model.label($0) }
                        if trips.isEmpty {
                            Text("No trips beyond \(Int(model.homeRadiusKm)) km from home this year. You can shrink your local area in Settings.")
                                .foregroundStyle(Color.pcSecondary).padding(.top, 20)
                        }
                        ForEach(Array(trips.enumerated()), id: \.element.trip.start) { i, t in
                            TripRow(summary: t, index: i + 1)
                                .background(NavigationLink(value: TripRoute(t)) { EmptyView() }.opacity(0))
                                .staggeredAppear(i, shown: shown)
                                .swipeActions(edge: .trailing, allowsFullSwipe: true) {
                                    Button { remove(t.trip) } label: { Label("Not my trip", systemImage: "person.fill.xmark") }
                                        .tint(Color.pcPink)
                                }
                                .contextMenu {
                                    Button(role: .destructive) { remove(t.trip) } label: { Label("Not my trip", systemImage: "person.fill.xmark") }
                                }
                        }
                    }
                    if !model.removed.isEmpty {
                        binRow
                            .background(NavigationLink(value: RemovedBinRoute()) { EmptyView() }.opacity(0))
                            .padding(.top, 6)
                            .transition(.opacity.combined(with: .scale(scale: 0.96)))
                    }
                    Color.clear.frame(height: isSheet ? 40 : 100)
                }
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
                .listRowInsets(EdgeInsets(top: 6, leading: 20, bottom: 6, trailing: 20))
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .animation(Motion.select, value: model.removed.count)
            .animation(Motion.select, value: model.revision)
        }
        .overlay(alignment: .bottom) {
            UndoToast().padding(.bottom, isSheet ? 16 : 96)
                .animation(Motion.pop, value: model.lastRemoved?.id)
        }
        .toolbar(.hidden, for: .navigationBar)
        // Destinations live here (not on the tab's stack) so the same editor also works
        // inside the "Edit trips" sheet, which has its own NavigationStack.
        .navigationDestination(for: TripRoute.self) { TripDetailView(route: $0) }
        .navigationDestination(for: RemovedBinRoute.self) { _ in RemovedBinView() }
        .onAppear { shown = true }
        .sensoryFeedback(.impact(weight: .light), trigger: model.removed.count)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 10) {
        if !isSheet {
            CircleIconButton(systemName: "chevron.left") { dismiss() }
                .accessibilityLabel("Back")
        }
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(isSheet ? "Edit trips" : "Trips").font(.pcDisplay(34))
                Text("Swipe a trip that isn't yours. Tap one to fix how you travelled or pick its photos.")
                    .font(.footnote).foregroundStyle(Color.pcSecondary)
            }
            Spacer()
            if isSheet {
                Button("Done") { dismiss() }.font(.system(.headline, design: .rounded, weight: .bold)).foregroundStyle(Color.pcLilac)
            }
        }
        }
        .padding(.top, isSheet ? 20 : 8).padding(.bottom, 4)
    }

    private var binRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.uturn.backward.circle.fill").font(.system(size: 22)).foregroundStyle(Color.pcLilac)
            VStack(alignment: .leading, spacing: 2) {
                Text("Removed (\(model.removed.count))").font(.system(.headline, design: .rounded, weight: .bold))
                    .contentTransition(.numericText(value: Double(model.removed.count)))
                Text("Bring back anything removed by mistake").font(.caption).foregroundStyle(Color.pcSecondary)
            }
            Spacer()
            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.pcSecondary)
        }
        .padding(14).pcCard(radius: 22, fill: .pcPlum.opacity(0.6))
    }

    private func remove(_ trip: Trip) {
        withAnimation(Motion.select) { model.removeTrip(trip) }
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
        .contentShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
    }
}

// MARK: - Removed bin

struct RemovedBinView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack {
            PCBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text("Removed").font(.pcDisplay(34)).padding(.top, 56)
                    Text("Removed trips and stops don't count toward your stats, globe or video. Your photos aren't affected.")
                        .font(.footnote).foregroundStyle(Color.pcSecondary)
                    if model.removed.isEmpty {
                        VStack(spacing: 10) {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 36)).foregroundStyle(Color.pcLime)
                                .symbolEffect(.bounce, value: model.removed.isEmpty)
                            Text("Nothing here").font(.system(.headline, design: .rounded))
                        }
                        .frame(maxWidth: .infinity).padding(.top, 60)
                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                    }
                    ForEach(model.removed) { item in
                        RemovedRow(item: item) { withAnimation(Motion.select) { model.restore(item) } }
                            .transition(.asymmetric(insertion: .opacity, removal: .move(edge: .trailing).combined(with: .opacity)))
                    }
                }
                .padding(.horizontal, 20).padding(.bottom, 110)
                .animation(Motion.select, value: model.removed)
            }
            .scrollIndicators(.hidden)
        }
        .overlay(alignment: .topLeading) {
            CircleIconButton(systemName: "chevron.left") { dismiss() }
                .accessibilityLabel("Back")
                .padding(.leading, 18).padding(.top, 4)
        }
        .toolbar(.hidden, for: .navigationBar)
        .sensoryFeedback(.success, trigger: model.removed.count) { old, new in new < old }
    }
}

private struct RemovedRow: View {
    let item: RemovedItem
    let onRestore: () -> Void
    var body: some View {
        HStack(spacing: 12) {
            LibraryPhoto(id: item.photoIDs.first, size: CGSize(width: 80, height: 80))
                .frame(width: 56, height: 56)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .saturation(0.4)
            VStack(alignment: .leading, spacing: 3) {
                Text(item.kind == .trip ? "TRIP" : "STOP").font(.caption2.weight(.heavy)).tracking(1).foregroundStyle(Color.pcSecondary)
                Text("\(item.flag ?? "") \(item.title)").font(.system(.headline, design: .rounded, weight: .bold)).lineLimit(1)
                Text("\(item.start.pcRange(to: item.end)) · \(item.photoIDs.count) photo\(item.photoIDs.count == 1 ? "" : "s")")
                    .font(.caption).foregroundStyle(Color.pcSecondary)
            }
            Spacer()
            Button(action: onRestore) {
                Label("Restore", systemImage: "arrow.uturn.backward")
                    .font(.system(.subheadline, design: .rounded, weight: .bold))
                    .foregroundStyle(Color.pcInk)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Capsule().fill(Color.pcLime))
                    .fixedSize()
            }
            .buttonStyle(PressScaleStyle())
                .accessibilityLabel("Restore \(item.title)")
        }
        .padding(12).pcCard(radius: 22)
    }
}

// MARK: - Trip detail (with editing)

struct TripDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let route: TripRoute
    @State private var reel: ReelSource?
    @State private var postcard = false
    @State private var viewer: PhotoViewerItem?
    @State private var choosing: Visit?
    @State private var confirmRemove = false
    @State private var reviewStops = false

    var body: some View {
        ZStack {
            PCBackground()
            if let tl = model.timeline, let trip = model.trip(matching: route),
               let summary = Insights.trips(tl, picks: model.pickedPhotos, label: { model.label($0) }).first(where: { $0.id == trip.id }) {
                content(tl, trip: trip, summary: summary)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "tray.fill").font(.system(size: 34)).foregroundStyle(Color.pcLilac)
                    Text("This trip was removed").font(.system(.headline, design: .rounded))
                    Text("You can bring it back from Removed.").font(.footnote).foregroundStyle(Color.pcSecondary)
                }
            }
        }
        .overlay(alignment: .topLeading) {
            CircleIconButton(systemName: "chevron.left") { dismiss() }
                .shadow(color: .black.opacity(0.3), radius: 8)
                .accessibilityLabel("Back")
                .padding(.leading, 18).padding(.top, 4)
        }
        .overlay(alignment: .bottom) { UndoToast().padding(.bottom, 30).animation(Motion.pop, value: model.lastRemoved?.id) }
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(item: $reel) { ReelPlayerView(source: $0) }
        .sheet(isPresented: $postcard) {
            if let tl = model.timeline, let trip = model.trip(matching: route),
               let summary = Insights.trips(tl, picks: model.pickedPhotos, label: { model.label($0) }).first(where: { $0.id == trip.id }) {
                PostcardMakerView(summary: summary)
            }
        }
        .sheet(item: $choosing) { visit in
            PhotoChoiceSheet(visit: visit)
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(30)
        }
        .fullScreenCover(item: $viewer) { PhotoViewer(item: $0) }
        .fullScreenCover(isPresented: $reviewStops) {
            if let trip = model.trip(matching: route) {
                ReviewStopsView(key: "\(model.scopeKey)-\(Int(trip.start.timeIntervalSince1970))",
                                title: model.timeline.flatMap { tl in Insights.trips(tl, picks: model.pickedPhotos, label: { model.label($0) }).first { $0.id == trip.id }?.title } ?? "This trip",
                                points: model.tripPoints(trip))
            }
        }
    }

    private func content(_ tl: TravelTimeline, trip: Trip, summary: TripSummary) -> some View {
        let visits = tl.visits(in: trip).filter { $0.placeID != tl.homePlaceID }
        let legs = trip.legIDs.compactMap { id in tl.legs.first { $0.id == id } }
        let homeReturn = legs.last.flatMap { l in tl.visit(l.toVisitID).map { $0.placeID == tl.homePlaceID } } == true ? legs.last : nil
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
                    Button { reel = .trip(route.middle) } label: { Label("Play trip", systemImage: "play.fill") }
                        .buttonStyle(PCPrimaryButtonStyle())
                    Button { postcard = true } label: { Label("Postcard", systemImage: "envelope.fill") }
                        .buttonStyle(PCAccentButtonStyle())
                }
                Button { reviewStops = true } label: {
                    HStack(spacing: 12) {
                        PMIcon(kind: .beenHere, size: 24, color: .pcLime)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Review stops").font(.system(.headline, design: .rounded)).foregroundStyle(.white)
                            Text("Which restaurants, sights and hotels you went to")
                                .font(.caption).foregroundStyle(Color.pcSecondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right").font(.system(size: 13, weight: .bold)).foregroundStyle(Color.pcSecondary)
                    }
                    .padding(14)
                    .pcCard(radius: 22)
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel("Review stops")
                HStack(spacing: 10) {
                    StatTile(value: "\(Int(summary.km).formatted())", label: "km", systemImage: "point.topleft.down.to.point.bottomright.curvepath.fill", tint: .pcLilac)
                    StatTile(value: "\(summary.destinations.count)", label: summary.destinations.count == 1 ? "stop" : "stops", systemImage: "mappin.and.ellipse", tint: .pcPink)
                    StatTile(value: "\(summary.photoCount)", label: "photos", systemImage: "camera.fill", tint: .pcLime)
                }
                .contentTransition(.numericText())
                SectionHeader(title: "The route")
                VStack(spacing: 0) {
                    ForEach(Array(visits.enumerated()), id: \.element.photoIDs.first) { i, v in
                        let inbound = legs.first { $0.toVisitID == v.id }
                        StopRow(visit: v, inbound: inbound, isLast: i == visits.count - 1 && homeReturn == nil,
                                canRemove: visits.count > 1,
                                onPhoto: { idx in viewer = PhotoViewerItem(ids: v.photoIDs, index: idx) },
                                onChoose: { choosing = v })
                    }
                    if let homeReturn {
                        HomeReturnRow(leg: homeReturn)
                    }
                }
                .animation(Motion.select, value: model.revision)
                ForEach(tl.heldVisits(in: trip)) { v in
                    HeldStrayCard(visit: v)
                }
                if let stay = model.joinableStay(after: trip) {
                    JoinTripsCard(trip: trip, stay: stay)
                }
                Button(role: .destructive) { confirmRemove = true } label: {
                    Label("Not my trip", systemImage: "person.fill.xmark").frame(maxWidth: .infinity)
                }
                .buttonStyle(PCSecondaryButtonStyle())
                .confirmationDialog("Remove this trip?", isPresented: $confirmRemove, titleVisibility: .visible) {
                    Button("Not my trip", role: .destructive) {
                        model.removeTrip(trip)
                        dismiss()
                    }
                } message: {
                    Text("It leaves your stats, globe and video. You can bring it back from Removed.")
                }
                .padding(.top, 6)
            }
            .padding(.horizontal, 16).padding(.bottom, 110)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
    }
}

/// "How did you get there?" — the transport of a leg, changeable in one tap.
struct TransportMenu: View {
    @Environment(AppModel.self) private var model
    let leg: Leg
    var body: some View {
        Menu {
            Section("How did you get there?") {
                ForEach(Transport.allCases, id: \.self) { t in
                    Button {
                        withAnimation(Motion.select) { model.setTransport(leg, to: t) }
                    } label: {
                        if t == leg.transport { Label(t.title, systemImage: "checkmark") } else { Label(t.title, systemImage: t.symbol) }
                    }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: leg.transport.symbol).font(.system(size: 11, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                Text("\(leg.transport.title) · \(Int(leg.distanceKm).formatted()) km")
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold)).opacity(0.7)
            }
            .font(.system(.caption, design: .rounded, weight: .semibold))
            .foregroundStyle(Color(Theme.color(for: leg.transport.kind)))
            .padding(.horizontal, 10).padding(.vertical, 6)
            .background(Capsule().fill(Color(Theme.color(for: leg.transport.kind)).opacity(0.14)))
        }
        .accessibilityLabel("Travelled by \(leg.transport.title). Change")
        .sensoryFeedback(.selection, trigger: leg.transport)
    }
}

struct StopRow: View {
    @Environment(AppModel.self) private var model
    let visit: Visit
    let inbound: Leg?
    let isLast: Bool
    var canRemove = true
    let onPhoto: (Int) -> Void
    var onChoose: (() -> Void)? = nil

    var body: some View {
        let hero = model.heroPhoto(for: visit)
        HStack(alignment: .top, spacing: 14) {
            VStack(spacing: 0) {
                Image(systemName: inbound?.transport.symbol ?? "mappin")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.pcInk)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(Color(Theme.color(for: (inbound?.transport ?? .flight).kind))))
                    .contentTransition(.symbolEffect(.replace))
                if !isLast { Rectangle().fill(Color.pcStroke).frame(width: 2).frame(maxHeight: .infinity) }
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("\(model.place(visit.placeID)?.name?.flag ?? "") \(model.label(visit.placeID))")
                        .font(.system(.headline, design: .rounded, weight: .bold))
                    Spacer()
                    Text(visit.start.pcRange(to: visit.end)).font(.caption).foregroundStyle(Color.pcSecondary)
                    if canRemove {
                        Menu {
                            if let onChoose { Button { onChoose() } label: { Label("Choose video photo", systemImage: "star") } }
                            Button(role: .destructive) { withAnimation(Motion.select) { model.removeStop(visit) } } label: {
                                Label("Remove this stop", systemImage: "minus.circle")
                            }
                        } label: {
                            Image(systemName: "ellipsis").font(.system(size: 14, weight: .bold)).foregroundStyle(Color.pcSecondary)
                                .frame(width: 30, height: 30).contentShape(Rectangle())
                        }
                        .accessibilityLabel("More for \(model.label(visit.placeID))")
                    }
                }
                if let inbound { TransportMenu(leg: inbound) }
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(visit.photoIDs.prefix(20).enumerated()), id: \.element) { i, id in
                            Button { onPhoto(i) } label: {
                                LibraryPhoto(id: id, size: CGSize(width: 90, height: 90))
                                    .frame(width: 78, height: 78)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(alignment: .topTrailing) {
                                        if id == hero {
                                            Image(systemName: "star.fill").font(.system(size: 9, weight: .black))
                                                .foregroundStyle(Color.pcInk).padding(4)
                                                .background(Circle().fill(Color.pcLime)).padding(4)
                                                .transition(.scale.combined(with: .opacity))
                                        }
                                    }
                            }
                            .buttonStyle(PressScaleStyle(scale: 0.95))
                            .contextMenu {
                                Button { withAnimation(Motion.pop) { model.pickPhoto(id, for: visit) } } label: {
                                    Label("Show in video", systemImage: "star")
                                }
                            }
                        }
                    }
                    .animation(Motion.pop, value: hero)
                }
                if let onChoose {
                    Button(action: onChoose) {
                        HStack(spacing: 10) {
                            LibraryPhoto(id: hero, size: CGSize(width: 60, height: 60))
                                .frame(width: 30, height: 30)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.white.opacity(0.5), lineWidth: 1))
                                .id(hero)
                                .transition(.scale.combined(with: .opacity))
                            Text("Change video photo")
                                .font(.system(.subheadline, design: .rounded, weight: .bold))
                            Spacer(minLength: 4)
                            Image(systemName: "photo.on.rectangle.angled").font(.system(size: 14, weight: .bold))
                        }
                        .foregroundStyle(Color.pcInk)
                        .padding(.leading, 6).padding(.trailing, 14).padding(.vertical, 6)
                        .background(Capsule().fill(Color.pcLilac))
                        .fixedSize(horizontal: true, vertical: false)
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.96))
                    .animation(Motion.pop, value: hero)
                    .accessibilityLabel("Change video photo for \(model.label(visit.placeID))")
                }
            }
            .padding(.bottom, 18)
        }
    }
}

/// The last leg back home, so its transport can be fixed too.
private struct HomeReturnRow: View {
    let leg: Leg
    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: "house.fill")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color.pcInk)
                .frame(width: 32, height: 32)
                .background(Circle().fill(Color.pcLime))
            VStack(alignment: .leading, spacing: 8) {
                Text("Back home").font(.system(.headline, design: .rounded, weight: .bold))
                TransportMenu(leg: leg)
            }
            Spacer()
        }
        .padding(.bottom, 8)
    }
}

// MARK: - Strays

/// A doubtful photo at home in the middle of this trip (often a friend's, sent while you were
/// away). It's kept out of the trip until you say whether it's yours.
private struct HeldStrayCard: View {
    @Environment(AppModel.self) private var model
    let visit: Visit
    var body: some View {
        let n = visit.photoIDs.count
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                LibraryPhoto(id: visit.photoIDs.first, size: CGSize(width: 110, height: 110))
                    .frame(width: 56, height: 56)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(n) photo\(n == 1 ? "" : "s") at home, \(visit.start.formatted(.dateTime.month(.abbreviated).day()))")
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                    Text("Taken while you were away, so it's left out of this trip. Yours?")
                        .font(.caption).foregroundStyle(Color.pcSecondary)
                }
            }
            HStack(spacing: 10) {
                Button { withAnimation(Motion.select) { model.reject(visit) } } label: { Text("Not me").frame(maxWidth: .infinity) }
                    .buttonStyle(PCSecondaryButtonStyle())
                Button { withAnimation(Motion.select) { model.confirm(visit) } } label: { Text("I was home").frame(maxWidth: .infinity) }
                    .buttonStyle(PCSecondaryButtonStyle())
            }
        }
        .padding(14).pcCard(radius: 22)
    }
}

/// This trip and the next are split by a short stay at home with only a few photos: maybe
/// they were one trip. Joining puts those photos in Removed (Undo splits them again).
private struct JoinTripsCard: View {
    @Environment(AppModel.self) private var model
    let trip: Trip
    let stay: Visit
    var body: some View {
        let n = stay.photoIDs.count
        HStack(spacing: 12) {
            Image(systemName: "link").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.pcInk)
                .frame(width: 36, height: 36).background(Circle().fill(Color.pcLime))
            VStack(alignment: .leading, spacing: 2) {
                Text("One trip with the next?").font(.system(.subheadline, design: .rounded, weight: .bold))
                Text("Only \(n) photo\(n == 1 ? "" : "s") at home split them, on \(stay.start.formatted(.dateTime.month(.abbreviated).day())).")
                    .font(.caption).foregroundStyle(Color.pcSecondary)
            }
            Spacer(minLength: 4)
            Button("Join") { withAnimation(Motion.select) { model.joinWithNextTrip(trip) } }
                .font(.system(.subheadline, design: .rounded, weight: .heavy))
                .foregroundStyle(Color.pcInk)
                .padding(.horizontal, 16).padding(.vertical, 8)
                .background(Capsule().fill(Color.pcLime))
                .buttonStyle(PressScaleStyle())
                .accessibilityHint("Takes the photos at home in between out, so both trips become one")
        }
        .padding(14).pcCard(radius: 22)
    }
}

// MARK: - Photo choice

/// Pick which photo pops up when the video arrives at a stop.
struct PhotoChoiceSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let visit: Visit

    var body: some View {
        let hero = model.heroPhoto(for: visit)
        let picked = visit.photoIDs.contains { model.pickedPhotos.contains($0) }
        NavigationStack {
            ZStack {
                Color.pcInk.ignoresSafeArea()
                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        Text("Pops up as a polaroid when the video arrives in \(model.label(visit.placeID)).")
                            .font(.footnote).foregroundStyle(Color.pcSecondary)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 3), spacing: 6) {
                            ForEach(visit.photoIDs, id: \.self) { id in
                                Button {
                                    withAnimation(Motion.pop) { model.pickPhoto(id, for: visit) }
                                } label: {
                                    LibraryPhoto(id: id, size: CGSize(width: 220, height: 220))
                                        .aspectRatio(1, contentMode: .fill)
                                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous)
                                            .stroke(id == hero ? Color.pcLime : .clear, lineWidth: 3))
                                        .overlay(alignment: .topTrailing) {
                                            if id == hero {
                                                Image(systemName: "checkmark").font(.system(size: 11, weight: .black))
                                                    .foregroundStyle(Color.pcInk).padding(6)
                                                    .background(Circle().fill(Color.pcLime)).padding(6)
                                                    .transition(.scale.combined(with: .opacity))
                                            }
                                        }
                                        .scaleEffect(id == hero ? 0.96 : 1)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(id == hero ? "Chosen photo" : "Photo")
                                .accessibilityAddTraits(id == hero ? .isSelected : [])
                            }
                        }
                    }
                    .padding(16)
                }
            }
            .navigationTitle("\(model.place(visit.placeID)?.name?.flag ?? "") \(model.label(visit.placeID))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    if picked { Button("Auto") { withAnimation(Motion.pop) { model.pickPhoto(nil, for: visit) } } }
                }
                ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.bold() }
            }
            .sensoryFeedback(.selection, trigger: hero)
        }
        .preferredColorScheme(.dark)
    }
}
