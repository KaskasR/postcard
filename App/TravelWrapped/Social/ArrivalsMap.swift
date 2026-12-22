import SwiftUI
import MapKit

/// Arrivals as a map: every friend's latest postcards pinned where they happened, trip routes
/// drawn in the friend's colour, and a strip of cards underneath that moves the map as you swipe.
struct ArrivalsMap: View {
    let onOpen: (Postcard) -> Void
    @Environment(SocialStore.self) private var social
    @State private var position: MapCameraPosition = .automatic
    @State private var selected: UUID?
    @State private var scrolled: UUID?
    @State private var framed = false

    /// Postcards that can go on the map: at least one located photo or place.
    private var cards: [Postcard] {
        social.feed.filter { $0.anchor != nil }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ZStack(alignment: .topLeading) {
                map
                if let live = liveLine {
                    Button { selected = liveCard?.id } label: {
                    HStack(spacing: 6) {
                        Circle().fill(Color.pcLime).frame(width: 7, height: 7)
                            .phaseAnimator([1.0, 0.35]) { c, o in c.opacity(o) } animation: { _ in .easeInOut(duration: 0.9) }
                        Text(live).font(.system(.caption, design: .rounded, weight: .bold)).lineLimit(1)
                    }
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(Capsule().fill(Color.pcInk.opacity(0.8)))
                    .overlay(Capsule().stroke(Color.pcStroke, lineWidth: 1))
                    }
                    .buttonStyle(PressScaleStyle(scale: 0.95))
                    .foregroundStyle(.white)
                    .padding(12)
                    .accessibilityLabel("Travelling now: \(live)")
                }
            }
            if cards.isEmpty {
                Text("Postcards with places show up here.").font(.footnote).foregroundStyle(Color.pcSecondary)
            } else {
                strip
            }
        }
        .onAppear { frameAll(animated: false) }
        .onChange(of: social.feed.map(\.id)) { _, _ in if !framed { frameAll(animated: true) } }
    }

    private var map: some View {
        Map(position: $position, selection: $selected) {
            ForEach(cards.filter(\.isGuide)) { p in
                if p.stops.count > 1 {
                    MapPolyline(coordinates: p.stops.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng) })
                        .stroke(color(p).opacity(selected == p.id ? 0.9 : 0.45),
                                style: StrokeStyle(lineWidth: selected == p.id ? 3 : 2, lineCap: .round, dash: [5, 6]))
                }
            }
            ForEach(cards) { p in
                if let a = p.anchor {
                    Annotation("", coordinate: a, anchor: .bottom) {
                        FriendPhotoPin(postcard: p, profile: social.profile(p.authorID), color: color(p), selected: selected == p.id,
                                       unseen: !social.seen.contains(p.id))
                    }
                    .tag(p.id)
                }
            }
        }
        .mapStyle(.standard(elevation: .realistic, pointsOfInterest: .excludingAll))
        .mapControls { MapCompass() }
        .environment(\.colorScheme, .dark)
        .frame(height: 400)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Color.pcStroke, lineWidth: 1))
        .overlay(alignment: .bottomTrailing) {
            Button { selected = nil; frameAll(animated: true) } label: {
                Image(systemName: "scope").font(.system(size: 15, weight: .bold)).frame(width: 38, height: 38)
                    .background(Circle().fill(Color.pcInk.opacity(0.8))).overlay(Circle().stroke(Color.pcStroke, lineWidth: 1))
            }
            .buttonStyle(PressScaleStyle(scale: 0.9))
            .foregroundStyle(.white)
            .padding(12)
            .accessibilityLabel("Show everyone")
        }
        .onChange(of: selected) { _, id in
            guard let id, let p = cards.first(where: { $0.id == id }) else { return }
            fly(to: p)
            if scrolled != id { withAnimation(Motion.select) { scrolled = id } }
        }
    }

    private var strip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 12) {
                ForEach(cards) { p in
                    MapStripCard(postcard: p, profile: social.profile(p.authorID), color: color(p), selected: selected == p.id) { onOpen(p) }
                        .id(p.id)
                        .containerRelativeFrame(.horizontal) { w, _ in w * 0.82 }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .scrollPosition(id: $scrolled)
        .contentMargins(.horizontal, 16, for: .scrollContent)
        .padding(.horizontal, -16)
        .onChange(of: scrolled) { _, id in
            if let id, selected != id { selected = id }
        }
    }

    private func color(_ p: Postcard) -> Color { social.profile(p.authorID)?.color.accent ?? .pcLilac }

    /// "Maya in Lisbon": a friend whose trip postcard covers the last two days.
    private var liveCard: Postcard? {
        cards.first { $0.kind == .trip && Date().timeIntervalSince($0.endDate) < 2 * 86400 }
    }

    private var liveLine: String? {
        guard let p = liveCard,
              let who = social.profile(p.authorID) else { return nil }
        let first = who.name.split(separator: " ").first.map(String.init) ?? who.name
        return "\(first) in \(p.place.isEmpty ? p.title : p.place)"
    }

    private func fly(to p: Postcard) {
        guard let a = p.anchor else { return }
        withAnimation(.easeInOut(duration: 1.0)) {
            if p.isGuide { position = .around(p.stops) }
            else { position = .camera(MapCamera(centerCoordinate: a, distance: 6000, heading: 0, pitch: 40)) }
        }
    }

    private func frameAll(animated: Bool) {
        let coords = cards.compactMap(\.anchor)
        guard !coords.isEmpty else { return }
        framed = true
        let lats = coords.map(\.latitude), lngs = coords.map(\.longitude)
        // Friends spread across the world don't fit one flat map: start on the newest postcard's region.
        if lngs.max()! - lngs.min()! > 90 || lats.max()! - lats.min()! > 60 {
            let target = MapCameraPosition.region(MKCoordinateRegion(center: coords[0], span: MKCoordinateSpan(latitudeDelta: 30, longitudeDelta: 30)))
            if animated { withAnimation(.easeInOut(duration: 1.0)) { position = target } } else { position = target }
            return
        }
        let center = CLLocationCoordinate2D(latitude: (lats.min()! + lats.max()!) / 2, longitude: (lngs.min()! + lngs.max()!) / 2)
        let span = MKCoordinateSpan(latitudeDelta: min(150, max(0.05, (lats.max()! - lats.min()!) * 1.6)),
                                    longitudeDelta: min(300, max(0.05, (lngs.max()! - lngs.min()!) * 1.6)))
        let target = MapCameraPosition.region(MKCoordinateRegion(center: center, span: span))
        if animated { withAnimation(.easeInOut(duration: 1.0)) { position = target } } else { position = target }
    }
}

extension Postcard {
    /// Where a postcard sits on the map: its first place, else its first located photo.
    var anchor: CLLocationCoordinate2D? {
        if let s = stops.first { return CLLocationCoordinate2D(latitude: s.lat, longitude: s.lng) }
        return photos.compactMap(\.coordinate).first.map { CLLocationCoordinate2D(latitude: $0.lat, longitude: $0.lng) }
    }
}

/// A friend's postcard on the map: its cover photo in a frame of their colour, with their face.
struct FriendPhotoPin: View {
    let postcard: Postcard
    let profile: Profile?
    let color: Color
    var selected = false
    var unseen = false
    var body: some View {
        VStack(spacing: 0) {
            ZStack(alignment: .bottomTrailing) {
                RemotePhoto(path: postcard.cover?.thumbPath ?? "")
                    .frame(width: selected ? 66 : 48, height: selected ? 66 : 48)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(color, lineWidth: unseen ? 3 : 2))
                AvatarView(profile: profile, size: selected ? 26 : 20)
                    .overlay(Circle().stroke(Color.pcInk, lineWidth: 2))
                    .offset(x: 8, y: 8)
                if postcard.isGuide {
                    Text("\(postcard.stops.count)")
                        .font(.system(size: 10, weight: .heavy, design: .rounded)).foregroundStyle(Color.pcInk)
                        .frame(minWidth: 18, minHeight: 18).background(Circle().fill(color))
                        .offset(x: 8, y: selected ? -50 : -34)
                }
            }
            Triangle().fill(color).frame(width: 10, height: 7).rotationEffect(.degrees(180)).padding(.top, 2)
        }
        .rotationEffect(.degrees(selected ? 0 : Double(abs(postcard.id.hashValue) % 9) - 4))
        .shadow(color: .black.opacity(0.45), radius: 6, y: 3)
        .animation(Motion.pop, value: selected)
        .accessibilityLabel("\(profile?.name ?? "Friend"): \(postcard.title)")
    }
}

/// The card under the map for one postcard.
struct MapStripCard: View {
    let postcard: Postcard
    let profile: Profile?
    let color: Color
    var selected = false
    let onOpen: () -> Void
    var body: some View {
        Button(action: onOpen) {
            HStack(spacing: 12) {
                RemotePhoto(path: postcard.cover?.thumbPath ?? "")
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        AvatarView(profile: profile, size: 18)
                        Text(profile?.name ?? "Friend").font(.caption.weight(.bold)).foregroundStyle(Color.pcSecondary).lineLimit(1)
                    }
                    Text(postcard.title).font(.system(.headline, design: .rounded, weight: .bold)).lineLimit(1)
                    Text(detail).font(.caption.weight(.semibold)).foregroundStyle(postcard.isGuide ? color : Color.pcSecondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.pcSecondary)
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(Color.pcRaised))
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(selected ? color : Color.pcStroke, lineWidth: selected ? 1.5 : 1))
        }
        .buttonStyle(PressScaleStyle(scale: 0.97))
        .foregroundStyle(.white)
        .animation(Motion.select, value: selected)
    }

    private var detail: String {
        if postcard.isGuide {
            let eat = postcard.stops.filter { $0.category.section == .eat }.count
            let see = postcard.stops.filter { $0.category.section == .see }.count
            var parts = ["Guide · \(postcard.stops.count) places"]
            if eat > 0 { parts.append("\(eat) eat") }
            if see > 0 { parts.append("\(see) see") }
            return parts.joined(separator: " · ")
        }
        return "\(postcard.kind.title) · \(postcard.createdAt.formatted(.relative(presentation: .named)))"
    }
}
