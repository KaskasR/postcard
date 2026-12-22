import Foundation
import Observation
import SwiftUI
import Photos
import ImageIO
import UniformTypeIdentifiers
import CryptoKit

/// The friends side of Postcard: who you are, who your friends are, and what they posted.
/// Screens read this; it talks to the server through a `SocialService`.
@MainActor
@Observable
final class SocialStore {
    enum Phase: Equatable {
        case loading          // checking the saved session
        case unavailable      // this build has no server
        case signedOut
        case needsProfile     // signed in, no passport yet
        case ready
    }

    private(set) var phase: Phase = .loading
    private(set) var service: SocialService?
    private(set) var me: Profile?
    private(set) var friends: [Profile] = []
    private(set) var incoming: [FriendRequest] = []
    private(set) var outgoing: [Profile] = []
    private(set) var feed: [Postcard] = []
    private(set) var feedEnd = false
    private(set) var myPostcards: [Postcard] = []
    private(set) var activity: [ActivityItem] = []
    private(set) var saved: [PlaceResult] = []
    /// Stops saved on this run, so a heart stays filled everywhere the same place shows.
    private(set) var savedIDs: Set<UUID> = []
    private(set) var loadingFeed = false
    private(set) var posting = false
    var lastError: String?
    /// A one-line note at the bottom of the screen ("Sent to 4 friends").
    var toast: String?

    /// Postcards you've opened, so bubbles and the feed can show what's new.
    private(set) var seen: Set<UUID> = Set((UserDefaults.standard.array(forKey: "seenPostcards") as? [String] ?? []).compactMap(UUID.init))
    /// When you last opened Activity.
    private(set) var activitySeenAt: Date = UserDefaults.standard.object(forKey: "activitySeenAt") as? Date ?? .distantPast
    /// Pending invite from a link opened before signing in.
    var pendingInvite: String?

    var isDemo: Bool { service?.isDemo ?? false }

    func profile(_ id: UUID) -> Profile? {
        if id == me?.id { return me }
        return friends.first { $0.id == id }
    }

    // MARK: Start

    func start(demo: Bool) async {
        if demo {
            service = DemoSocialService.shared
        } else if service == nil || service?.isDemo == true {
            service = SupabaseService()
        }
        guard let service else { phase = .unavailable; return }
        guard await service.currentUserID() != nil else { phase = .signedOut; return }
        await loadMe()
    }

    private func loadMe() async {
        guard let service else { return }
        do {
            me = try await service.myProfile()
            phase = me == nil ? .needsProfile : .ready
            if me != nil { await refreshAll() }
        } catch let e as ServerError where e == .signedOut {
            phase = .signedOut
        } catch {
            // Offline at launch: keep the session, show what we can, try again later.
            phase = .ready
            lastError = (error as? LocalizedError)?.errorDescription ?? "Couldn't reach Postcard."
        }
    }

    // MARK: Sign in

    func signInWithApple(idToken: String, nonce: String) async {
        await run { try await $0.signInWithApple(idToken: idToken, nonce: nonce) }
        await loadMe()
    }

    func sendEmailCode(_ email: String) async -> Bool {
        await run { try await $0.sendEmailCode(email) }
    }

    func verifyEmailCode(_ email: String, code: String) async -> Bool {
        let ok = await run { try await $0.verifyEmailCode(email, code: code) }
        if ok { await loadMe() }
        return ok
    }

    func handleLink(_ url: URL) async {
        if let token = InviteLink.token(from: url) { _ = await redeem(token); return }
        guard url.scheme == InviteLink.scheme, url.host == "auth" else { return }
        if await run({ try await $0.signIn(fromLink: url) }) { await loadMe() }
    }

    func signInForTesting(email: String, password: String) async {
        if await run({ try await $0.signInForTesting(email: email, password: password) }) { await loadMe() }
    }

    /// Back from sample friends to the real server.
    func leaveDemo() async {
        clear()
        service = SupabaseService()
        phase = .loading
        await start(demo: false)
    }

    func signOut() async {
        if isDemo { await leaveDemo(); return }
        await service?.signOut()
        clear()
        phase = service == nil ? .unavailable : .signedOut
    }

    func deleteAccount() async -> Bool {
        guard let service else { return false }
        do {
            try await service.deleteAccount()
            clear()
            phase = .signedOut
            return true
        } catch {
            lastError = message(error)
            return false
        }
    }

    private func clear() {
        me = nil; friends = []; incoming = []; outgoing = []; feed = []; myPostcards = []; activity = []; saved = []; savedIDs = []
        ImageStore.shared.clearMemory()
    }

    // MARK: Profile

    func usernameAvailable(_ name: String) async -> Bool? {
        guard let service else { return nil }
        return try? await service.usernameAvailable(name)
    }

    @discardableResult
    func saveProfile(_ profile: Profile, avatar: UIImage? = nil) async -> Bool {
        guard let service else { return false }
        do {
            var p = profile
            if let avatar, let jpeg = PhotoPrep.jpeg(avatar, maxSide: 600, quality: 0.82) {
                p.avatarPath = try await service.uploadAvatar(jpeg)
            }
            me = try await service.saveProfile(p, isNew: me == nil)
            if phase == .needsProfile {
                phase = .ready
                await refreshAll()
                if let invite = pendingInvite { pendingInvite = nil; _ = await redeem(invite) }
            }
            return true
        } catch {
            lastError = message(error)
            return false
        }
    }

    // MARK: Friends

    func refreshFriends() async {
        guard let service, phase == .ready else { return }
        async let f = try? service.friends()
        async let i = try? service.incomingRequests()
        async let o = try? service.outgoingRequests()
        let (ff, ii, oo) = await (f, i, o)
        if let ff { friends = ff }
        if let ii { incoming = ii }
        if let oo { outgoing = oo }
    }

    func sendRequest(username: String) async -> FriendRequestResult? {
        guard let service else { return nil }
        do {
            let r = try await service.sendFriendRequest(username: username.trimmingCharacters(in: .whitespaces).lowercased()
                .replacingOccurrences(of: "@", with: ""))
            await refreshFriends()
            if r == .accepted { await refreshFeed() }
            return r
        } catch {
            lastError = message(error)
            return nil
        }
    }

    func respond(_ request: FriendRequest, accept: Bool) async {
        incoming.removeAll { $0.id == request.id }
        if await run({ try await $0.respond(to: request.from.id, accept: accept) }) {
            if accept { toast = "You and \(request.from.name) are friends" }
            await refreshFriends()
            if accept { await refreshFeed() }
        } else {
            await refreshFriends()
        }
    }

    func cancelRequest(_ profile: Profile) async {
        outgoing.removeAll { $0.id == profile.id }
        await run { try await $0.cancelRequest(to: profile.id) }
    }

    func removeFriend(_ profile: Profile) async {
        friends.removeAll { $0.id == profile.id }
        feed.removeAll { $0.authorID == profile.id }
        await run { try await $0.removeFriend(profile.id) }
        await refreshFriends()
    }

    func block(_ profile: Profile) async {
        friends.removeAll { $0.id == profile.id }
        incoming.removeAll { $0.from.id == profile.id }
        feed.removeAll { $0.authorID == profile.id }
        if await run({ try await $0.block(profile.id) }) { toast = "Blocked \(profile.name)" }
        await refreshFriends()
    }

    func unblock(_ profile: Profile) async { await run { try await $0.unblock(profile.id) } }

    func blocked() async -> [Profile] { (try? await service?.blocked()) ?? [] }

    func createInvite() async -> URL? {
        guard let service else { return nil }
        do {
            let token = try await service.createInvite()
            return InviteLink.url(token: token)
        } catch {
            lastError = message(error)
            return nil
        }
    }

    func redeem(_ token: String) async -> Profile? {
        guard let service else { return nil }
        guard phase == .ready else { pendingInvite = token; return nil }
        do {
            let p = try await service.redeemInvite(token)
            toast = "You and \(p.name) are friends"
            await refreshFriends()
            await refreshFeed()
            return p
        } catch {
            lastError = message(error)
            return nil
        }
    }

    // MARK: Postcards

    func refreshAll() async {
        await refreshFriends()
        await refreshFeed()
        await refreshMine()
        await refreshActivity()
        await refreshSaved()
    }

    func refreshFeed() async {
        guard let service, phase == .ready else { return }
        loadingFeed = true
        defer { loadingFeed = false }
        do {
            let page = try await service.feed(before: nil, limit: 20)
            feed = page
            feedEnd = page.count < 20
            prefetch(page)
        } catch {
            lastError = message(error)
        }
    }

    func loadMoreFeed() async {
        guard let service, !feedEnd, !loadingFeed, let last = feed.last else { return }
        loadingFeed = true
        defer { loadingFeed = false }
        if let page = try? await service.feed(before: last.createdAt, limit: 20) {
            let known = Set(feed.map(\.id))
            feed += page.filter { !known.contains($0.id) }
            feedEnd = page.count < 20
            prefetch(page)
        }
    }

    func refreshMine() async {
        guard let service, let me else { return }
        if let mine = try? await service.postcards(of: me.id, before: nil, limit: 60) { myPostcards = mine }
    }

    func postcards(of user: UUID) async -> [Postcard] {
        if user == me?.id { return myPostcards }
        return (try? await service?.postcards(of: user, before: nil, limit: 60)) ?? feed.filter { $0.authorID == user }
    }

    // MARK: Guides

    func isSaved(_ stop: GuideStop) -> Bool { savedIDs.contains(stop.id) }

    func refreshSaved() async {
        guard let service, phase == .ready else { return }
        if let list = try? await service.savedStops() { saved = list; savedIDs = Set(list.map(\.id)) }
    }

    /// Saves or unsaves a friend's place, showing the change at once and undoing it if the server says no.
    func toggleSave(_ stop: GuideStop) async {
        guard let service else { return }
        let now = !savedIDs.contains(stop.id)
        if now { savedIDs.insert(stop.id) } else { savedIDs.remove(stop.id); saved.removeAll { $0.id == stop.id } }
        do {
            try await service.saveStop(stop.id, saved: now)
            if now { await refreshSaved() }
            toast = now ? "Saved to your places" : nil
        } catch {
            if now { savedIDs.remove(stop.id) } else { savedIDs.insert(stop.id) }
            lastError = message(error)
        }
    }

    func searchPlaces(_ query: String) async -> [PlaceResult]? {
        guard let service else { return nil }
        do { return try await service.searchPlaces(query) } catch { return nil }
    }

    /// Friends' guides (and your own), newest first: what the map and search draw from.
    var guides: [Postcard] { (feed + myPostcards).filter(\.isGuide).sorted { $0.createdAt > $1.createdAt } }

    func refreshActivity() async {
        guard let service, phase == .ready else { return }
        if let a = try? await service.activity(limit: 60) { activity = a }
    }

    var unreadActivity: Int {
        activity.filter { $0.date > activitySeenAt }.count + incoming.count
    }

    func markActivitySeen() {
        activitySeenAt = Date()
        UserDefaults.standard.set(activitySeenAt, forKey: "activitySeenAt")
    }

    func markSeen(_ postcard: Postcard) {
        guard !seen.contains(postcard.id) else { return }
        seen.insert(postcard.id)
        UserDefaults.standard.set(Array(seen.map(\.uuidString).suffix(2000)), forKey: "seenPostcards")
    }

    /// Friends in the bubble row: those with something new first, newest first.
    var bubbleFriends: [(profile: Profile, postcards: [Postcard], unseen: Bool)] {
        var byAuthor: [UUID: [Postcard]] = [:]
        for p in feed { byAuthor[p.authorID, default: []].append(p) }
        return byAuthor.compactMap { id, cards -> (Profile, [Postcard], Bool)? in
            guard let profile = profile(id) else { return nil }
            let sorted = cards.sorted { $0.createdAt > $1.createdAt }
            return (profile, sorted, sorted.contains { !seen.contains($0.id) })
        }
        .sorted { a, b in
            if a.2 != b.2 { return a.2 }
            return (a.1.first?.createdAt ?? .distantPast) > (b.1.first?.createdAt ?? .distantPast)
        }
    }

    func post(_ draft: PostcardDraft) async -> Bool {
        guard let service else { return false }
        posting = true
        defer { posting = false }
        do {
            var images: [(full: Data, thumb: Data, width: Int, height: Int)] = []
            for photo in draft.photos {
                guard let prepared = await PhotoPrep.prepare(localID: photo.id, demo: service.isDemo) else {
                    throw ServerError(status: 0, message: "One of the photos couldn't be read. It may still be downloading from iCloud.")
                }
                images.append(prepared)
            }
            let card = try await service.post(draft, images: images)
            myPostcards.insert(card, at: 0)
            if !service.isDemo { Posted.markShared(draft.photos.map(\.id)) }
            toast = friends.isEmpty ? "Postcard saved to your profile" : "Sent to \(friends.count) friend\(friends.count == 1 ? "" : "s")"
            return true
        } catch {
            lastError = message(error)
            return false
        }
    }

    func delete(_ postcard: Postcard) async {
        myPostcards.removeAll { $0.id == postcard.id }
        if await run({ try await $0.deletePostcard(postcard) }) { toast = "Postcard deleted" }
    }

    func react(_ postcard: Postcard, _ kind: ReactionKind?) async {
        func apply(_ list: inout [Postcard]) {
            guard let i = list.firstIndex(where: { $0.id == postcard.id }) else { return }
            var p = list[i]
            if let old = p.myReaction, let j = p.reactions.firstIndex(where: { $0.kind == old }) {
                p.reactions[j].count -= 1
                if p.reactions[j].count <= 0 { p.reactions.remove(at: j) }
            }
            if let kind {
                if let j = p.reactions.firstIndex(where: { $0.kind == kind }) { p.reactions[j].count += 1 }
                else { p.reactions.append(ReactionCount(kind: kind, count: 1)) }
            }
            p.myReaction = kind
            list[i] = p
        }
        apply(&feed); apply(&myPostcards)
        await run { try await $0.react(postcard.id, kind: kind) }
    }

    func replies(_ postcard: Postcard) async -> [Reply] { (try? await service?.replies(postcard.id)) ?? [] }

    func reply(_ postcard: Postcard, _ text: String) async -> Reply? {
        guard let service else { return nil }
        do {
            let r = try await service.reply(postcard.id, body: text)
            if let i = feed.firstIndex(where: { $0.id == postcard.id }) { feed[i].replyCount += 1 }
            if let i = myPostcards.firstIndex(where: { $0.id == postcard.id }) { myPostcards[i].replyCount += 1 }
            return r
        } catch {
            lastError = message(error)
            return nil
        }
    }

    func report(postcard: Postcard?, user: Profile?, reason: String) async {
        if await run({ try await $0.report(postcard: postcard?.id, user: user?.id, reason: reason) }) {
            toast = "Thanks. We'll take a look."
        }
    }

    // MARK: Images

    func urls(for paths: [String]) async -> [String: URL] {
        guard let service else { return [:] }
        return (try? await service.imageURLs(paths: paths)) ?? [:]
    }

    private func prefetch(_ cards: [Postcard]) {
        let paths = cards.flatMap { $0.photos.prefix(4).map(\.thumbPath) } + friends.compactMap(\.avatarPath)
        Task { await ImageStore.shared.prefetch(paths: paths, store: self) }
    }

    // MARK: Helpers

    @discardableResult
    private func run(_ body: (SocialService) async throws -> Void) async -> Bool {
        guard let service else { lastError = ServerError.notConfigured.message; return false }
        do {
            try await body(service)
            return true
        } catch let e as ServerError where e == .signedOut {
            phase = .signedOut
            lastError = e.message
            return false
        } catch {
            lastError = message(error)
            return false
        }
    }

    private func message(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? "Something went wrong. Try again."
    }
}

// MARK: - Invite links

enum InviteLink {
    static let scheme = "postcard"
    static func url(token: String) -> URL { URL(string: "\(scheme)://invite/\(token)")! }
    static func token(from url: URL) -> String? {
        guard url.scheme == scheme, url.host == "invite" else { return nil }
        let t = url.lastPathComponent.lowercased()
        return t.range(of: "^[0-9a-f]{64}$", options: .regularExpression) != nil ? t : nil
    }
}

// MARK: - Photos already shared

/// Which of your photos you've already posted, so suggestions don't repeat them.
enum Posted {
    private static let key = "sharedPhotoIDs"
    static var ids: Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
    static func markShared(_ new: [String]) {
        var all = ids
        all.formUnion(new)
        UserDefaults.standard.set(Array(all.suffix(5000)), forKey: key)
        UserDefaults.standard.set(Date(), forKey: "lastPostedAt")
    }
    static var lastPostedAt: Date? { UserDefaults.standard.object(forKey: "lastPostedAt") as? Date }
}

// MARK: - Preparing photos for upload

enum PhotoPrep {
    /// A fresh JPEG with no metadata at all (no location, camera or time): the image is redrawn
    /// from pixels, so nothing from the original file can come along.
    static func jpeg(_ image: UIImage, maxSide: CGFloat, quality: CGFloat) -> Data? {
        let size = image.size
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        let redrawn = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            image.draw(in: CGRect(origin: .zero, size: target))
        }
        guard let cg = redrawn.cgImage else { return nil }
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(dest, cg, [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return data as Data
    }

    static func prepare(localID: String, demo: Bool) async -> (full: Data, thumb: Data, width: Int, height: Int)? {
        guard let image = await PhotoLoader.shared.image(id: localID, size: CGSize(width: 1800, height: 1800),
                                                          contentMode: .aspectFit, network: true) else { return nil }
        guard let full = jpeg(image, maxSide: 1600, quality: 0.8), let thumb = jpeg(image, maxSide: 480, quality: 0.75) else { return nil }
        let scale = min(1, 1600 / max(image.size.width, image.size.height))
        return (full, thumb, Int(image.size.width * scale), Int(image.size.height * scale))
    }
}

// MARK: - Image cache

/// Friends' photos, cached by their storage path (links expire, paths don't): in memory while
/// the app runs and on disk between launches, so scrolling back never downloads twice.
actor ImageStore {
    static let shared = ImageStore()
    private let memory = NSCache<NSString, UIImage>()
    private var urls: [String: (URL, Date)] = [:]
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("postcards", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    init() { memory.totalCostLimit = 120 * 1024 * 1024 }

    nonisolated func clearMemory() { Task { await self.reset() } }
    private func reset() { memory.removeAllObjects(); urls = [:] }

    private func file(_ path: String) -> URL {
        let hash = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(hash + ".jpg")
    }

    func cached(_ path: String) -> UIImage? {
        if let m = memory.object(forKey: path as NSString) { return m }
        if let data = try? Data(contentsOf: file(path)), let img = UIImage(data: data) {
            memory.setObject(img, forKey: path as NSString, cost: data.count)
            return img
        }
        return nil
    }

    func image(path: String, store: SocialStore) async -> UIImage? {
        if path.hasPrefix("local:") {
            return await PhotoLoader.shared.image(id: String(path.dropFirst(6)), size: CGSize(width: 1200, height: 1200))
        }
        if let c = cached(path) { return c }
        if let t = inflight[path] { return await t.value }
        let task = Task<UIImage?, Never> { [weak self] in
            guard let self else { return nil }
            guard let url = await self.url(for: path, store: store) else { return nil }
            guard let (data, resp) = try? await URLSession.shared.data(from: url),
                  (resp as? HTTPURLResponse)?.statusCode == 200, let img = UIImage(data: data) else { return nil }
            await self.save(img, data: data, path: path)
            return img
        }
        inflight[path] = task
        let img = await task.value
        inflight[path] = nil
        return img
    }

    private func save(_ img: UIImage, data: Data, path: String) {
        memory.setObject(img, forKey: path as NSString, cost: data.count)
        try? data.write(to: file(path), options: .atomic)
    }

    private func url(for path: String, store: SocialStore) async -> URL? {
        if let (u, at) = urls[path], at.timeIntervalSinceNow > -3000 { return u }
        let fresh = await store.urls(for: [path])
        for (p, u) in fresh { urls[p] = (u, Date()) }
        return fresh[path]
    }

    func prefetch(paths: [String], store: SocialStore) async {
        let missing = paths.filter { !$0.hasPrefix("local:") && cached($0) == nil }
        guard !missing.isEmpty else { return }
        let fresh = await store.urls(for: missing)
        for (p, u) in fresh { urls[p] = (u, Date()) }
        await withTaskGroup(of: Void.self) { group in
            for p in missing.prefix(24) { group.addTask { _ = await self.image(path: p, store: store) } }
        }
    }
}

/// A friend's photo (or your own) from the server, faded in when it arrives.
struct RemotePhoto: View {
    let path: String?
    var contentMode: ContentMode = .fill
    @Environment(SocialStore.self) private var social
    @State private var image: UIImage?
    var body: some View {
        Color.pcRaised
            .overlay {
                if let image {
                    Image(uiImage: image).resizable().aspectRatio(contentMode: contentMode).transition(.opacity)
                } else if path != nil {
                    Color.pcRaised.shimmer()
                }
            }
            .clipped()
            .contentShape(Rectangle())
            .task(id: path) {
                guard let path else { return }
                if let c = await ImageStore.shared.cached(path) { image = c; return }
                let img = await ImageStore.shared.image(path: path, store: social)
                withAnimation(.easeOut(duration: 0.2)) { image = img }
            }
    }
}
