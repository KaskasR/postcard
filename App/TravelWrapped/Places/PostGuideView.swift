import SwiftUI
import TripCore

/// Posting a reviewed trip as a guide: the places you confirmed, one photo each, with your
/// ratings and tips. Friends see it on their map and can save places for their own trips.
struct PostGuideView: View {
    let title: String
    let entries: [StopEntry]
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var caption = ""
    @State private var included: Set<String>
    @State private var sent = false
    @FocusState private var focused: Bool

    private static let maxPhotos = 20

    init(title: String, entries: [StopEntry]) {
        self.title = title
        let settled = entries.filter { $0.isSettled && $0.place != nil }
        self.entries = settled
        _name = State(initialValue: String(title.prefix(60)))
        // Subway stops and tunnels rarely help a friend: left out to start with, one tap to add back.
        _included = State(initialValue: Set(settled.filter { e in
            ![.transit, .other].contains(StopCategory(e.kind ?? e.place?.kind)) || e.rating != nil || !e.tip.isEmpty
        }.map(\.id)))
    }

    private var chosen: [StopEntry] { entries.filter { included.contains($0.id) } }

    var body: some View {
        NavigationStack {
            ZStack {
                PCBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("SHARE AS A GUIDE").font(.pcLabel).tracking(1.5).foregroundStyle(Color.pcLime)
                            Text("Friends see your places on their map, and can save them for their own trip.")
                                .font(.subheadline).foregroundStyle(Color.pcSecondary)
                        }
                        VStack(spacing: 10) {
                            TextField("Trip name", text: $name)
                                .font(.pcDisplay(24)).focused($focused)
                                .onChange(of: name) { _, v in if v.count > 60 { name = String(v.prefix(60)) } }
                            Divider().overlay(Color.pcStroke)
                            TextField("A line about the trip (optional)", text: $caption, axis: .vertical)
                                .lineLimit(1...4).focused($focused)
                                .onChange(of: caption) { _, v in if v.count > 500 { caption = String(v.prefix(500)) } }
                        }
                        .padding(16).pcCard(radius: 22)

                        HStack {
                            SectionHeader(title: "\(chosen.count) of \(entries.count) places")
                            Spacer()
                            Button(included.count == entries.count ? "None" : "All") {
                                withAnimation(Motion.select) { included = included.count == entries.count ? [] : Set(entries.map(\.id)) }
                            }
                            .font(.system(.subheadline, design: .rounded, weight: .bold)).foregroundStyle(Color.pcLilac)
                        }
                        if entries.isEmpty {
                            Text("Confirm a few stops first: tap Yes on the places you went.")
                                .font(.subheadline).foregroundStyle(Color.pcSecondary)
                        }
                        ForEach(entries) { e in row(e) }
                        if chosen.count > Self.maxPhotos {
                            Text("The first \(Self.maxPhotos) places get a photo; the rest are shared as places only.")
                                .font(.footnote).foregroundStyle(Color.pcSecondary)
                        }
                    }
                    .padding(.horizontal, 20).padding(.top, 8).padding(.bottom, 130)
                }
                .scrollDismissesKeyboard(.interactively)
                VStack { Spacer(); sendBar }
                if sent { AirmailSend().transition(.opacity) }
            }
            .navigationTitle("New guide")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(.hidden, for: .navigationBar)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.foregroundStyle(.white) }
                ToolbarItem(placement: .keyboard) { HStack { Spacer(); Button("Done") { focused = false }.bold() } }
            }
        }
        .interactiveDismissDisabled(social.posting)
        .foregroundStyle(.white)
    }

    private func row(_ e: StopEntry) -> some View {
        let on = included.contains(e.id)
        let cat = StopCategory(e.kind ?? e.place?.kind)
        return Button {
            withAnimation(Motion.select) { if on { included.remove(e.id) } else { included.insert(e.id) } }
        } label: {
            HStack(spacing: 12) {
                LibraryPhoto(id: e.photoIDs.first ?? "", size: CGSize(width: 120, height: 120))
                    .frame(width: 52, height: 52).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text(e.place?.name ?? "Place").font(.system(.headline, design: .rounded, weight: .bold)).lineLimit(1)
                    HStack(spacing: 6) {
                        Text(cat.title.uppercased()).font(.pcLabel).tracking(1.1).foregroundStyle(cat.tint)
                        if let r = e.rating { Text("· \(StopRating(rawValue: r.rawValue)?.title ?? "")").font(.caption.weight(.semibold)).foregroundStyle(Color.pcSecondary) }
                    }
                    if !e.tip.isEmpty { Text("“\(e.tip)”").font(.footnote).foregroundStyle(Color.pcSecondary).lineLimit(2) }
                }
                Spacer()
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 24)).foregroundStyle(on ? Color.pcLime : Color.pcSecondary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.pcRaised))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(on ? Color.pcLime.opacity(0.6) : Color.pcStroke, lineWidth: 1))
            .opacity(on ? 1 : 0.55)
        }
        .buttonStyle(PressScaleStyle(scale: 0.98))
        .accessibilityLabel("\(e.place?.name ?? "Place"), \(on ? "included" : "left out")")
    }

    @ViewBuilder private var sendBar: some View {
        let signedIn = social.phase == .ready
        VStack(spacing: 8) {
            if !signedIn {
                Text("Sign in on Arrivals to share with friends.").font(.footnote).foregroundStyle(Color.pcSecondary)
            }
            Button { Task { await send() } } label: {
                HStack(spacing: 10) {
                    if social.posting { ProgressView().tint(Color.pcInk) } else { PMIcon(kind: .plane, size: 20, color: .pcInk) }
                    Text(social.posting ? "Sending…" : "Send to friends")
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PCPrimaryButtonStyle())
            .disabled(!canSend)
            .opacity(canSend ? 1 : 0.5)
        }
        .padding(.horizontal, 20).padding(.bottom, 12).padding(.top, 14)
        .background(LinearGradient(colors: [Color.pcInk.opacity(0), Color.pcInk], startPoint: .top, endPoint: .center).ignoresSafeArea())
    }

    private var canSend: Bool {
        social.phase == .ready && !chosen.isEmpty && !social.posting && !name.trimmingCharacters(in: .whitespaces).isEmpty
    }

    private func send() async {
        let list = chosen.sorted { $0.start < $1.start }
        var photos: [DraftPhoto] = []
        var stops: [StopDraft] = []
        for e in list {
            guard let place = e.place else { continue }
            var index: Int?
            if photos.count < Self.maxPhotos, let pid = e.photoIDs.first {
                index = photos.count
                photos.append(DraftPhoto(id: pid, date: e.start, lat: place.coordinate.latitude, lng: place.coordinate.longitude))
            }
            stops.append(StopDraft(photoIndex: index, name: place.name, category: StopCategory(e.kind ?? place.kind),
                                   city: name.trimmingCharacters(in: .whitespaces), lat: place.coordinate.latitude, lng: place.coordinate.longitude,
                                   rating: e.rating.flatMap { StopRating(rawValue: $0.rawValue) },
                                   tip: e.tip.trimmingCharacters(in: .whitespacesAndNewlines), visitedAt: e.start))
        }
        guard !photos.isEmpty else { social.lastError = "These places have no photos on this phone."; return }
        let title = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let draft = PostcardDraft(kind: .trip, title: title, caption: caption.trimmingCharacters(in: .whitespacesAndNewlines),
                                  place: title, photos: photos, neighbourhoodOnly: false, stops: stops)
        if await social.post(draft) {
            withAnimation(Motion.appear) { sent = true }
            try? await Task.sleep(for: .seconds(1.3))
            dismiss()
        }
    }
}
