import SwiftUI
import PhotosUI
import CoreImage.CIFilterBuiltins

// MARK: - Join (signed out)

/// The Arrivals tab before you have an account: one email field, a one-tap link, no password.
struct JoinView: View {
    @Environment(SocialStore.self) private var social
    @State private var email = ""
    @State private var sentTo: String?
    @State private var sending = false
    @State private var cooldown = 0
    @State private var shown = false
    @FocusState private var focused: Bool

    private var valid: Bool {
        email.range(of: #"^[A-Z0-9a-z._%+\-]+@[A-Za-z0-9.\-]+\.[A-Za-z]{2,}$"#, options: .regularExpression) != nil
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                Spacer(minLength: 30)
                ZStack {
                    ForEach(0..<3, id: \.self) { i in
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill([Color.pcLilac, .pcLime, .pcPink][i])
                            .frame(width: 120, height: 84)
                            .overlay(alignment: .topTrailing) { PMIcon(kind: .stamp, size: 20, color: .pcInk.opacity(0.6)).padding(8) }
                            .overlay(WaveBand().stroke(Color.pcInk.opacity(0.25), lineWidth: 1.2).padding(16))
                            .rotationEffect(.degrees(shown ? Double(i - 1) * 12 : 0))
                            .offset(x: shown ? CGFloat(i - 1) * 46 : 0, y: shown ? CGFloat(abs(i - 1)) * 10 : 0)
                    }
                }
                .frame(height: 140)
                .animation(Motion.flip.delay(0.1), value: shown)
                .accessibilityHidden(true)
                VStack(spacing: 8) {
                    Text("Arrivals").font(.pcDisplay(34))
                    Text("See where your friends have been this week, and send them yours. Only friends you add can see your postcards.")
                        .font(.subheadline).foregroundStyle(Color.pcSecondary).multilineTextAlignment(.center)
                }
                if let sentTo { sentCard(sentTo) } else { form }
                Button("Look around with sample friends") { Task { await social.start(demo: true) } }
                    .font(.system(.subheadline, design: .rounded, weight: .semibold)).foregroundStyle(Color.pcLilac)
                    .padding(.top, 4)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 120)
            .foregroundStyle(.white)
        }
        .scrollDismissesKeyboard(.interactively)
        .onAppear { shown = true }
        .task(id: cooldown) {
            guard cooldown > 0 else { return }
            try? await Task.sleep(for: .seconds(1))
            cooldown -= 1
        }
    }

    private var form: some View {
        VStack(spacing: 12) {
            TextField("Your email", text: $email)
                .textContentType(.emailAddress)
                .keyboardType(.emailAddress)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focused)
                .submitLabel(.send)
                .onSubmit { if valid { Task { await send() } } }
                .padding(.horizontal, 18).frame(height: 54)
                .background(Capsule().fill(Color.pcRaised))
                .overlay(Capsule().stroke(focused ? Color.pcLilac : Color.pcStroke, lineWidth: focused ? 2 : 1))
            Button { Task { await send() } } label: {
                HStack(spacing: 8) {
                    if sending { ProgressView().tint(Color.pcInk) }
                    Text("Email me a sign-in link")
                }
            }
            .buttonStyle(PCAccentButtonStyle())
            .disabled(!valid || sending)
            .opacity(valid ? 1 : 0.5)
            Text("No password. We only use your email to sign you in.")
                .font(.caption).foregroundStyle(Color.pcSecondary)
        }
    }

    private func sentCard(_ address: String) -> some View {
        VStack(spacing: 14) {
            PMIcon(kind: .postcard, size: 34, color: .pcLime)
                .frame(width: 70, height: 70).background(Circle().fill(Color.pcRaised))
            Text("Check your email").font(.system(.title3, design: .rounded, weight: .heavy))
            Text("We sent a link to \(address). Open it on this iPhone and tap the link. Postcard opens and you're in.")
                .font(.subheadline).foregroundStyle(Color.pcSecondary).multilineTextAlignment(.center)
            HStack(spacing: 12) {
                Button("Use a different email") { sentTo = nil }
                    .buttonStyle(PCSecondaryButtonStyle())
                Button(cooldown > 0 ? "Resend in \(cooldown)s" : "Resend") { Task { await send(address) } }
                    .buttonStyle(PCSecondaryButtonStyle())
                    .disabled(cooldown > 0 || sending)
            }
            if let mail = URL(string: "message://") {
                Link("Open Mail", destination: mail)
                    .font(.system(.subheadline, design: .rounded, weight: .bold)).foregroundStyle(Color.pcLilac)
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .pcCard(radius: 26)
        .transition(.scale(scale: 0.95).combined(with: .opacity))
    }

    private func send(_ address: String? = nil) async {
        let to = (address ?? email).trimmingCharacters(in: .whitespaces).lowercased()
        sending = true
        defer { sending = false }
        if await social.sendEmailCode(to) {
            focused = false
            withAnimation(Motion.pop) { sentTo = to }
            cooldown = 60
        }
    }
}

// MARK: - Create / edit passport

struct CreatePassportView: View {
    @Environment(SocialStore.self) private var social
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var editing: Profile? = nil

    @State private var name = ""
    @State private var username = ""
    @State private var bio = ""
    @State private var homeBase = ""
    @State private var homeCode = ""
    @State private var nextStop = ""
    @State private var color: PassportColor = .plum
    @State private var photoItem: PhotosPickerItem?
    @State private var photo: UIImage?
    @State private var available: Bool?
    @State private var checking = false
    @State private var saving = false
    @State private var issued = false
    @FocusState private var focus: Int?

    private var usernameValid: Bool {
        username.range(of: "^[a-z0-9_.]{3,20}$", options: .regularExpression) != nil
            && !username.hasPrefix(".") && !username.hasSuffix(".") && !username.contains("..")
    }
    private var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty && usernameValid && (available ?? false || username == editing?.username) && !saving
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                if editing == nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Your passport").font(.pcDisplay(32))
                        Text("This is what friends see. You can change it any time.").font(.subheadline).foregroundStyle(Color.pcSecondary)
                    }
                    .padding(.top, 12)
                }
                PassportDataPage(profile: preview, compact: true)
                    .overlay {
                        if let photo {
                            Image(uiImage: photo).resizable().scaledToFill().frame(width: 76, height: 76)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                                .padding(.leading, 18).padding(.top, 48)
                        }
                    }
                    .overlay {
                        if issued {
                            PMIcon(kind: .stamp, size: 120, color: .pcLime.opacity(0.85)).blendMode(.plusLighter)
                                .stampLand(issued, tilt: -14)
                        }
                    }
                    .animation(Motion.select, value: color)
                PhotosPicker(selection: $photoItem, matching: .images) {
                    Label(photo == nil && editing?.avatarPath == nil ? "Add a photo" : "Change photo", systemImage: "camera.fill")
                }
                .buttonStyle(PCSecondaryButtonStyle())
                fields
                colours
                Button {
                    Task { await save() }
                } label: {
                    HStack(spacing: 8) {
                        if saving { ProgressView().tint(Color.pcInk) }
                        Text(editing == nil ? "Issue my passport" : "Save")
                    }
                }
                .buttonStyle(PCAccentButtonStyle())
                .disabled(!canSave)
                .opacity(canSave ? 1 : 0.5)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 120)
            .foregroundStyle(.white)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(PCBackground())
        .toolbar {
            ToolbarItem(placement: .keyboard) { HStack { Spacer(); Button("Done") { focus = nil }.bold() } }
        }
        .onAppear(perform: prefill)
        .onChange(of: photoItem) { _, item in
            Task {
                if let data = try? await item?.loadTransferable(type: Data.self), let img = UIImage(data: data) { photo = img }
            }
        }
        .task(id: username) { await check() }
    }

    private var preview: Profile {
        Profile(id: social.me?.id ?? UUID(), username: username.isEmpty ? "you" : username, displayName: name.isEmpty ? "Your name" : name,
                bio: bio, homeBase: homeBase, homeCode: homeCode, nextStop: nextStop, passportColor: color.rawValue,
                avatarPath: editing?.avatarPath, favourites: editing?.favourites ?? [], createdAt: editing?.createdAt ?? Date())
    }

    private var fields: some View {
        VStack(spacing: 0) {
            row("Name") { TextField("Your name", text: $name).textContentType(.name).focused($focus, equals: 0) }
            Divider().overlay(Color.pcStroke)
            row("Username") {
                HStack {
                    Text("@").foregroundStyle(Color.pcSecondary)
                    TextField("username", text: $username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().focused($focus, equals: 1)
                        .onChange(of: username) { _, n in
                            let clean = String(n.lowercased().filter { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "." }.prefix(20))
                                .unicodeScalars.filter { $0.isASCII }.map(String.init).joined()
                            if clean != n { username = clean }
                        }
                    usernameStatus
                }
            }
            Divider().overlay(Color.pcStroke)
            row("Home base") {
                HStack {
                    TextField("City", text: $homeBase).focused($focus, equals: 2)
                        .onChange(of: homeBase) { _, n in if focus == 2 { homeCode = Self.code(n) } }
                    TextField("YYZ", text: $homeCode).frame(width: 56).font(.pcMono(15))
                        .textInputAutocapitalization(.characters).autocorrectionDisabled()
                        .onChange(of: homeCode) { _, n in let c = String(n.uppercased().filter(\.isLetter).prefix(3)); if c != n { homeCode = c } }
                }
            }
            Divider().overlay(Color.pcStroke)
            row("Next stop") { TextField("Where to next? (optional)", text: $nextStop).focused($focus, equals: 3) }
            Divider().overlay(Color.pcStroke)
            row("Bio") {
                TextField("A line about you (optional)", text: $bio, axis: .vertical).lineLimit(1...3).focused($focus, equals: 4)
                    .onChange(of: bio) { _, n in if n.count > 160 { bio = String(n.prefix(160)) } }
            }
        }
        .pcCard(radius: 20)
    }

    @ViewBuilder private var usernameStatus: some View {
        if username == editing?.username, !username.isEmpty {
            EmptyView()
        } else if checking {
            ProgressView().controlSize(.small).tint(.white)
        } else if !username.isEmpty && !usernameValid {
            Text("3–20 letters").font(.caption).foregroundStyle(Color.pcPink)
        } else if let available {
            Image(systemName: available ? "checkmark.circle.fill" : "xmark.circle.fill")
                .foregroundStyle(available ? Color.pcLime : Color.pcPink)
                .accessibilityLabel(available ? "Available" : "Taken")
        }
    }

    private func row<C: View>(_ label: String, @ViewBuilder content: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label.uppercased()).font(.pcLabel).tracking(1).foregroundStyle(Color.pcSecondary)
            content()
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
    }

    private var colours: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("COVER COLOUR").font(.pcLabel).tracking(1).foregroundStyle(Color.pcSecondary)
            HStack(spacing: 12) {
                ForEach(PassportColor.allCases) { c in
                    Button { color = c } label: {
                        Circle().fill(c.color).frame(width: 40, height: 40)
                            .overlay(Circle().stroke(c.accent, lineWidth: 2).padding(4))
                            .overlay(Circle().stroke(Color.white, lineWidth: color == c ? 3 : 0))
                            .scaleEffect(color == c ? 1.1 : 1)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(c.title)
                    .accessibilityAddTraits(color == c ? .isSelected : [])
                }
            }
            .animation(Motion.pop, value: color)
            .sensoryFeedback(.selection, trigger: color)
        }
    }

    static func code(_ city: String) -> String {
        let folded = city.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: .current)
        return String(folded.uppercased().filter { $0.isLetter && $0.isASCII }.prefix(3))
    }

    private func prefill() {
        if let p = editing ?? social.me {
            name = p.displayName; username = p.username; bio = p.bio; homeBase = p.homeBase; homeCode = p.homeCode
            nextStop = p.nextStop; color = p.color
            return
        }
        if let tl = model.timeline, let home = tl.homePlaceID, home < tl.places.count, let city = tl.places[home].name?.city {
            homeBase = city
            homeCode = Self.code(city)
        }
        color = PassportColor.allCases.randomElement() ?? .plum
    }

    private func check() async {
        available = nil
        guard usernameValid, username != editing?.username else { return }
        try? await Task.sleep(for: .milliseconds(400))
        if Task.isCancelled { return }
        checking = true
        available = await social.usernameAvailable(username)
        checking = false
    }

    private func save() async {
        focus = nil
        saving = true
        defer { saving = false }
        var p = editing ?? preview
        p.displayName = name.trimmingCharacters(in: .whitespaces)
        p.username = username
        p.bio = bio.trimmingCharacters(in: .whitespacesAndNewlines)
        p.homeBase = homeBase.trimmingCharacters(in: .whitespaces)
        p.homeCode = homeCode
        p.nextStop = nextStop.trimmingCharacters(in: .whitespaces)
        p.passportColor = color.rawValue
        if editing == nil {
            withAnimation(Motion.thunk) { issued = true }
            try? await Task.sleep(for: .seconds(0.7))
        }
        if await social.saveProfile(p, avatar: photo) {
            if editing != nil { dismiss() }
        } else {
            issued = false
        }
    }
}

// MARK: - Friends

struct FriendsView: View {
    @Environment(SocialStore.self) private var social
    @State private var username = ""
    @State private var result: String?
    @State private var adding = false
    @State private var invite: URL?
    @State private var making = false
    @State private var showBlocked = false
    @FocusState private var focused: Bool

    var body: some View {
        ZStack {
            PCBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    inviteCard
                    addCard
                    if !social.incoming.isEmpty {
                        SectionHeader(title: "Requests")
                        ForEach(social.incoming) { RequestRow(request: $0) }
                    }
                    if !social.outgoing.isEmpty {
                        SectionHeader(title: "Waiting on them")
                        ForEach(social.outgoing) { p in
                            HStack(spacing: 12) {
                                AvatarView(profile: p, size: 40)
                                Text(p.name).font(.system(.subheadline, design: .rounded, weight: .bold))
                                Spacer()
                                Button("Cancel") { Task { await social.cancelRequest(p) } }.buttonStyle(PCSecondaryButtonStyle())
                            }
                            .padding(12).pcCard(radius: 20)
                        }
                    }
                    SectionHeader(title: social.friends.isEmpty ? "Friends" : "Friends · \(social.friends.count)")
                    if social.friends.isEmpty {
                        Text("No friends yet. Share your invite link: it's the quickest way.").font(.subheadline).foregroundStyle(Color.pcSecondary)
                    } else {
                        VStack(spacing: 0) {
                            ForEach(social.friends) { f in
                                NavigationLink(value: SocialRoute.friend(f)) {
                                    HStack(spacing: 12) {
                                        AvatarView(profile: f, size: 42)
                                        VStack(alignment: .leading, spacing: 1) {
                                            Text(f.name).font(.system(.subheadline, design: .rounded, weight: .bold))
                                            Text("@\(f.username)\(f.homeBase.isEmpty ? "" : " · \(f.homeBase)")").font(.caption).foregroundStyle(Color.pcSecondary)
                                        }
                                        Spacer()
                                        Image(systemName: "chevron.right").font(.caption.bold()).foregroundStyle(Color.pcSecondary)
                                    }
                                    .padding(12).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if f.id != social.friends.last?.id { Divider().overlay(Color.pcStroke).padding(.leading, 66) }
                            }
                        }
                        .pcCard(radius: 22)
                    }
                    Button("Blocked people") { showBlocked = true }
                        .font(.system(.subheadline, design: .rounded, weight: .semibold)).foregroundStyle(Color.pcSecondary)
                        .frame(maxWidth: .infinity)
                }
                .padding(16)
                .padding(.bottom, 100)
                .foregroundStyle(.white)
            }
            .scrollDismissesKeyboard(.interactively)
            .refreshable { await social.refreshFriends() }
        }
        .navigationTitle("Friends")
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .sheet(isPresented: $showBlocked) { BlockedView() }
        .task { await social.refreshFriends() }
    }

    private var inviteCard: some View {
        VStack(spacing: 14) {
            if let invite {
                QRCodeView(text: invite.absoluteString)
                    .frame(width: 170, height: 170)
                    .padding(12)
                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color.white))
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel("Invite QR code. A friend can scan it with their iPhone camera.")
                Text("Friends scan this with their camera, or open the link you send. It works once and expires in 14 days.")
                    .font(.caption).foregroundStyle(Color.pcSecondary).multilineTextAlignment(.center)
                ShareLink(item: invite, subject: Text("Join me on Postcard"), message: Text("Add me on Postcard so we can see each other's weeks and trips:")) {
                    Label("Send invite link", systemImage: "square.and.arrow.up")
                }
                .buttonStyle(PCPrimaryButtonStyle())
            } else {
                PMIcon(kind: .qr, size: 34, color: .pcLime).frame(width: 70, height: 70).background(Circle().fill(Color.pcRaised))
                Text("Invite a friend").font(.system(.title3, design: .rounded, weight: .heavy))
                Text("Get a link or QR code. Whoever opens it becomes your friend.").font(.subheadline).foregroundStyle(Color.pcSecondary).multilineTextAlignment(.center)
                Button {
                    Task {
                        making = true
                        let url = await social.createInvite()
                        withAnimation(Motion.pop) { invite = url }
                        making = false
                    }
                } label: {
                    HStack(spacing: 8) { if making { ProgressView().tint(Color.pcInk) }; Text("Make my invite") }
                }
                .buttonStyle(PCAccentButtonStyle())
                .disabled(making)
            }
        }
        .padding(20)
        .frame(maxWidth: .infinity)
        .pcCard(radius: 26)
    }

    private var addCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ADD BY USERNAME").font(.pcLabel).tracking(1).foregroundStyle(Color.pcSecondary)
            HStack(spacing: 10) {
                HStack(spacing: 2) {
                    Text("@").foregroundStyle(Color.pcSecondary)
                    TextField("username", text: $username)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .focused($focused).submitLabel(.send).onSubmit { Task { await add() } }
                }
                .padding(.horizontal, 16).frame(height: 48)
                .background(Capsule().fill(Color.pcRaised))
                Button { Task { await add() } } label: {
                    Group { if adding { ProgressView().tint(Color.pcInk) } else { Text("Add") } }
                        .font(.system(.subheadline, design: .rounded, weight: .heavy)).foregroundStyle(Color.pcInk)
                        .frame(width: 64, height: 48).background(Capsule().fill(Color.white))
                }
                .disabled(username.count < 3 || adding)
                .opacity(username.count < 3 ? 0.5 : 1)
            }
            if let result {
                Text(result).font(.footnote).foregroundStyle(Color.pcSecondary).transition(.opacity)
            }
        }
    }

    private func add() async {
        guard username.count >= 3 else { return }
        adding = true
        defer { adding = false }
        if let r = await social.sendRequest(username: username) {
            withAnimation { result = r.message }
            if r == .sent || r == .accepted { username = "" }
        }
    }
}

struct BlockedView: View {
    @Environment(SocialStore.self) private var social
    @Environment(\.dismiss) private var dismiss
    @State private var blocked: [Profile] = []
    @State private var loading = true
    var body: some View {
        NavigationStack {
            List {
                if loading { ProgressView() }
                else if blocked.isEmpty { Text("You haven't blocked anyone.").foregroundStyle(Color.pcSecondary) }
                ForEach(blocked) { p in
                    HStack {
                        AvatarView(profile: p, size: 36)
                        Text(p.name)
                        Spacer()
                        Button("Unblock") {
                            Task { await social.unblock(p); blocked.removeAll { $0.id == p.id } }
                        }
                        .buttonStyle(.borderless).foregroundStyle(Color.pcLilac)
                    }
                    .listRowBackground(Color.pcPlum)
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.pcInk)
            .navigationTitle("Blocked")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .task { blocked = await social.blocked(); loading = false }
    }
}

/// A crisp QR code for invite links.
struct QRCodeView: View {
    let text: String
    var body: some View {
        if let img = Self.make(text) {
            Image(uiImage: img).interpolation(.none).resizable().scaledToFit()
        } else {
            Color.white
        }
    }

    static func make(_ text: String) -> UIImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let out = f.outputImage else { return nil }
        let scaled = out.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }
}
