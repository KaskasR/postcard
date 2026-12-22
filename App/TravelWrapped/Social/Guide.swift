import SwiftUI
import MapKit
import TripCore

// MARK: - Guide map

/// A trip guide's map: numbered pins in each place's colour, the route between them, and the
/// selected place lifted. `playing` flies through the places one by one.
struct GuideMap: View {
    let postcard: Postcard
    @Binding var selected: UUID?
    @Binding var position: MapCameraPosition
    var height: CGFloat = 320

    var body: some View {
        Map(position: $position, selection: $selected) {
            if postcard.stops.count > 1 {
                MapPolyline(coordinates: postcard.stops.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng) })
                    .stroke(Color.white.opacity(0.45), style: StrokeStyle(lineWidth: 2, lineCap: .round, dash: [4, 6]))
            }
            ForEach(postcard.stops) { s in
                Annotation(s.name, coordinate: CLLocationCoordinate2D(latitude: s.lat, longitude: s.lng), anchor: .bottom) {
                    StopPin(stop: s, number: s.position + 1, selected: selected == s.id)
                }
                .annotationTitles(selected == s.id ? .automatic : .hidden)
                .tag(s.id)
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .environment(\.colorScheme, .dark)
        .frame(height: height)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Color.pcStroke, lineWidth: 1))
    }
}

/// A map pin: a numbered drop in the place's colour.
struct StopPin: View {
    let stop: GuideStop
    var number: Int?
    var selected = false
    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Circle().fill(stop.category.tint)
                if let number {
                    Text("\(number)").font(.system(size: selected ? 15 : 12, weight: .heavy, design: .rounded)).foregroundStyle(Color.pcInk)
                } else {
                    Image(systemName: stop.category.symbol).font(.system(size: selected ? 14 : 11, weight: .bold)).foregroundStyle(Color.pcInk)
                }
            }
            .frame(width: selected ? 36 : 26, height: selected ? 36 : 26)
            .overlay(Circle().stroke(Color.white, lineWidth: 2))
            Triangle().fill(Color.white).frame(width: 8, height: 6).rotationEffect(.degrees(180))
        }
        .shadow(color: .black.opacity(0.4), radius: 4, y: 2)
        .animation(Motion.pop, value: selected)
        .accessibilityLabel("\(stop.name), \(stop.category.title)")
    }
}

// MARK: - Guide list

/// The places on a guide, grouped (Eat, See, Stay...), each with its photo, rating, tip and save.
struct GuideStopsSection: View {
    let postcard: Postcard
    @Binding var selected: UUID?
    var onSelect: (GuideStop) -> Void
    @Environment(SocialStore.self) private var social
    @State private var section: GuideSection?

    private var sections: [GuideSection] {
        GuideSection.allCases.filter { s in postcard.stops.contains { $0.category.section == s } }
    }
    private var shown: [GuideStop] {
        postcard.stops.filter { section == nil || $0.category.section == section }
    }
    private var isMine: Bool { postcard.authorID == social.me?.id }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if sections.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        Chip(title: "All \(postcard.stops.count)", selected: section == nil) { withAnimation(Motion.select) { section = nil } }
                        ForEach(sections) { s in
                            let n = postcard.stops.filter { $0.category.section == s }.count
                            Chip(title: "\(s.rawValue) \(n)", selected: section == s) { withAnimation(Motion.select) { section = s } }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.horizontal, -16)
            }
            ForEach(shown) { s in
                GuideStopRow(stop: s, photo: postcard.photo(for: s), selected: selected == s.id, canSave: !isMine) { onSelect(s) }
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
        }
    }
}

struct GuideStopRow: View {
    let stop: GuideStop
    var photo: PostcardPhoto?
    var thumbPath: String?
    var selected = false
    var canSave = true
    var subtitle: String?
    var onTap: () -> Void
    @Environment(SocialStore.self) private var social

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Button(action: onTap) {
                HStack(alignment: .top, spacing: 12) {
                    thumb
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Text(stop.name).font(.system(.headline, design: .rounded, weight: .bold)).lineLimit(2)
                            if stop.rating == .loved {
                                PMIcon(kind: .wish, size: 14, color: .pcPink).accessibilityLabel("Loved it")
                            }
                        }
                        HStack(spacing: 6) {
                            Text(stop.category.title.uppercased()).font(.pcLabel).tracking(1.1).foregroundStyle(stop.category.tint)
                            if let rating = stop.rating, rating != .loved {
                                Text("· \(rating.title)").font(.caption.weight(.semibold)).foregroundStyle(Color.pcSecondary)
                            }
                            if let subtitle { Text("· \(subtitle)").font(.caption.weight(.semibold)).foregroundStyle(Color.pcSecondary).lineLimit(1) }
                        }
                        if !stop.tip.isEmpty {
                            Text("“\(stop.tip)”").font(.subheadline).foregroundStyle(.white.opacity(0.9)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            VStack(spacing: 8) {
                if canSave {
                    let saved = social.isSaved(stop)
                    Button { Task { await social.toggleSave(stop) } } label: {
                        PMIcon(kind: .save, size: 20, color: saved ? .pcInk : .white)
                            .frame(width: 38, height: 38)
                            .background(Circle().fill(saved ? Color.pcLime : Color.pcRaised))
                            .overlay(Circle().stroke(saved ? Color.clear : Color.pcStroke, lineWidth: 1))
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.88))
                    .sensoryFeedback(.success, trigger: saved)
                    .accessibilityLabel(saved ? "Saved. Tap to remove" : "Save this place")
                }
                Button { MapsLink.open(stop) } label: {
                    Image(systemName: "arrow.up.right").font(.system(size: 14, weight: .bold))
                        .frame(width: 38, height: 38)
                        .background(Circle().fill(Color.pcRaised))
                        .overlay(Circle().stroke(Color.pcStroke, lineWidth: 1))
                }
                .buttonStyle(PressScaleStyle(scale: 0.88))
                .accessibilityLabel("Open in Maps")
            }
            .foregroundStyle(.white)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(selected ? stop.category.tint.opacity(0.14) : Color.pcRaised))
        .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(selected ? stop.category.tint : Color.pcStroke, lineWidth: selected ? 1.5 : 1))
        .animation(Motion.select, value: selected)
    }

    @ViewBuilder private var thumb: some View {
        let path = photo?.thumbPath ?? thumbPath
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(stop.category.tint.opacity(0.2))
            if let path { RemotePhoto(path: path) } else {
                Image(systemName: stop.category.symbol).font(.system(size: 20, weight: .semibold)).foregroundStyle(stop.category.tint)
            }
        }
        .frame(width: 62, height: 62)
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}

enum MapsLink {
    /// Opens Apple Maps at the place, searching its name there so the right venue opens.
    static func open(_ stop: GuideStop) {
        let item = MKMapItem(placemark: MKPlacemark(coordinate: CLLocationCoordinate2D(latitude: stop.lat, longitude: stop.lng)))
        item.name = stop.name
        item.openInMaps(launchOptions: [MKLaunchOptionsMapCenterKey: NSValue(mkCoordinate: item.placemark.coordinate)])
    }
}

// MARK: - Playing a trip

/// Flies the camera through a guide's places, one every couple of seconds.
@MainActor
final class GuidePlayer: ObservableObject {
    @Published var playing = false
    private var task: Task<Void, Never>?

    func toggle(_ postcard: Postcard, select: @escaping (GuideStop) -> Void, done: @escaping () -> Void) {
        if playing { stop(); return }
        playing = true
        task = Task { [weak self] in
            for s in postcard.stops {
                if Task.isCancelled { return }
                select(s)
                try? await Task.sleep(for: .seconds(2.4))
            }
            self?.playing = false
            done()
        }
    }

    func stop() { task?.cancel(); task = nil; playing = false }
}

extension MapCameraPosition {
    static func around(_ stops: [GuideStop]) -> MapCameraPosition {
        guard !stops.isEmpty else { return .automatic }
        let lats = stops.map(\.lat), lngs = stops.map(\.lng)
        let center = CLLocationCoordinate2D(latitude: (lats.min()! + lats.max()!) / 2, longitude: (lngs.min()! + lngs.max()!) / 2)
        let span = MKCoordinateSpan(latitudeDelta: max(0.01, (lats.max()! - lats.min()!) * 1.5),
                                    longitudeDelta: max(0.01, (lngs.max()! - lngs.min()!) * 1.5))
        return .region(MKCoordinateRegion(center: center, span: span))
    }
    static func close(_ s: GuideStop) -> MapCameraPosition {
        .camera(MapCamera(centerCoordinate: CLLocationCoordinate2D(latitude: s.lat, longitude: s.lng), distance: 1800, heading: 0, pitch: 45))
    }
}
