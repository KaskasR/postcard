import SwiftUI
import TripCore

struct PlaceSelection: Identifiable, Hashable { let id: Int }

/// "Google Earth" for your year: spin the globe, tap any spot to see your photos there.
struct ExploreView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(GlobeStyle.storageKey) private var styleRaw = GlobeStyle.satellite.rawValue
    @State private var globe: ExploreGlobe?
    @State private var selection: PlaceSelection?
    @State private var showList = false
    @State private var showCustomize = false

    var body: some View {
        ZStack(alignment: .top) {
            Color.black.ignoresSafeArea()
            if let globe {
                ExploreGlobeView(globe: globe).ignoresSafeArea()
                    .id(ObjectIdentifier(globe))   // a new look builds a new globe: swap the view too
            }
            header
        }
        .task(id: "\(styleRaw)-\(model.revision)-\(model.reelOptions.palette.rawValue)-\(model.reelOptions.separateTrails)") { build() }
        .sheet(item: $selection, onDismiss: { globe?.select(nil) }) { sel in
            PlaceDetailView(placeID: sel.id)
                .presentationDetents([.fraction(0.45), .large])
                .presentationBackgroundInteraction(.enabled(upThrough: .fraction(0.45)))
                .presentationBackground(Color.pcInk)
                .presentationCornerRadius(32)
        }
        .sheet(isPresented: $showCustomize) {
            @Bindable var model = model
            ReelCustomizeView(options: $model.reelOptions, styleRaw: $styleRaw, source: .year, forGlobe: true)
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
    }

    private func build() {
        guard let tl = model.timeline else { return }
        let g = ExploreGlobe(timeline: tl, routes: model.routes, labels: { model.label($0) },
                             style: GlobeStyle(rawValue: styleRaw) ?? .satellite, options: model.reelOptions,
                             camera: globe?.cameraState)
        g.onSelect = { id in
            Task { @MainActor in if let id { select(id) } }
        }
        globe = g
    }

    private func select(_ id: Int) {
        globe?.select(id)
        selection = PlaceSelection(id: id)
    }

    private var header: some View {
        let tl = model.timeline
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Your \(String(model.year)) globe").font(.system(.headline, design: .rounded, weight: .bold))
                Text("\(tl?.usedPlaceIDs.count ?? 0) places · \(tl?.stats.countries.count ?? 0) countries")
                    .font(.caption).foregroundStyle(Color.pcSecondary).lineLimit(1)
            }
            Spacer()
            CircleIconButton(systemName: "slider.horizontal.3") { showCustomize = true }
                .accessibilityLabel("Customise")
            CircleIconButton(systemName: "list.bullet") { showList = true }
            CircleIconButton(systemName: "house.fill") {
                if let h = tl?.homePlaceID { select(h) }
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .pcGlass(radius: 26)
        .padding(.horizontal, 14).padding(.top, 6)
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
