import SwiftUI
import MapKit

/// The Globe in Friends mode: every friend's postcard as a little photo pin in their colour.
/// Tap one to open the postcard.
struct FriendsMapView: View {
    var globe: Bool
    @Environment(SocialStore.self) private var social
    @Environment(AppModel.self) private var model
    @State private var position: MapCameraPosition = .automatic
    @State private var opened: Postcard?
    @State private var filter: UUID?

    private struct Pin: Identifiable {
        let id: UUID
        let postcard: Postcard
        let author: Profile
        let coordinate: CLLocationCoordinate2D
    }

    private var pins: [Pin] {
        social.feed.compactMap { p in
            guard filter == nil || p.authorID == filter, let author = social.profile(p.authorID),
                  let c = p.photos.lazy.compactMap(\.coordinate).first else { return nil }
            return Pin(id: p.id, postcard: p, author: author, coordinate: CLLocationCoordinate2D(latitude: c.lat, longitude: c.lng))
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Map(position: $position) {
                ForEach(pins) { pin in
                    Annotation(pin.postcard.title, coordinate: pin.coordinate, anchor: .bottom) {
                        Button { opened = pin.postcard } label: { pinView(pin) }
                            .buttonStyle(PressScaleStyle(scale: 0.9))
                            .accessibilityLabel("\(pin.author.name): \(pin.postcard.title)")
                    }
                    .annotationTitles(.hidden)
                }
            }
            .mapStyle(globe ? .hybrid(elevation: .realistic, pointsOfInterest: .excludingAll) : .standard(elevation: .flat, pointsOfInterest: .excludingAll))
            .environment(\.colorScheme, .dark)
            .safeAreaPadding(.bottom, 150)
            .safeAreaPadding(.top, 50)
            .ignoresSafeArea(edges: [.horizontal])

            overlay
                .padding(.bottom, 104)
        }
        .sheet(item: $opened) { p in
            NavigationStack {
                PostcardDetailView(postcard: p)
                    .modifier(SocialDestinations())
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { opened = nil } } }
            }
            .presentationDetents([.large])
        }
        .task { if social.phase == .ready && social.feed.isEmpty { await social.refreshFeed() } }
    }

    private func pinView(_ pin: Pin) -> some View {
        VStack(spacing: 0) {
            RemotePhoto(path: pin.postcard.cover?.thumbPath)
                .frame(width: 54, height: 54)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(pin.author.color.accent, lineWidth: 3))
                .overlay(alignment: .bottomTrailing) {
                    AvatarView(profile: pin.author, size: 24).offset(x: 8, y: 8)
                }
            Triangle().fill(pin.author.color.accent).frame(width: 12, height: 8)
        }
        .shadow(color: .black.opacity(0.45), radius: 8, y: 4)
    }

    @ViewBuilder private var overlay: some View {
        switch social.phase {
        case .ready:
            if social.feed.isEmpty {
                note(social.friends.isEmpty ? "Add friends to see where they've been." : "Friends' postcards will land here.")
            } else {
                friendChips
            }
        case .loading:
            EmptyView()
        default:
            Button { model.tab = .arrivals } label: { note("Sign in on Arrivals to see your friends' postcards here.") }
                .buttonStyle(.plain)
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).font(.system(.subheadline, design: .rounded, weight: .semibold))
            .padding(.horizontal, 16).padding(.vertical, 12).pcGlass(radius: 20)
            .padding(.horizontal, 24)
    }

    private var friendChips: some View {
        let authors = social.bubbleFriends.map(\.profile)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                chip(title: "Everyone", profile: nil, selected: filter == nil) { filter = nil; fitAll() }
                ForEach(authors) { a in
                    chip(title: a.name.split(separator: " ").first.map(String.init) ?? a.name, profile: a, selected: filter == a.id) {
                        filter = filter == a.id ? nil : a.id
                        fitAll()
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .sensoryFeedback(.selection, trigger: filter)
    }

    private func chip(title: String, profile: Profile?, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                if let profile { AvatarView(profile: profile, size: 24) }
                Text(title).font(.system(.subheadline, design: .rounded, weight: .bold))
            }
            .foregroundStyle(selected ? Color.pcInk : .white)
            .padding(.leading, profile == nil ? 14 : 6).padding(.trailing, 14).frame(height: 38)
            .background(Capsule().fill(selected ? Color.white : Color.pcInk.opacity(0.6)))
            .background(.ultraThinMaterial, in: Capsule())
        }
        .buttonStyle(PressScaleStyle(scale: 0.95))
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func fitAll() {
        withAnimation(.smooth(duration: 0.6)) { position = .automatic }
    }
}

struct Triangle: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY)); p.addLine(to: CGPoint(x: r.maxX, y: r.minY)); p.addLine(to: CGPoint(x: r.midX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}
