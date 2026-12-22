import SwiftUI
import TripCore

struct PlaceSelection: Identifiable, Hashable { let id: Int }

/// Every photo of the year on a map, each where it was taken, with your travel lines on
/// top. A satellite globe when zoomed out, Apple Maps all the way down to the street.
struct ExploreView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(MapLook.storageKey) private var lookRaw = MapLook.satellite.rawValue
    @AppStorage("mapLastFlat") private var lastFlatRaw = MapLook.dark.rawValue
    @AppStorage("mapLastGlobe") private var lastGlobeRaw = MapLook.satellite.rawValue
    @AppStorage("mapShowLines") private var showLines = true
    @AppStorage("globeFriends") private var friendsMode = false
    @Namespace private var modeNS
    @State private var controller = PhotoMapController()
    @State private var groups: [PhotoGroup] = []
    @State private var groupsKey = ""
    @State private var lines: [MapLine] = []
    @State private var linesKey = ""
    @State private var picked: PickedPhotos?
    @State private var selection: PlaceSelection?
    @State private var showList = false
    @State private var showLook = false

    private var look: MapLook { MapLook(rawValue: lookRaw) ?? .satellite }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            if friendsMode {
                FriendsMapView(globe: look.isGlobe)
            } else if !groupsKey.isEmpty {
                PhotoMapView(groups: groups, groupsKey: groupsKey, lines: showLines ? lines : [],
                             linesKey: linesKey + (showLines ? "" : "-off"), places: placePins, placesKey: groupsKey,
                             look: look, start: homeCoordinate, controller: controller,
                             onSelect: { ids, c in picked = PickedPhotos(ids: ids, coordinate: c) },
                             onPlace: { id in selection = PlaceSelection(id: id) })
                .ignoresSafeArea()
            }
            VStack(spacing: 8) {
                if !friendsMode { header.transition(.move(edge: .top).combined(with: .opacity)) }
                modeSwitch
            }
            .padding(.top, friendsMode ? 6 : 0)
            .animation(Motion.select, value: friendsMode)
        }
        .sensoryFeedback(.selection, trigger: friendsMode)
        .task(id: "\(model.scopeKey)-\(model.revision)") { buildPhotos() }
        .task(id: "\(model.revision)-\(model.reelOptions.palette.rawValue)-\(model.reelOptions.separateTrails)") { buildLines() }
        .sheet(item: $picked) { p in
            PhotoGroupSheet(ids: p.ids, coordinate: p.coordinate) { coords in
                picked = nil
                controller.show(coords)
            }
            .presentationDetents([.fraction(0.5), .large])
            .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.5)))
            .presentationBackground(Color.pcInk)
            .presentationCornerRadius(32)
        }
        .sheet(item: $selection) { sel in
            PlaceDetailView(placeID: sel.id)
                .presentationDetents([.fraction(0.45), .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.45)))
                .presentationBackground(Color.pcInk)
                .presentationCornerRadius(32)
        }
        .sheet(isPresented: $showLook) {
            @Bindable var model = model
            MapLookView(options: $model.reelOptions, lookRaw: $lookRaw, showLines: $showLines)
                .presentationDetents([.medium, .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                .presentationBackground(Color.pcInk.opacity(0.97))
                .presentationCornerRadius(30)
        }
        .sheet(isPresented: $showList) {
            PlaceListView { id in showList = false; select(id) }
                .presentationDetents([.medium, .large])
                .presentationBackground(Color.pcInk)
        }
        .onChange(of: lookRaw) { _, new in
            guard let l = MapLook(rawValue: new) else { return }
            if l.isGlobe { lastGlobeRaw = new } else { lastFlatRaw = new }
        }
        .sensoryFeedback(.selection, trigger: lookRaw)
        .sensoryFeedback(.selection, trigger: showLines)
    }

    /// A tag for every place a trip took you (not home): tap it for all its photos.
    private var placePins: [PlacePin] {
        guard let tl = model.timeline else { return [] }
        let away = Set(tl.trips.flatMap { tl.visits(in: $0) }.map(\.placeID)).subtracting([tl.homePlaceID].compactMap { $0 })
        return tl.usedPlaceIDs.filter(away.contains).compactMap { id in
            guard let place = model.place(id) else { return nil }
            let photos = tl.stays(at: id).reduce(0) { $0 + $1.photoIDs.count }
            return PlacePin(id: id, coordinate: place.center, title: model.label(id), flag: place.name?.flag ?? "📍", photos: photos)
        }
    }

    private var homeCoordinate: Coordinate? {
        model.timeline?.homePlaceID.flatMap { model.place($0)?.center }
    }

    private func buildPhotos() {
        let pts = model.visiblePoints, picks = model.pickedPhotos
        let key = "\(model.scopeKey)-\(model.revision)"
        Task.detached(priority: .userInitiated) {
            let g = PhotoGroup.make(pts, picks: picks)
            await MainActor.run { groups = g; groupsKey = key }
        }
    }

    private func buildLines() {
        guard let tl = model.timeline else { lines = []; return }
        lines = MapLine.make(tl, routes: model.routes, options: model.reelOptions)
        linesKey = "\(model.revision)-\(model.reelOptions.palette.rawValue)-\(model.reelOptions.separateTrails)"
    }

    private func select(_ id: Int) {
        if let c = model.place(id)?.center { controller.fly(to: c, distance: id == model.timeline?.homePlaceID ? 120_000 : 80_000) }
        selection = PlaceSelection(id: id)
    }

    /// Me: your photos and travel lines. Friends: their postcards. (Lines only make sense for you.)
    private var modeSwitch: some View {
        HStack(spacing: 2) {
            ForEach([false, true], id: \.self) { friends in
                Button {
                    friendsMode = friends
                } label: {
                    HStack(spacing: 6) {
                        PMIcon(kind: friends ? .friends : .homeBase, size: 16, color: friendsMode == friends ? .pcInk : .white)
                        Text(friends ? "Friends" : "Me").font(.system(.subheadline, design: .rounded, weight: .bold))
                    }
                    .foregroundStyle(friendsMode == friends ? Color.pcInk : .white)
                    .padding(.horizontal, 16).frame(height: 38)
                    .background {
                        if friendsMode == friends { Capsule().fill(Color.white).matchedGeometryEffect(id: "mode", in: modeNS) }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(friends ? "Friends' postcards" : "My map")
                .accessibilityAddTraits(friendsMode == friends ? .isSelected : [])
            }
        }
        .padding(4)
        .background(Capsule().fill(Color.pcInk.opacity(0.55)))
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(Capsule().stroke(Color.white.opacity(0.12), lineWidth: 1))
    }

    private var header: some View {
        let tl = model.timeline
        let photos = model.visiblePoints.count
        return HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(model.isAllYears ? "Your map" : "Your \(String(model.year)) map").font(.system(.headline, design: .rounded, weight: .bold))
                Text("\(photos.formatted()) photos · \(tl?.stats.countries.count ?? 0) countries")
                    .font(.caption).foregroundStyle(Color.pcSecondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            CircleIconButton(systemName: showLines ? "point.topleft.down.to.point.bottomright.curvepath.fill"
                                                   : "point.topleft.down.to.point.bottomright.curvepath", size: 40) {
                withAnimation(.snappy) { showLines.toggle() }
            }
            .opacity(showLines ? 1 : 0.6)
            .accessibilityLabel(showLines ? "Hide travel lines" : "Show travel lines")
            CircleIconButton(systemName: look.isGlobe ? "map.fill" : "globe.americas.fill", size: 40) {
                lookRaw = look.isGlobe ? lastFlatRaw : lastGlobeRaw
            }
            .accessibilityLabel(look.isGlobe ? "Switch to flat map" : "Switch to globe")
            CircleIconButton(systemName: "slider.horizontal.3", size: 40) { showLook = true }
                .accessibilityLabel("Map look")
            CircleIconButton(systemName: "list.bullet", size: 40) { showList = true }
                .accessibilityLabel("Places")
        }
        .padding(.leading, 16).padding(.trailing, 10).padding(.vertical, 10)
        .pcGlass(radius: 26)
        .padding(.horizontal, 14).padding(.top, 6)
    }
}

struct PickedPhotos: Identifiable {
    let id = UUID()
    let ids: [String]
    let coordinate: Coordinate
}

/// The photos under a pin: where and when, every photo, and a way to zoom in on them.
struct PhotoGroupSheet: View {
    @Environment(AppModel.self) private var model
    let ids: [String]
    let coordinate: Coordinate
    let onZoom: ([Coordinate]) -> Void
    @State private var viewer: PhotoViewerItem?
    private let columns = [GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3)]

    var body: some View {
        let set = Set(ids)
        let pts = model.visiblePoints.filter { set.contains($0.id) }.sorted { $0.date > $1.date }
        let (place, others) = places(pts)
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("\(place.map { model.place($0)?.name?.flag ?? "📍" } ?? "📍") \(place.map { model.label($0) } ?? "Photos here")")
                            .font(.pcDisplay(26)).lineLimit(2).minimumScaleFactor(0.7)
                        if others > 0 {
                            Text("and \(others) more place\(others == 1 ? "" : "s") nearby").font(.subheadline.weight(.semibold))
                                .foregroundStyle(Color.pcLilac)
                        }
                        if let first = pts.last?.date, let last = pts.first?.date {
                            Text("\(pts.count) photo\(pts.count == 1 ? "" : "s") · \(first.pcRange(to: last))")
                                .font(.subheadline).foregroundStyle(Color.pcSecondary)
                        }
                    }
                    Spacer()
                    if spread(pts) > 150 {
                        Button { onZoom(pts.map(\.coordinate)) } label: {
                            Label("Zoom in", systemImage: "plus.magnifyingglass")
                                .font(.system(.subheadline, design: .rounded, weight: .bold))
                                .padding(.horizontal, 12).padding(.vertical, 8)
                                .background(Capsule().fill(Color.pcRaised))
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
                LazyVGrid(columns: columns, spacing: 3) {
                    ForEach(Array(pts.enumerated()), id: \.element.id) { i, p in
                        Button { viewer = PhotoViewerItem(ids: pts.map(\.id), index: i) } label: {
                            LibraryPhoto(id: p.id, size: CGSize(width: 130, height: 130))
                                .aspectRatio(1, contentMode: .fill)
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(20).padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .fullScreenCover(item: $viewer) { PhotoViewer(item: $0) }
    }

    /// The trip place most of these photos belong to (each photo goes to the nearest place
    /// within 60 km), and how many other places the rest belong to.
    private func places(_ pts: [PhotoPoint]) -> (Int?, Int) {
        guard let tl = model.timeline else { return (nil, 0) }
        let ids = tl.usedPlaceIDs
        var counts: [Int: Int] = [:]
        var lastCell = "", lastPlace: Int?
        for p in pts {
            // Neighbouring photos are usually at the same place: skip the search for them.
            let cell = "\(Int(p.coordinate.latitude * 10)),\(Int(p.coordinate.longitude * 10))"
            if cell != lastCell {
                lastCell = cell
                lastPlace = ids.min { tl.places[$0].center.distanceKm(to: p.coordinate) < tl.places[$1].center.distanceKm(to: p.coordinate) }
                    .flatMap { tl.places[$0].center.distanceKm(to: p.coordinate) < 60 ? $0 : nil }
            }
            if let lastPlace { counts[lastPlace, default: 0] += 1 }
        }
        let top = counts.max { $0.value < $1.value }?.key
        return (top, max(counts.count - 1, 0))
    }

    /// How far apart the photos are, in metres.
    private func spread(_ pts: [PhotoPoint]) -> Double {
        guard let f = pts.first else { return 0 }
        return pts.map { $0.coordinate.distanceKm(to: f.coordinate) * 1000 }.max() ?? 0
    }
}

/// The map's look: Apple Maps style, line colours and which lines to draw.
struct MapLookView: View {
    @Binding var options: ReelOptions
    @Binding var lookRaw: String
    @Binding var showLines: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Map")
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 10) {
                            ForEach(MapLook.allCases) { l in
                                MapLookTile(look: l, selected: l.rawValue == lookRaw) {
                                    withAnimation(Motion.select) { lookRaw = l.rawValue }
                                }
                            }
                        }
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Line colours")
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 10) {
                                ForEach(RoutePalette.allCases) { p in
                                    PaletteChip(palette: p, selected: p == options.palette) {
                                        withAnimation(Motion.select) { options.palette = p }
                                    }
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                        .padding(.horizontal, -20)
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        SectionHeader(title: "Lines")
                        VStack(spacing: 0) {
                            LookToggle(title: "Travel lines", subtitle: "Your flights, drives and trains between places",
                                       icon: "point.topleft.down.to.point.bottomright.curvepath.fill", value: $showLines)
                            Rectangle().fill(Color.pcStroke).frame(height: 1).padding(.leading, 56)
                            LookToggle(title: "Separate flight arcs", subtitle: "Each repeat flight and the way back get their own arc. Repeat drives brighten the same road.",
                                       icon: "airplane", value: $options.separateTrails)
                                .disabled(!showLines).opacity(showLines ? 1 : 0.5)
                        }
                        .pcCard(radius: 22)
                    }
                    Text("The video's globe has its own looks: open a video and tap Customise.")
                        .font(.caption).foregroundStyle(Color.pcSecondary)
                }
                .padding(20)
            }
            .scrollIndicators(.hidden)
            .navigationTitle("Map look")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() }.bold() } }
        }
        .tint(.pcLilac)
        .preferredColorScheme(.dark)
    }
}

struct MapLookTile: View {
    let look: MapLook
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: look.symbol).font(.system(size: 18, weight: .bold)).foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(LinearGradient(colors: look.tint, startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(look.title).font(.system(.subheadline, design: .rounded, weight: .bold)).lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Text(look.subtitle).font(.caption2).foregroundStyle(Color.pcSecondary)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .pcCard(radius: 18, fill: selected ? Color.pcRaised : Color.pcPlum)
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(selected ? Color.pcLilac : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(look.title), \(look.subtitle)")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct LookToggle: View {
    let title: String, subtitle: String, icon: String
    @Binding var value: Bool
    var body: some View {
        Toggle(isOn: $value.animation(Motion.select)) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 14, weight: .bold))
                    .foregroundStyle(value ? Color.pcInk : Color.pcSecondary)
                    .frame(width: 32, height: 32)
                    .background(Circle().fill(value ? Color.pcLime : Color.pcRaised))
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(.subheadline, design: .rounded, weight: .semibold))
                    Text(subtitle).font(.caption).foregroundStyle(Color.pcSecondary)
                }
            }
        }
        .tint(.pcLime)
        .padding(.horizontal, 12).padding(.vertical, 12)
    }
}

/// All places as a list (an accessible way into the same detail pages).
struct PlaceListView: View {
    @Environment(AppModel.self) private var model
    let onPick: (Int) -> Void
    var body: some View {
        NavigationStack {
            List {
                if let tl = model.timeline {
                    ForEach(tl.usedPlaceIDs, id: \.self) { id in
                        let stays = tl.stays(at: id)
                        Button { onPick(id) } label: {
                            HStack(spacing: 12) {
                                Text(model.place(id)?.name?.flag ?? "📍").font(.title2)
                                VStack(alignment: .leading) {
                                    Text(model.label(id)).font(.headline)
                                    Text("\(stays.count) stay\(stays.count == 1 ? "" : "s") · \(stays.reduce(0) { $0 + $1.photoIDs.count }) photos")
                                        .font(.caption).foregroundStyle(Color.pcSecondary)
                                }
                                Spacer()
                                if id == tl.homePlaceID { Text("HOME").font(.caption2.bold()).foregroundStyle(Color.pcLime) }
                            }
                        }
                        .listRowBackground(Color.pcPlum)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .navigationTitle("Places")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}

// MARK: - Place detail

/// Every photo you took at a place, sectioned by stay. Home is split by the trips in
/// between (Jan 1–Feb 1, Mar 2–…). Photos come straight from the library by id.
struct PlaceDetailView: View {
    @Environment(AppModel.self) private var model
    let placeID: Int
    @State private var viewer: PhotoViewerItem?

    private let columns = [GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3), GridItem(.flexible(), spacing: 3)]

    var body: some View {
        let tl = model.timeline
        let stays = tl?.stays(at: placeID) ?? []
        let name = model.place(placeID)?.name
        let isHome = tl?.homePlaceID == placeID
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 8) {
                            Text(name?.flag ?? "📍").font(.system(size: 30))
                            if isHome {
                                Text("HOME").font(.caption2.weight(.heavy)).foregroundStyle(Color.pcInk)
                                    .padding(.horizontal, 8).padding(.vertical, 4).background(Capsule().fill(Color.pcLime))
                            }
                        }
                        Text(model.label(placeID)).font(.pcDisplay(30))
                        Text([name?.region, name?.country].compactMap { $0 }.joined(separator: ", "))
                            .font(.subheadline).foregroundStyle(Color.pcSecondary)
                    }
                    Spacer()
                }
                HStack(spacing: 10) {
                    StatTile(value: "\(stays.count)", label: stays.count == 1 ? "stay" : "stays", systemImage: "calendar", tint: .pcLilac)
                    let photos = stays.reduce(0) { $0 + $1.photoIDs.count }, d = days(stays)
                    StatTile(value: "\(photos)", label: photos == 1 ? "photo" : "photos", systemImage: "photo.fill", tint: .pcPink)
                    StatTile(value: "\(d)", label: d == 1 ? "day" : "days", systemImage: "sun.max.fill", tint: .pcLime)
                }
                ForEach(stays.reversed()) { stay in
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text(stay.start.pcRange(to: stay.end)).font(.system(.headline, design: .rounded, weight: .bold))
                            Spacer()
                            Text("\(stay.photoIDs.count) photos").font(.caption).foregroundStyle(Color.pcSecondary)
                        }
                        LazyVGrid(columns: columns, spacing: 3) {
                            ForEach(Array(stay.photoIDs.enumerated()), id: \.element) { idx, id in
                                Button { viewer = PhotoViewerItem(ids: stay.photoIDs, index: idx) } label: {
                                    LibraryPhoto(id: id, size: CGSize(width: 130, height: 130))
                                        .aspectRatio(1, contentMode: .fill)
                                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .padding(20)
            .padding(.bottom, 40)
        }
        .scrollIndicators(.hidden)
        .fullScreenCover(item: $viewer) { PhotoViewer(item: $0) }
    }

    private func days(_ stays: [Visit]) -> Int {
        let cal = Calendar.current
        return stays.reduce(0) { $0 + (cal.dateComponents([.day], from: cal.startOfDay(for: $1.start), to: cal.startOfDay(for: $1.end)).day ?? 0) + 1 }
    }
}

// MARK: - Photo viewer

struct PhotoViewerItem: Identifiable {
    let id = UUID()
    let ids: [String]
    let index: Int
}

/// Full-screen swipeable photos. Full resolution is requested only for the one on screen.
struct PhotoViewer: View {
    let item: PhotoViewerItem
    @Environment(\.dismiss) private var dismiss
    @State private var index: Int

    init(item: PhotoViewerItem) {
        self.item = item
        _index = State(initialValue: item.index)
    }

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            TabView(selection: $index) {
                ForEach(Array(item.ids.enumerated()), id: \.offset) { i, id in
                    FullPhoto(id: id).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .ignoresSafeArea()
            HStack {
                CircleIconButton(systemName: "xmark") { dismiss() }
                Spacer()
                Text("\(index + 1) of \(item.ids.count)").font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .padding(.horizontal, 12).padding(.vertical, 8).background(Capsule().fill(Color.pcInk.opacity(0.6)))
            }
            .padding(.horizontal, 18).padding(.top, 8)
        }
        .statusBarHidden()
    }
}

struct FullPhoto: View {
    let id: String
    @State private var image: UIImage?
    @State private var date: Date?
    var body: some View {
        ZStack(alignment: .bottom) {
            if let image {
                Image(uiImage: image).resizable().scaledToFit().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if let date {
                Text(date.formatted(date: .abbreviated, time: .shortened))
                    .font(.footnote.weight(.semibold)).padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Capsule().fill(Color.pcInk.opacity(0.6))).padding(.bottom, 40)
            }
        }
        .task {
            let screen = UIScreen.main.bounds.size, s = UIScreen.main.scale
            // Quick thumbnail first, then the sharp version.
            image = await PhotoLoader.shared.image(id: id, size: CGSize(width: 300, height: 300), contentMode: .aspectFit)
            date = PhotoLoader.shared.date(id: id)
            if let big = await PhotoLoader.shared.image(id: id, size: CGSize(width: screen.width * s, height: screen.height * s), contentMode: .aspectFit) {
                image = big
            }
        }
    }
}
