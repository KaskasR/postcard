import SwiftUI
import TripCore

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(SocialStore.self) private var social
    @State private var editingPassport = false
    @State private var confirmSignOut = false
    @State private var confirmDelete = false
    @State private var deleting = false
    @AppStorage(GlobeStyle.storageKey) private var styleRaw = GlobeStyle.satellite.rawValue
    @State private var radius: Double = 200
    @State private var confirmReset = false
    @State private var showCredits = false

    private let columns = [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)]

    var body: some View {
        NavigationStack {
            ZStack {
                PCBackground()
                ScrollView {
                    VStack(alignment: .leading, spacing: 22) {
                        Text("Settings").font(.pcDisplay(34)).padding(.top, 8)

                        account

                        SectionHeader(title: "Video globe")
                        LazyVGrid(columns: columns, spacing: 12) {
                            ForEach(GlobeStyle.allCases) { style in
                                StyleTile(style: style, selected: styleRaw == style.rawValue) {
                                    withAnimation(.easeOut(duration: 0.15)) { styleRaw = style.rawValue }
                                }
                            }
                        }

                        SectionHeader(title: "Local area")
                        VStack(alignment: .leading, spacing: 10) {
                            HStack {
                                Text("Counts as home within").font(.subheadline)
                                Spacer()
                                if radius != 200 {
                                    Button("Reset") { radius = 200; model.setRadius(200) }
                                        .font(.system(.caption, design: .rounded, weight: .bold))
                                        .foregroundStyle(Color.pcLilac)
                                        .padding(.horizontal, 10).padding(.vertical, 5)
                                        .background(Capsule().fill(Color.pcRaised))
                                }
                                Text("\(Int(radius)) km").font(.system(.headline, design: .rounded, weight: .bold)).monospacedDigit()
                                    .foregroundStyle(Color.pcLime)
                            }
                            Slider(value: $radius, in: 50...500, step: 25) { editing in
                                if !editing && radius != model.homeRadiusKm { model.setRadius(radius) }
                            }
                            .tint(.pcLime)
                            Text("Day trips and weekends closer than this to home (like the city or the coast nearby) are part of home, not trips.")
                                .font(.caption).foregroundStyle(Color.pcSecondary)
                        }
                        .padding(16).pcCard(radius: 22)

                        SectionHeader(title: "Your photos")
                        VStack(spacing: 0) {
                            row("arrow.clockwise", "Rescan \(model.yearTitle)", tint: .pcLilac) { Task { await model.start() } }
                            Divider().overlay(Color.pcStroke)
                            row("questionmark.circle", "Review doubtful stops", tint: .pcPink) { model.showReview = true }
                            Divider().overlay(Color.pcStroke)
                            row("sparkles", "Show the sample year", tint: .pcLime) { Task { await model.loadDemo() } }
                            Divider().overlay(Color.pcStroke)
                            row("trash", "Start over", tint: .red) { confirmReset = true }
                        }
                        .pcCard(radius: 22)

                        VStack(alignment: .leading, spacing: 8) {
                            Label("Private by design", systemImage: "lock.fill").font(.headline)
                            Text("Postcard finds your trips on your phone, from the date and location of your photos. Photos only leave your phone when you send a postcard, and then only the ones you picked, without their hidden details (camera, exact time). Postcards are visible to the friends you add and no one else. To draw road routes and close-up maps, the areas you travelled are sent to Apple Maps (no photos, no account).")
                                .font(.caption).foregroundStyle(Color.pcSecondary)
                            Button("Map & image credits") { showCredits = true }.font(.caption.weight(.semibold)).foregroundStyle(Color.pcLilac)
                        }
                        .padding(16).pcCard(radius: 22)

                        HStack {
                            Spacer()
                            VStack(spacing: 6) {
                                Image("postcard-logo").renderingMode(.template).resizable().scaledToFit().frame(width: 70)
                                    .foregroundStyle(.white.opacity(0.5))
                                Text("Version 1.0").font(.caption2).foregroundStyle(Color.pcSecondary)
                            }
                            Spacer()
                        }
                    }
                    .padding(.horizontal, 20).padding(.bottom, 110)
                }
                .scrollIndicators(.hidden)
            }
            .toolbar(.hidden, for: .navigationBar)
            .modifier(SocialDestinations())
        }
        .onAppear { radius = model.homeRadiusKm }
        .confirmationDialog("Start over?", isPresented: $confirmReset, titleVisibility: .visible) {
            Button("Forget this scan", role: .destructive) { model.reset() }
        } message: { Text("Your photos are not touched. Postcard just forgets the trips it found.") }
        .sheet(isPresented: $editingPassport) {
            NavigationStack {
                CreatePassportView(editing: social.me)
                    .navigationTitle("Edit passport").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { editingPassport = false } } }
            }
        }
        .confirmationDialog("Sign out of Postcard?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Sign out", role: .destructive) { Task { await social.signOut() } }
        } message: { Text("Your postcards stay on your account. Your trips and stats stay on this phone.") }
        .alert("Delete your account?", isPresented: $confirmDelete) {
            Button("Delete forever", role: .destructive) {
                Task { deleting = true; _ = await social.deleteAccount(); deleting = false }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This deletes your passport, every postcard and photo you've sent, your replies and your friends list from our server, right away. It can't be undone. Your trips and photos on this phone aren't touched.")
        }
        .sheet(isPresented: $showCredits) { CreditsView().presentationDetents([.medium]).presentationBackground(Color.pcInk) }
    }

    @ViewBuilder private var account: some View {
        SectionHeader(title: "Account")
        VStack(spacing: 0) {
            switch social.phase {
            case .ready:
                if let me = social.me {
                    Button { editingPassport = true } label: {
                        HStack(spacing: 12) {
                            AvatarView(profile: me, size: 44)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(me.name).font(.system(.headline, design: .rounded, weight: .bold))
                                Text("@\(me.username) · Edit passport").font(.caption).foregroundStyle(Color.pcSecondary)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.pcSecondary)
                        }
                        .padding(14).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(Color.pcStroke)
                }
                NavigationLink(value: SocialRoute.friends) {
                    HStack(spacing: 12) {
                        PMIcon(kind: .friends, size: 18, color: .pcLime)
                        Text("Friends")
                        Spacer()
                        Text("\(social.friends.count)").foregroundStyle(Color.pcSecondary)
                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.pcSecondary)
                    }
                    .font(.system(.subheadline, design: .rounded, weight: .semibold))
                    .padding(14).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Divider().overlay(Color.pcStroke)
                if social.isDemo {
                    row("xmark.circle", "Leave sample friends", tint: .pcLime) { Task { await social.leaveDemo() } }
                } else {
                    row("rectangle.portrait.and.arrow.right", "Sign out", tint: .pcLilac) { confirmSignOut = true }
                    Divider().overlay(Color.pcStroke)
                    row("trash", deleting ? "Deleting…" : "Delete account", tint: .red) { confirmDelete = true }
                }
            case .needsProfile:
                row("person.crop.circle.badge.plus", "Finish your passport", tint: .pcLime) { model.tab = .arrivals }
                Divider().overlay(Color.pcStroke)
                row("rectangle.portrait.and.arrow.right", "Sign out", tint: .pcLilac) { Task { await social.signOut() } }
            case .signedOut, .loading:
                row("person.crop.circle", "Sign in to share with friends", tint: .pcLime) { model.tab = .arrivals }
            case .unavailable:
                Text("Friends aren't available in this version.").font(.subheadline).foregroundStyle(Color.pcSecondary).padding(14)
            }
        }
        .foregroundStyle(.white)
        .pcCard(radius: 22)
    }

    private func row(_ icon: String, _ title: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 15, weight: .bold)).foregroundStyle(tint)
                    .frame(width: 32, height: 32).background(Circle().fill(tint.opacity(0.15)))
                Text(title).font(.system(.body, design: .rounded, weight: .medium))
                Spacer()
                Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.pcSecondary)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct StyleTile: View {
    let style: GlobeStyle
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                ZStack {
                    Circle().fill(Color.black)
                    Image("\(style.assetName)-thumb").resizable().scaledToFill()
                        .frame(width: 112, height: 112)
                        .clipShape(Circle())
                        .overlay(Circle().fill(RadialGradient(colors: [.clear, .black.opacity(0.55)], center: .init(x: 0.35, y: 0.35),
                                                              startRadius: 10, endRadius: 75)))
                    Circle().stroke(Color(style.atmosphere).opacity(0.6), lineWidth: 2).blur(radius: 2)
                }
                .frame(width: 112, height: 112)
                .frame(maxWidth: .infinity)
                VStack(alignment: .leading, spacing: 2) {
                    Text(style.title).font(.system(.subheadline, design: .rounded, weight: .bold))
                    Text(style.subtitle).font(.caption2).foregroundStyle(Color.pcSecondary)
                }
            }
            .padding(14)
            .pcCard(radius: 22, fill: selected ? Color.pcRaised : Color.pcPlum)
            .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).stroke(selected ? Color.pcLilac : .clear, lineWidth: 2))
            .overlay(alignment: .topTrailing) {
                if selected {
                    Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(Color.pcLilac).padding(10)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(style.title) globe")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct CreditsView: View {
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Credits").font(.pcDisplay(26))
                Text("Blue Marble: NASA Earth Observatory (Reto Stöckli), public domain.")
                Text("City Lights: NASA Earth Observatory / Joshua Stevens, Suomi NPP VIIRS data (Miguel Román, NASA GSFC), public domain.")
                Text("Natural Relief, Pastel Atlas, Postcard Plum, Dot Matrix: made with Natural Earth data, public domain.")
                Text("City names: GeoNames (geonames.org), CC BY 4.0.")
                Text("Road routes, place lookup and close-up map imagery: Apple Maps. Close-ups in videos are credited “Close-up maps © Apple”.")
                Text("Country borders: Natural Earth, public domain.")
            }
            .font(.subheadline).foregroundStyle(Color.pcSecondary)
            .padding(24)
        }
    }
}
