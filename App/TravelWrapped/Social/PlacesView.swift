import SwiftUI
import MapKit

/// "Your friends' guide to anywhere": search a city or place to see every friend who's been,
/// what they loved, and your saved list for your own trip.
struct PlacesView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [PlaceResult] = []
    @State private var searching = false
    @State private var failed = false
    @State private var searchedFor = ""
    @State private var open: Postcard?
    @State private var openStop: UUID?
    @State private var opening: UUID?
    @FocusState private var focused: Bool

    private var trimmed: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var showingResults: Bool { trimmed.count >= 2 }

    var body: some View {
        ZStack {
            PCBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Places").font(.pcDisplay(32))
                        Text("Where your friends ate, stayed and wandered.").font(.subheadline).foregroundStyle(Color.pcSecondary)
                    }
                    searchField
                    if showingResults { resultsView } else { savedView }
                }
                .padding(.horizontal, 16).padding(.top, 56).padding(.bottom, 120)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(.white)
        .overlay(alignment: .topLeading) {
            CircleIconButton(systemName: "chevron.left") { dismiss() }
                .accessibilityLabel("Back")
                .padding(.leading, 18).padding(.top, 4)
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $open) { PostcardDetailView(postcard: $0, focusStop: openStop) }
        .task { await social.refreshSaved() }
        .task(id: trimmed) {
            guard showingResults else { results = []; failed = false; return }
            try? await Task.sleep(for: .milliseconds(300))   // wait for typing to pause
            if Task.isCancelled { return }
            searching = true
            let r = await social.searchPlaces(trimmed)
            if Task.isCancelled { return }
            searching = false
            failed = r == nil
            withAnimation(Motion.select) { results = r ?? []; searchedFor = trimmed }
        }
    }

    private var searchField: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").foregroundStyle(Color.pcSecondary)
            TextField("Search a city or place", text: $query)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
            if searching { ProgressView().tint(.white).controlSize(.small) }
            else if !query.isEmpty {
                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(Color.pcSecondary) }
                    .accessibilityLabel("Clear search")
            }
        }
        .padding(.horizontal, 14).frame(height: 50)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.pcRaised))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(focused ? Color.pcLilac : Color.pcStroke, lineWidth: 1))
    }

    // MARK: Results

    private var people: [Profile] {
        var seen = Set<UUID>()
        return results.map(\.author).filter { seen.insert($0.id).inserted }
    }

    @ViewBuilder private var resultsView: some View {
        if failed {
            EmptyStateCard(icon: .globe, title: "Couldn't search", text: "Check your connection and try again.")
        } else if results.isEmpty && !searching && searchedFor == trimmed {
            EmptyStateCard(icon: .globe, title: "No one's been yet", text: "None of your friends have shared places matching “\(trimmed)”. Be the first: share a trip as a guide.")
        } else if !results.isEmpty {
            HStack(spacing: -8) {
                ForEach(people.prefix(6)) { p in AvatarView(profile: p, size: 34).overlay(Circle().stroke(Color.pcInk, lineWidth: 2)) }
                Text(people.count == 1 ? "  \(people[0].name) has been · \(results.count) places" : "  \(people.count) friends have been · \(results.count) places")
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Color.pcSecondary).padding(.leading, 12)
            }
            resultMap
            let loved = results.filter { $0.stop.rating == .loved }
            if !loved.isEmpty {
                SectionHeader(title: "Most loved")
                ForEach(loved) { r in row(r) }
            }
            let rest = results.filter { $0.stop.rating != .loved }
            if !rest.isEmpty {
                SectionHeader(title: loved.isEmpty ? "Places" : "More places")
                ForEach(rest) { r in row(r) }
            }
        }
    }

    private var resultMap: some View {
        Map(initialPosition: .around(results.map(\.stop))) {
            ForEach(results) { r in
                Annotation(r.stop.name, coordinate: CLLocationCoordinate2D(latitude: r.stop.lat, longitude: r.stop.lng), anchor: .bottom) {
                    StopPin(stop: r.stop)
                }
                .annotationTitles(.hidden)
            }
        }
        .id(results.map(\.id))
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .environment(\.colorScheme, .dark)
        .frame(height: 220)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous).stroke(Color.pcStroke, lineWidth: 1))
    }

    private func row(_ r: PlaceResult) -> some View {
        let mine = r.author.id == social.me?.id
        let by = mine ? "You" : (r.author.name.split(separator: " ").first.map(String.init) ?? r.author.name)
        return GuideStopRow(stop: r.stop, thumbPath: r.thumbPath, canSave: !mine,
                            subtitle: "\(by) · \(r.stop.city.isEmpty ? r.postcardTitle : r.stop.city)") { Task { await openPostcard(r) } }
            .overlay { if opening == r.id { ProgressView().tint(.white) } }
    }

    // MARK: Saved

    @ViewBuilder private var savedView: some View {
        SectionHeader(title: social.saved.isEmpty ? "Your saved places" : "Your saved places · \(social.saved.count)")
        if social.saved.isEmpty {
            EmptyStateCard(icon: .save, title: "Start your list", text: "Tap the bookmark on any friend's place and it lands here, ready for your next trip.")
        } else {
            let cities = Dictionary(grouping: social.saved) { $0.stop.city.isEmpty ? $0.postcardTitle : $0.stop.city }
            ForEach(cities.keys.sorted(), id: \.self) { city in
                Text(city.uppercased()).font(.pcLabel).tracking(1.3).foregroundStyle(Color.pcLilac).padding(.top, 4)
                ForEach(cities[city] ?? []) { r in row(r) }
            }
        }
    }

    /// Opens the guide a place came from (fetching the friend's postcards if it isn't loaded yet).
    private func openPostcard(_ r: PlaceResult) async {
        openStop = r.id
        if let p = (social.feed + social.myPostcards).first(where: { $0.id == r.stop.postcardID }) { open = p; return }
        opening = r.id
        let list = await social.postcards(of: r.author.id)
        opening = nil
        if let p = list.first(where: { $0.id == r.stop.postcardID }) { open = p } else { MapsLink.open(r.stop) }
    }
}
