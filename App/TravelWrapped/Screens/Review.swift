import SwiftUI
import MapKit
import TripCore

/// "Were you really there?" One card per doubtful stop, with its photos to look at
/// (tap to open full screen) and a map of where they say they were taken.
struct ReviewView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ZStack {
                PCBackground()
                if model.reviewQueue.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "checkmark.seal.fill").font(.system(size: 44)).foregroundStyle(Color.pcLime)
                        Text("All checked").font(.pcDisplay(26))
                        Text("Your trips only include places you've confirmed.").foregroundStyle(Color.pcSecondary)
                        Button("Done") { dismiss() }.buttonStyle(PCPrimaryButtonStyle()).padding(.top, 10).padding(.horizontal, 40)
                    }
                    .padding()
                    .task {
                        // Everything's checked: close on our own after a moment.
                        try? await Task.sleep(for: .seconds(1.2))
                        if model.reviewQueue.isEmpty { dismiss() }
                    }
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            Text("A few stops look unusual: maybe photos someone sent you. Take a look and tell us if you were there.")
                                .font(.system(.subheadline, design: .rounded)).foregroundStyle(Color.pcSecondary)
                            ForEach(model.reviewQueue, id: \.reviewKey) { visit in
                                ReviewCard(visit: visit)
                                    .transition(.asymmetric(insertion: .opacity, removal: .move(edge: .leading).combined(with: .opacity)))
                            }
                        }
                        .padding(18)
                        .animation(.spring(response: 0.4, dampingFraction: 0.85), value: model.reviewQueue.map(\.reviewKey))
                    }
                }
            }
            .navigationTitle(model.reviewQueue.isEmpty ? "" : "Check \(model.reviewQueue.count) stop\(model.reviewQueue.count == 1 ? "" : "s")")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(model.reviewQueue.isEmpty ? "Close" : "Later") { dismiss() }.foregroundStyle(Color.pcLilac)
                }
            }
        }
    }
}

struct ReviewCard: View {
    @Environment(AppModel.self) private var model
    let visit: Visit
    @State private var viewer: PhotoViewerItem?

    var body: some View {
        let name = model.place(visit.placeID)?.name
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top, spacing: 12) {
                Text(name?.flag ?? "📍").font(.system(size: 30))
                    .frame(width: 52, height: 52).background(Circle().fill(Color.pcRaised))
                VStack(alignment: .leading, spacing: 3) {
                    Text(model.label(visit.placeID)).font(.system(.title3, design: .rounded, weight: .bold))
                    Text("\(visit.start.formatted(date: .abbreviated, time: .omitted)) · \(visit.photoIDs.count) photo\(visit.photoIDs.count == 1 ? "" : "s")")
                        .font(.subheadline).foregroundStyle(Color.pcSecondary)
                }
                Spacer()
            }

            // Photos: tap any to see it big.
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(visit.photoIDs.prefix(12).enumerated()), id: \.element) { i, id in
                        Button { viewer = PhotoViewerItem(ids: visit.photoIDs, index: i) } label: {
                            LibraryPhoto(id: id, size: CGSize(width: 110, height: 140))
                                .frame(width: 110, height: 140)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay(alignment: .bottomTrailing) {
                                    Image(systemName: "arrow.up.left.and.arrow.down.right")
                                        .font(.caption2.bold()).padding(6)
                                        .background(Circle().fill(Color.pcInk.opacity(0.6))).padding(6)
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Map(initialPosition: .region(MKCoordinateRegion(
                center: CLLocationCoordinate2D(latitude: visit.center.latitude, longitude: visit.center.longitude),
                span: MKCoordinateSpan(latitudeDelta: 8, longitudeDelta: 8)))) {
                Marker(model.label(visit.placeID), coordinate: CLLocationCoordinate2D(latitude: visit.center.latitude, longitude: visit.center.longitude))
                    .tint(Color.pcPink)
            }
            .mapStyle(.standard(pointsOfInterest: .excludingAll))
            .allowsHitTesting(false)
            .frame(height: 110)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

            if !visit.reviewReasons.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(visit.reviewReasons, id: \.self) { r in
                        Label(r.prefix(1).uppercased() + r.dropFirst(), systemImage: "questionmark.circle")
                            .font(.caption).foregroundStyle(Color.pcSecondary)
                    }
                }
            }

            HStack(spacing: 10) {
                Button { withAnimation { model.reject(visit) } } label: { Label("Not me", systemImage: "xmark") }
                    .buttonStyle(PCSecondaryButtonStyle())
                Button { withAnimation { model.confirm(visit) } } label: { Label("I was there", systemImage: "checkmark") }
                    .buttonStyle(PCPrimaryButtonStyle())
            }
        }
        .padding(16)
        .pcCard()
        .fullScreenCover(item: $viewer) { PhotoViewer(item: $0) }
    }
}

extension Visit {
    /// Stable across re-analysis (visit ids are renumbered; a stop's first photo isn't).
    var reviewKey: String { photoIDs.first ?? "\(id)" }
}
