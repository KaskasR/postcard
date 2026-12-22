import SwiftUI
import TripCore

extension PlaceKind {
    /// The six chips the user picks from (cafes count as Food, the rest have no chip).
    static let chips: [PlaceKind] = [.food, .sight, .shop, .stay, .night, .nature]
    var chip: PlaceKind { self == .cafe ? .food : self }
    var title: String {
        switch self {
        case .food: "Food"
        case .cafe: "Cafe"
        case .night: "Night"
        case .shop: "Shop"
        case .sight: "Sight"
        case .stay: "Stay"
        case .nature: "Nature"
        case .transit: "Transit"
        case .other: "Place"
        }
    }
    var symbol: String {
        switch self {
        case .food: "fork.knife"
        case .cafe: "cup.and.saucer.fill"
        case .night: "moon.stars.fill"
        case .shop: "bag.fill"
        case .sight: "building.columns.fill"
        case .stay: "bed.double.fill"
        case .nature: "leaf.fill"
        case .transit: "tram.fill"
        case .other: "mappin"
        }
    }
    var tint: Color {
        switch chip {
        case .food: .pcPink
        case .sight: .pcLilac
        case .shop: .pcSky
        case .stay: .pcAqua
        case .night: .pcLilac
        case .nature: .pcLime
        default: .pcSecondary
        }
    }
}

extension StopEntry.Rating {
    var title: String { switch self { case .loved: "Loved"; case .fine: "Fine"; case .skip: "Skip" } }
    var symbol: String { switch self { case .loved: "heart.fill"; case .fine: "hand.thumbsup.fill"; case .skip: "hand.thumbsdown.fill" } }
}

/// "Review stops": every place the trip's photos were taken, with the best guess of the
/// exact venue. Confident ones are filled in; close calls ask "Were you at X?".
struct ReviewStopsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var detective: StopDetective
    let title: String
    let points: [PhotoPoint]
    @State private var filter = Filter.all
    @State private var searching: StopEntry?
    @State private var shown = false
    @State private var sharing = false

    enum Filter: String, CaseIterable { case all = "All", check = "To check", matched = "Matched" }

    init(key: String, title: String, points: [PhotoPoint]) {
        _detective = State(initialValue: StopDetective(key: key))
        self.title = title
        self.points = points
    }

    private var visible: [StopEntry] {
        detective.entries.filter {
            switch filter {
            case .all: true
            case .check: !$0.isSettled
            case .matched: $0.isSettled
            }
        }
    }

    var body: some View {
        ZStack {
            PCBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    header
                    summary
                    HStack(spacing: 8) {
                        ForEach(Filter.allCases, id: \.self) { f in
                            Chip(title: f.rawValue, selected: filter == f) { withAnimation(Motion.select) { filter = f } }
                        }
                    }
                    LazyVStack(spacing: 14) {
                        ForEach(Array(visible.enumerated()), id: \.element.id) { i, entry in
                            StopCard(entry: entry, detective: detective, onSearch: { searching = entry })
                                .staggeredAppear(min(i, 8), shown: shown)
                                .transition(.opacity.combined(with: .scale(scale: 0.98)))
                        }
                    }
                    .animation(Motion.select, value: filter)
                    if !detective.isWorking && visible.isEmpty {
                        Text(filter == .check ? "Nothing left to check." : "No stops here yet.")
                            .font(.subheadline).foregroundStyle(Color.pcSecondary)
                            .frame(maxWidth: .infinity).padding(.top, 30)
                    }
                    privacyNote
                }
                .padding(.horizontal, 16).padding(.top, 60).padding(.bottom, 120)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .overlay(alignment: .topLeading) {
            CircleIconButton(systemName: "chevron.left") { dismiss() }
                .accessibilityLabel("Back")
                .padding(.leading, 18).padding(.top, 4)
        }
        .overlay(alignment: .bottom) { shareBar }
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $sharing) { PostGuideView(title: title, entries: detective.entries) }
        .sheet(item: $searching) { entry in
            PlaceSearchSheet(entry: entry) { place in detective.confirm(entry.id, place: place) }
                .presentationDetents([.medium, .large])
                .presentationCornerRadius(30)
        }
        .onDisappear { detective.stop() }
        .task {
            detective.start(points: points)
            withAnimation(Motion.appear) { shown = true }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("REVIEW STOPS").font(.pcLabel).tracking(1.5).foregroundStyle(Color.pcLilac)
            Text(title).font(.pcDisplay(28)).lineLimit(2)
            Text("Where each group of photos was taken. Tap Yes, or pick the right place.")
                .font(.subheadline).foregroundStyle(Color.pcSecondary)
        }
    }

    private var summary: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                PMIcon(kind: .beenHere, size: 26, color: .pcLime)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(detective.autoCount) matched automatically")
                        .font(.system(.headline, design: .rounded))
                        .contentTransition(.numericText())
                    Text(detective.toCheck == 0 ? "Nothing to check" : "\(detective.toCheck) to check")
                        .font(.subheadline).foregroundStyle(detective.toCheck == 0 ? Color.pcSecondary : Color.pcPink)
                        .contentTransition(.numericText())
                }
                Spacer()
                if !detective.isWorking && !detective.entries.isEmpty {
                    Button {
                        detective.start(points: points, fresh: true)
                    } label: { Label("Look again", systemImage: "arrow.clockwise").labelStyle(.iconOnly) }
                    .buttonStyle(PCSecondaryButtonStyle())
                    .accessibilityLabel("Look again")
                }
            }
            if detective.isWorking {
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(detective.done), total: Double(max(1, detective.entries.count)))
                        .tint(.pcLilac)
                    Text("Looking around stop \(min(detective.done + 1, max(1, detective.entries.count))) of \(detective.entries.count)")
                        .font(.pcMono(11)).foregroundStyle(Color.pcSecondary)
                        .contentTransition(.numericText())
                }
                .transition(.opacity)
            }
        }
        .padding(16)
        .pcCard(radius: 24)
        .animation(Motion.select, value: detective.autoCount)
        .animation(Motion.select, value: detective.isWorking)
    }

    private var settledCount: Int { detective.entries.filter { $0.isSettled && $0.place != nil }.count }

    @ViewBuilder private var shareBar: some View {
        if !detective.isWorking && settledCount > 0 {
            Button { sharing = true } label: {
                HStack(spacing: 10) {
                    PMIcon(kind: .postcard, size: 20, color: .pcInk)
                    Text("Share \(settledCount) places as a guide")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PCPrimaryButtonStyle())
            .padding(.horizontal, 20).padding(.bottom, 8).padding(.top, 16)
            .background(LinearGradient(colors: [Color.pcInk.opacity(0), Color.pcInk], startPoint: .top, endPoint: .center).ignoresSafeArea())
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    private var privacyNote: some View {
        HStack(alignment: .top, spacing: 8) {
            PMIcon(kind: .safe, size: 16, color: .pcSecondary)
            Text("Photos are read on your phone. Only a map position is sent to Apple Maps to list places nearby.")
                .font(.footnote).foregroundStyle(Color.pcSecondary)
        }
        .padding(.top, 8)
    }
}

// MARK: - Card

struct StopCard: View {
    let entry: StopEntry
    let detective: StopDetective
    let onSearch: () -> Void
    @State private var tip = ""
    @FocusState private var tipFocused: Bool

    private var timeLine: String {
        let day = entry.start.formatted(.dateTime.weekday(.abbreviated).day().month(.abbreviated))
        let time = entry.start.formatted(date: .omitted, time: .shortened)
        let m = Int(entry.dwellMinutes.rounded())
        let dwell = m >= 60 ? "\(m / 60) h \(m % 60) min" : "\(m) min"
        return "\(day) · \(time) · \(dwell)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            photos
            HStack(spacing: 6) {
                Text(timeLine).font(.pcMono(11)).foregroundStyle(Color.pcSecondary)
                if entry.isOvernight {
                    Label("Overnight", systemImage: "moon.fill")
                        .font(.system(.caption2, design: .rounded, weight: .bold))
                        .foregroundStyle(Color.pcAqua)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Color.pcAqua.opacity(0.14)))
                }
            }
            answer
            if entry.state != .looking {
                kindChips
                ratingRow
                TextField("Add a tip (what to order, when to go)", text: $tip, axis: .vertical)
                    .font(.subheadline)
                    .focused($tipFocused)
                    .lineLimit(1...3)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.pcRaised))
                    .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Color.pcStroke, lineWidth: 1))
                    .onSubmit { saveTip() }
                    .onChange(of: tipFocused) { _, focused in if !focused { saveTip() } }
            }
        }
        .padding(16)
        .pcCard(radius: 26)
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
            .stroke(entry.state == .needsAnswer ? Color.pcPink.opacity(0.35) : .clear, lineWidth: 1))
        .onAppear { tip = entry.tip }
        .animation(Motion.pop, value: entry.state)
        .sensoryFeedback(.success, trigger: entry.state == .confirmed)
    }

    private func saveTip() {
        guard tip != entry.tip else { return }
        detective.update(entry.id) { $0.tip = tip }
    }

    private var photos: some View {
        HStack(spacing: 6) {
            ForEach(entry.photoIDs.prefix(4), id: \.self) { id in
                LibraryPhoto(id: id, size: CGSize(width: 76, height: 76))
                    .frame(width: 76, height: 76)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            if entry.photoIDs.count > 4 {
                Text("+\(entry.photoIDs.count - 4)")
                    .font(.pcMono(13)).foregroundStyle(Color.pcSecondary)
                    .frame(width: 44, height: 76)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.pcRaised))
            }
        }
    }

    @ViewBuilder private var answer: some View {
        switch entry.state {
        case .looking:
            HStack(spacing: 10) {
                ProgressView().tint(.pcLilac)
                Text("Looking at places nearby").font(.subheadline).foregroundStyle(Color.pcSecondary)
            }
            .shimmer()
        case .auto, .confirmed:
            if let place = entry.place {
                HStack(alignment: .center, spacing: 12) {
                    let kind = entry.kind ?? place.kind
                    Image(systemName: kind.symbol)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(Color.pcInk)
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(kind.tint))
                        .contentTransition(.symbolEffect(.replace))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(place.name).font(.system(.headline, design: .rounded)).lineLimit(2)
                        Text(entry.state == .auto ? "Matched automatically" : "Confirmed")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(entry.state == .auto ? Color.pcLime : Color.pcAqua)
                    }
                    Spacer()
                    Button("Change") { withAnimation(Motion.select) { detective.reopen(entry.id) } }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(Color.pcLilac)
                }
                .transition(.opacity.combined(with: .scale(scale: 0.96)))
            }
        case .needsAnswer:
            question
        case .nothingNearby:
            VStack(alignment: .leading, spacing: 10) {
                Text("No places listed nearby").font(.system(.headline, design: .rounded))
                Button { onSearch() } label: { Label("Search for the place", systemImage: "magnifyingglass") }
                    .buttonStyle(PCSecondaryButtonStyle())
            }
        }
    }

    @ViewBuilder private var question: some View {
        let places = entry.ranking?.places ?? []
        if let best = places.first {
            VStack(alignment: .leading, spacing: 12) {
                Text("Were you at").font(.subheadline).foregroundStyle(Color.pcSecondary)
                + Text(" \(best.candidate.name)?").font(.system(.headline, design: .rounded)).foregroundColor(.white)
                if let why = best.reasons.first {
                    Text(why).font(.caption).foregroundStyle(Color.pcSecondary)
                }
                HStack(spacing: 10) {
                    Button { withAnimation(Motion.pop) { detective.confirm(entry.id, place: best.candidate) } } label: {
                        Label("Yes", systemImage: "checkmark")
                    }
                    .buttonStyle(PCPrimaryButtonStyle())
                    Button { onSearch() } label: { Label("Somewhere else", systemImage: "magnifyingglass").lineLimit(1).fixedSize() }
                        .buttonStyle(PCSecondaryButtonStyle())
                }
                let others = Array(places.dropFirst().prefix(4))
                if !others.isEmpty {
                    Text("Or one of these").font(.pcLabel).tracking(1).foregroundStyle(Color.pcSecondary)
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(others, id: \.candidate.id) { r in
                                Chip(title: "\(r.candidate.name) · \(Int(r.distanceMeters)) m", systemImage: r.candidate.kind.symbol, selected: false) {
                                    withAnimation(Motion.pop) { detective.confirm(entry.id, place: r.candidate) }
                                }
                            }
                        }
                    }
                    .scrollIndicators(.hidden)
                }
            }
        }
    }

    private var kindChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(PlaceKind.chips, id: \.self) { k in
                    Chip(title: k.title, systemImage: k.symbol, selected: entry.kind?.chip == k) {
                        withAnimation(Motion.select) { detective.update(entry.id) { $0.kind = k } }
                    }
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private var ratingRow: some View {
        HStack(spacing: 8) {
            ForEach(StopEntry.Rating.allCases, id: \.self) { r in
                Chip(title: r.title, systemImage: r.symbol, selected: entry.rating == r) {
                    withAnimation(Motion.select) { detective.update(entry.id) { $0.rating = $0.rating == r ? nil : r } }
                }
            }
        }
        .sensoryFeedback(.selection, trigger: entry.rating)
    }
}

// MARK: - Somewhere else

struct PlaceSearchSheet: View {
    @Environment(\.dismiss) private var dismiss
    let entry: StopEntry
    let onPick: (PlaceCandidate) -> Void
    @State private var query = ""
    @State private var results: [PlaceCandidate] = []
    @State private var searching = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Where were you?").font(.pcDisplay(24))
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Color.pcSecondary)
                TextField("Name of the place", text: $query)
                    .focused($focused)
                    .submitLabel(.search)
                    .onSubmit { Task { await run() } }
                if searching { ProgressView().tint(.pcLilac) }
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .pcGlass(radius: 16)
            ScrollView {
                VStack(spacing: 8) {
                    ForEach(results) { p in
                        Button {
                            onPick(p); dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: p.kind.symbol).foregroundStyle(p.kind.tint).frame(width: 24)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(p.name).font(.system(.subheadline, design: .rounded, weight: .semibold)).foregroundStyle(.white)
                                    Text("\(Int(p.coordinate.distanceKm(to: entry.center) * 1000).formatted()) m away · \(p.kind.title)")
                                        .font(.caption).foregroundStyle(Color.pcSecondary)
                                }
                                Spacer()
                            }
                            .padding(12)
                            .pcCard(radius: 16, fill: .pcRaised)
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                    if results.isEmpty && !query.isEmpty && !searching {
                        Text("Search for a name, then pick it from the list.").font(.footnote).foregroundStyle(Color.pcSecondary)
                    }
                }
            }
        }
        .padding(20)
        .background(Color.pcInk)
        .task { focused = true }
        .task(id: query) {
            try? await Task.sleep(for: .milliseconds(450))
            await run()
        }
    }

    private func run() async {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { results = []; return }
        searching = true
        let found = await PlaceLookup.shared.search(q, near: entry.center)
        guard !Task.isCancelled else { searching = false; return }
        withAnimation(Motion.select) {
            results = found.sorted { $0.coordinate.distanceKm(to: entry.center) < $1.coordinate.distanceKm(to: entry.center) }
        }
        searching = false
    }
}
