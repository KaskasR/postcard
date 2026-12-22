import SwiftUI
import Photos
import TripCore

/// Making a postcard: pick Today / This week / a trip, keep the photos you like, add a line, send.
struct ComposerView: View {
    @Environment(AppModel.self) private var model
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss

    var startKind: PostcardKind = .week
    @State private var kind: PostcardKind = .week
    @State private var trip: TripSummary?
    @State private var candidates: [DraftPhoto] = []
    @State private var selected: [String] = []
    @State private var title = ""
    @State private var titleEdited = false
    @State private var caption = ""
    @State private var neighbourhood = false
    @State private var neighbourhoodTouched = false
    @State private var loading = true
    @State private var sent = false
    @State private var confirmDiscard = false
    @FocusState private var focus: Field?
    enum Field { case title, caption }

    private static let maxPhotos = 10

    var body: some View {
        NavigationStack {
            ZStack {
                PCBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 20) {
                        kindPicker
                        if kind == .trip { tripPicker }
                        photoGrid
                        words
                        if !chosen.isEmpty { mapPreview }
                        privacy
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 8)
                    .padding(.bottom, 130)
                }
                .scrollDismissesKeyboard(.interactively)
                VStack { Spacer(); sendBar }
                if sent { AirmailSend().transition(.opacity) }
            }
            .navigationTitle("New postcard")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { if selected.isEmpty && caption.isEmpty { dismiss() } else { confirmDiscard = true } }
                        .foregroundStyle(.white)
                }
                ToolbarItem(placement: .keyboard) {
                    HStack { Spacer(); Button("Done") { focus = nil }.bold() }
                }
            }
            .confirmationDialog("Discard this postcard?", isPresented: $confirmDiscard, titleVisibility: .visible) {
                Button("Discard", role: .destructive) { dismiss() }
                Button("Keep editing", role: .cancel) {}
            }
        }
        .interactiveDismissDisabled(!selected.isEmpty || social.posting)
        .task {
            kind = startKind
            if kind == .trip, trip == nil { trip = trips.first }
            await load()
        }
    }

    // MARK: Pieces

    private var kindPicker: some View {
        HStack(spacing: 8) {
            ForEach(PostcardKind.allCases, id: \.self) { k in
                Chip(title: label(k), selected: kind == k) {
                    guard kind != k else { return }
                    kind = k
                    if k == .trip, trip == nil { trip = trips.first }
                    Task { await load() }
                }
            }
        }
    }

    private func label(_ k: PostcardKind) -> String {
        switch k { case .today: return "Today"; case .week: return "This week"; case .trip: return "A trip" }
    }

    private var trips: [TripSummary] {
        guard let tl = model.timeline else { return [] }
        return Insights.trips(tl, picks: model.pickedPhotos) { model.label($0) }.sorted { $0.trip.start > $1.trip.start }
    }

    @ViewBuilder private var tripPicker: some View {
        if trips.isEmpty {
            Text("No trips found in \(model.yearTitle) yet. Pick Today or This week instead.")
                .font(.subheadline).foregroundStyle(Color.pcSecondary)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(trips) { t in
                        Button {
                            trip = t
                            Task { await load() }
                        } label: {
                            HStack(spacing: 10) {
                                LibraryPhoto(id: t.heroPhotoID, size: CGSize(width: 90, height: 90))
                                    .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.title).font(.system(.subheadline, design: .rounded, weight: .bold)).lineLimit(1)
                                    Text(t.trip.start.pcRange(to: t.trip.end)).font(.caption).foregroundStyle(Color.pcSecondary)
                                }
                            }
                            .padding(8).padding(.trailing, 8)
                            .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(trip?.id == t.id ? Color.pcLilac.opacity(0.25) : Color.pcRaised))
                            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(trip?.id == t.id ? Color.pcLilac : Color.pcStroke, lineWidth: trip?.id == t.id ? 2 : 1))
                        }
                        .buttonStyle(PressScaleStyle())
                        .foregroundStyle(.white)
                    }
                }
                .padding(.horizontal, 20)
            }
            .padding(.horizontal, -20)
        }
    }

    private var photoGrid: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(selected.isEmpty ? "Pick your photos" : "\(selected.count) of \(Self.maxPhotos) photos")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .contentTransition(.numericText())
                Spacer()
                if !selected.isEmpty {
                    Button("Clear") { withAnimation(Motion.select) { selected = [] } }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.pcLilac)
                }
            }
            if loading {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                    ForEach(0..<6, id: \.self) { _ in Color.pcRaised.aspectRatio(1, contentMode: .fit).shimmer() }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            } else if candidates.isEmpty {
                Text(emptyText).font(.subheadline).foregroundStyle(Color.pcSecondary)
                    .frame(maxWidth: .infinity).padding(24).pcCard(radius: 18)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 3), spacing: 4) {
                    ForEach(candidates) { p in
                        let n = selected.firstIndex(of: p.id).map { $0 + 1 }
                        Button { toggle(p.id) } label: {
                            Color.clear.aspectRatio(1, contentMode: .fit)
                                .overlay(LibraryPhoto(id: p.id, size: CGSize(width: 260, height: 260)))
                                .clipped()
                                .overlay(n == nil ? Color.black.opacity(0.25) : Color.clear)
                                .overlay(alignment: .topTrailing) {
                                    ZStack {
                                        Circle().fill(n == nil ? Color.black.opacity(0.3) : Color.pcLime)
                                        Circle().stroke(Color.white, lineWidth: n == nil ? 1.5 : 0)
                                        if let n { Text("\(n)").font(.system(size: 13, weight: .heavy, design: .rounded)).foregroundStyle(Color.pcInk) }
                                    }
                                    .frame(width: 26, height: 26).padding(6)
                                }
                                .overlay(alignment: .bottomLeading) {
                                    if p.lat == nil {
                                        Image(systemName: "location.slash.fill").font(.system(size: 10, weight: .bold))
                                            .padding(5).background(Circle().fill(Color.black.opacity(0.5))).padding(6)
                                    }
                                }
                        }
                        .buttonStyle(PressScaleStyle(scale: 0.95))
                        .accessibilityLabel("Photo from \(p.date.formatted(date: .abbreviated, time: .shortened))")
                        .accessibilityAddTraits(n != nil ? .isSelected : [])
                    }
                }
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .sensoryFeedback(.selection, trigger: selected)
            }
        }
    }

    private var emptyText: String {
        switch kind {
        case .today: return "No photos from today yet."
        case .week: return "No photos from the last 7 days."
        case .trip: return trips.isEmpty ? "No trips yet." : "No photos found for this trip."
        }
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Title", text: $title)
                .font(.system(.title3, design: .rounded, weight: .heavy))
                .focused($focus, equals: .title)
                .submitLabel(.next)
                .onSubmit { focus = .caption }
                .onChange(of: title) { _, new in if focus == .title { titleEdited = true }; if new.count > 60 { title = String(new.prefix(60)) } }
                .padding(16)
            Divider().overlay(Color.pcStroke)
            TextField("Say something about it…", text: $caption, axis: .vertical)
                .lineLimit(2...6)
                .focused($focus, equals: .caption)
                .onChange(of: caption) { _, new in if new.count > 500 { caption = String(new.prefix(500)) } }
                .padding(16)
        }
        .pcCard(radius: 20)
    }

    private var chosen: [DraftPhoto] { selected.compactMap { id in candidates.first { $0.id == id } } }

    private var mapPreview: some View {
        let photos = chosen.enumerated().map { i, d in
            PostcardPhoto(id: UUID(), path: "", thumbPath: "", lat: d.lat.map { neighbourhood ? Blur.neighbourhood($0) : $0 },
                          lng: d.lng.map { neighbourhood ? Blur.neighbourhood($0) : $0 }, precise: !neighbourhood,
                          takenAt: d.date, caption: "", width: 1, height: 1, position: i)
        }
        return PostcardMiniMap(photos: photos, tint: .pcLime)
            .id(photos.map { "\($0.lat ?? 0),\($0.lng ?? 0)" }.joined())
            .frame(height: 170)
            .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Color.pcStroke, lineWidth: 1))
            .overlay(alignment: .topLeading) {
                Text("WHAT FRIENDS SEE").font(.pcLabel).tracking(1)
                    .padding(.horizontal, 8).padding(.vertical, 4).background(Capsule().fill(Color.pcInk.opacity(0.7))).padding(10)
            }
            .accessibilityLabel("Map preview of where these photos were taken")
    }

    private var privacy: some View {
        Toggle(isOn: Binding(get: { neighbourhood }, set: { neighbourhood = $0; neighbourhoodTouched = true })) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Neighbourhood only").font(.system(.subheadline, design: .rounded, weight: .bold))
                Text(neighbourhood ? "Pins are blurred to about 1 km, on your phone before sending." : "Friends see the exact spot each photo was taken.")
                    .font(.caption).foregroundStyle(Color.pcSecondary)
            }
        }
        .tint(.pcLime)
        .padding(16)
        .pcCard(radius: 20)
    }

    private var sendBar: some View {
        Button {
            focus = nil
            Task { await send() }
        } label: {
            HStack(spacing: 10) {
                if social.posting { ProgressView().tint(Color.pcInk) } else { PMIcon(kind: .plane, size: 20, color: .pcInk) }
                Text(social.posting ? "Sending…" : sendTitle)
            }
        }
        .buttonStyle(PCAccentButtonStyle())
        .disabled(selected.isEmpty || social.posting || title.trimmingCharacters(in: .whitespaces).isEmpty)
        .opacity(selected.isEmpty ? 0.5 : 1)
        .padding(.horizontal, 20)
        .padding(.bottom, 12)
        .background(LinearGradient(colors: [.clear, Color.pcInk.opacity(0.95)], startPoint: .top, endPoint: .center).ignoresSafeArea())
    }

    private var sendTitle: String {
        let n = social.friends.count
        return n == 0 ? "Post to your profile" : "Send to \(n) friend\(n == 1 ? "" : "s")"
    }

    // MARK: Logic

    private func toggle(_ id: String) {
        withAnimation(Motion.select) {
            if let i = selected.firstIndex(of: id) { selected.remove(at: i) }
            else if selected.count < Self.maxPhotos { selected.append(id) }
        }
        autoName()
    }

    private func range() -> (Date, Date) {
        let cal = Calendar.current
        let now = Date()
        switch kind {
        case .today: return (cal.startOfDay(for: now), now)
        case .week: return (cal.date(byAdding: .day, value: -7, to: now)!, now)
        case .trip:
            guard let t = trip else { return (now, now) }
            return (t.trip.start.addingTimeInterval(-6 * 3600), t.trip.end.addingTimeInterval(6 * 3600))
        }
    }

    private func load() async {
        loading = true
        let (from, to) = range()
        let shared = Posted.ids
        let found: [DraftPhoto] = await Task.detached(priority: .userInitiated) {
            let opts = PHFetchOptions()
            opts.predicate = NSPredicate(format: "mediaType == %d AND creationDate >= %@ AND creationDate <= %@",
                                         PHAssetMediaType.image.rawValue, from as NSDate, to as NSDate)
            opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
            opts.fetchLimit = 300
            var out: [DraftPhoto] = []
            PHAsset.fetchAssets(with: opts).enumerateObjects { a, _, _ in
                guard a.mediaSubtypes.contains(.photoScreenshot) == false else { return }
                out.append(DraftPhoto(id: a.localIdentifier, date: a.creationDate ?? from,
                                      lat: a.location?.coordinate.latitude, lng: a.location?.coordinate.longitude))
            }
            return out
        }.value
        candidates = found
        // Start with a spread of up to 6 photos you haven't shared before, ones with a place first.
        let fresh = found.filter { !shared.contains($0.id) }
        let pool = fresh.filter { $0.lat != nil }.isEmpty ? fresh : fresh.filter { $0.lat != nil }
        selected = Self.spread(pool, count: 6).map(\.id)
        titleEdited = false
        autoName()
        if !neighbourhoodTouched { neighbourhood = defaultNeighbourhood() }
        withAnimation(Motion.appear) { loading = false }
    }

    static func spread(_ items: [DraftPhoto], count: Int) -> [DraftPhoto] {
        guard items.count > count else { return items }
        let step = Double(items.count) / Double(count)
        return (0..<count).map { items[Int(Double($0) * step + step / 2)] }
    }

    private func autoName() {
        guard !titleEdited else { return }
        let cal = Calendar.current
        switch kind {
        case .today:
            title = cal.isDateInWeekend(Date()) ? Date().formatted(.dateTime.weekday(.wide)) : "Today"
        case .week:
            let days = chosen.map(\.date)
            title = !days.isEmpty && days.allSatisfy({ cal.isDateInWeekend($0) }) ? "This weekend" : "This week"
        case .trip:
            title = trip?.title ?? "My trip"
        }
    }

    private var home: Coordinate? {
        guard let tl = model.timeline, let id = tl.homePlaceID, id < tl.places.count else { return nil }
        return tl.places[id].center
    }

    /// Everyday postcards near home start as neighbourhood-only; trips start exact.
    private func defaultNeighbourhood() -> Bool {
        guard kind != .trip, let home else { return false }
        return chosen.contains { p in
            guard let la = p.lat, let lo = p.lng else { return false }
            return Self.km(la, lo, home.latitude, home.longitude) < 3
        }
    }

    static func km(_ a: Double, _ b: Double, _ c: Double, _ d: Double) -> Double {
        let r = 6371.0, dLat = (c - a) * .pi / 180, dLon = (d - b) * .pi / 180
        let x = sin(dLat / 2) * sin(dLat / 2) + cos(a * .pi / 180) * cos(c * .pi / 180) * sin(dLon / 2) * sin(dLon / 2)
        return 2 * r * asin(min(1, sqrt(x)))
    }

    /// The closest named place to the photos, for the "where" line.
    private func placeName() -> String {
        if kind == .trip, let trip { return trip.title }
        guard let tl = model.timeline else { return "" }
        let pts = chosen.compactMap { p in p.lat.flatMap { la in p.lng.map { (la, $0) } } }
        guard let first = pts.first else { return "" }
        let named = tl.places.filter { $0.name?.city != nil }
        let best = named.min { Self.km(first.0, first.1, $0.center.latitude, $0.center.longitude) < Self.km(first.0, first.1, $1.center.latitude, $1.center.longitude) }
        guard let best, Self.km(first.0, first.1, best.center.latitude, best.center.longitude) < 60 else { return "" }
        return best.name?.city ?? ""
    }

    private func send() async {
        let draft = PostcardDraft(kind: kind, title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                  caption: caption.trimmingCharacters(in: .whitespacesAndNewlines),
                                  place: placeName(), photos: chosen, neighbourhoodOnly: neighbourhood)
        if await social.post(draft) {
            withAnimation(Motion.appear) { sent = true }
            try? await Task.sleep(for: .seconds(1.3))
            dismiss()
        }
    }
}

/// The send moment: a postcard lifts off and flies away as a little plane.
struct AirmailSend: View {
    @State private var go = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        ZStack {
            Color.pcInk.opacity(0.75).ignoresSafeArea()
            VStack(spacing: 18) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white)
                        .frame(width: 150, height: 100)
                        .overlay(WaveBand().stroke(Color.pcLilac.opacity(0.5), lineWidth: 1.5).padding(18))
                        .overlay(alignment: .topTrailing) {
                            PMIcon(kind: .stamp, size: 30, color: .pcPink).padding(10)
                        }
                        .rotationEffect(.degrees(go ? -18 : -4))
                        .scaleEffect(go ? 0.2 : 1)
                        .offset(x: go ? 160 : 0, y: go ? -420 : 0)
                        .opacity(go ? 0 : 1)
                    PMIcon(kind: .plane, size: 34, color: .pcLime)
                        .offset(x: go ? 180 : -40, y: go ? -440 : 30)
                        .opacity(go ? 1 : 0)
                }
                Text("Sent").font(.pcDisplay(30)).opacity(go ? 1 : 0)
            }
        }
        .sensoryFeedback(.success, trigger: go)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.2) : .easeIn(duration: 0.8).delay(0.15)) { go = true }
        }
        .accessibilityLabel("Postcard sent")
    }
}
