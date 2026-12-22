import Foundation
import Photos

/// Sample friends for the "-demo" build and screenshots: a believable feed made from photos
/// already on this phone. Never used when signed in to the real server.
actor DemoSocialService: SocialService {
    static let shared = DemoSocialService()
    nonisolated var isDemo: Bool { true }

    private let meID = UUID(uuidString: "00000000-0000-0000-0000-0000000000aa")!
    private var me: Profile?
    private var friendList: [Profile] = []
    private var cards: [Postcard] = []
    private var mine: [Postcard] = []
    private var repliesBy: [UUID: [Reply]] = [:]
    private var savedIDs: Set<UUID> = []
    private var built = false

    private func build() {
        guard !built else { return }
        built = true
        me = Profile(id: meID, username: "you", displayName: "You", bio: "Collecting stamps.", homeBase: "Toronto",
                     homeCode: "YYZ", nextStop: "Lisbon", passportColor: PassportColor.plum.rawValue,
                     favourites: [FavouritePlace(name: "Lisbon", country: "Portugal", countryCode: "PT", lat: 38.72, lng: -9.14),
                                  FavouritePlace(name: "Kyoto", country: "Japan", countryCode: "JP", lat: 35.01, lng: 135.77)],
                     createdAt: Date().addingTimeInterval(-86400 * 40))
        let people: [(String, String, String, String, PassportColor)] = [
            ("maya.r", "Maya Rossi", "Lisbon", "LIS", .oxblood), ("sam_k", "Sam Kim", "Vancouver", "YVR", .navy),
            ("noor", "Noor Haddad", "Montréal", "YUL", .forest), ("leo.t", "Leo Tran", "New York", "JFK", .teal)]
        friendList = people.enumerated().map { i, p in
            Profile(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(i + 1)")!, username: p.0, displayName: p.1,
                    bio: ["Always somewhere sunny.", "Mountains > beaches.", "Eats first, sightsees later.", "Film camera nerd."][i],
                    homeBase: p.2, homeCode: p.3, passportColor: p.4.rawValue, createdAt: Date().addingTimeInterval(-86400 * Double(30 + i)))
        }
        // Real photos from this phone, grouped into a few postcards per friend.
        let opts = PHFetchOptions()
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        opts.predicate = NSPredicate(format: "mediaType == %d", PHAssetMediaType.image.rawValue)
        opts.fetchLimit = 400
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(with: opts).enumerateObjects { a, _, _ in if a.location != nil { assets.append(a) } }
        let titles: [(PostcardKind, String, String)] = [
            (.trip, "Lisbon", "Tiles, trams and too many pastéis."), (.week, "This week", "Back to routine, but make it golden hour."),
            (.today, "Saturday", "Market run turned into a whole day."), (.trip, "Japan", "Two weeks, four cities, zero regrets."),
            (.week, "This week", "Studying, coffee, repeat."), (.today, "Today", "First snow!")]
        var idx = 0
        for (i, (kind, title, caption)) in titles.enumerated() {
            let author = friendList[i % friendList.count]
            let n = kind == .trip ? 6 : 4
            guard idx + n <= assets.count else { break }
            let chunk = assets[idx..<(idx + n)]
            idx += n
            let created = Date().addingTimeInterval(-Double(i) * 60 * 60 * 9 - 1800)
            let photos = chunk.enumerated().map { j, a in
                PostcardPhoto(id: UUID(), path: "local:" + a.localIdentifier, thumbPath: "local:" + a.localIdentifier,
                              lat: a.location?.coordinate.latitude, lng: a.location?.coordinate.longitude, precise: true,
                              takenAt: a.creationDate ?? created, caption: j == 0 ? "" : "", width: a.pixelWidth, height: a.pixelHeight, position: j)
            }
            let dates = photos.map(\.takenAt)
            let cardID = UUID()
            // Sample guides sit in the real cities (the phone's sample photos stand in for the pictures).
            let stops: [GuideStop] = kind != .trip ? [] : photos.enumerated().map { j, ph in
                let spots = title == "Japan" ? Self.japan : Self.lisbon
                let sp = spots[j % spots.count]
                return GuideStop(id: UUID(), postcardID: cardID, authorID: author.id, photoID: ph.id, position: j, name: sp.0,
                                 category: sp.1, city: sp.3, lat: sp.5, lng: sp.6, rating: sp.2, tip: sp.4, visitedAt: ph.takenAt)
            }
            cards.append(Postcard(id: cardID, authorID: author.id, kind: kind, title: title, caption: caption, place: title == "This week" || title == "Today" || title == "Saturday" ? author.homeBase : title,
                                  createdAt: created, startDate: dates.min() ?? created, endDate: dates.max() ?? created, photos: photos,
                                  reactions: i % 2 == 0 ? [ReactionCount(kind: .wish, count: 2), ReactionCount(kind: .been, count: 1)] : [ReactionCount(kind: .safe, count: 1)],
                                  myReaction: nil, replyCount: i == 0 ? 1 : 0, stops: stops))
        }
        if let first = cards.first {
            repliesBy[first.id] = [Reply(id: UUID(), postcardID: first.id, authorID: friendList[1].id, body: "Ok I need the name of that café", createdAt: Date().addingTimeInterval(-3000))]
        }
    }

    // Believable guide places for the sample trips (the pins sit where the phone's photos were taken).
    static let lisbon: [(String, StopCategory, StopRating?, String, String, Double, Double)] = [
        ("Memmo Alfama", .stay, .fine, "Lisbon", "Rooftop pool, tiny rooms.", 38.7117, -9.1310),
        ("Time Out Market", .food, .loved, "Lisbon", "Go before noon, it gets packed.", 38.7072, -9.1460),
        ("Pink Street", .night, .skip, "Lisbon", "Fun once, very loud.", 38.7070, -9.1443),
        ("Miradouro da Graça", .sight, .loved, "Lisbon", "Sunset. Bring a bottle of wine.", 38.7163, -9.1310),
        ("LX Factory", .shop, .fine, "Lisbon", "", 38.7034, -9.1782),
        ("Pastéis de Belém", .cafe, .loved, "Lisbon", "Eat them warm with cinnamon.", 38.6975, -9.2032)]
    static let japan: [(String, StopCategory, StopRating?, String, String, Double, Double)] = [
        ("Fushimi Inari", .sight, .loved, "Kyoto", "Go at 7am, it's empty.", 34.9671, 135.7727),
        ("Nishiki Market", .food, .loved, "Kyoto", "Get the tamagoyaki.", 35.0050, 135.7649),
        ("Hoshinoya Tokyo", .stay, .loved, "Tokyo", "", 35.6872, 139.7639),
        ("Beams Harajuku", .shop, nil, "Tokyo", "", 35.6702, 139.7052),
        ("Ichiran Shibuya", .food, .fine, "Tokyo", "Solo booths, worth it once.", 35.6605, 139.7010),
        ("Golden Gai", .night, .loved, "Tokyo", "Tiny bars, cash only.", 35.6940, 139.7046)]

    private func withSaved(_ c: Postcard) -> Postcard {
        var c = c
        for i in c.stops.indices { c.stops[i].saved = savedIDs.contains(c.stops[i].id) }
        return c
    }

    private func results(_ match: (GuideStop, Postcard) -> Bool) -> [PlaceResult] {
        (cards + mine).flatMap { c in
            c.stops.filter { match($0, c) }.compactMap { st -> PlaceResult? in
                guard let author = (friendList + [me].compactMap { $0 }).first(where: { $0.id == c.authorID }) else { return nil }
                var st = st; st.saved = savedIDs.contains(st.id)
                return PlaceResult(stop: st, author: author, postcardTitle: c.title, thumbPath: c.photo(for: st)?.thumbPath)
            }
        }
    }

    func saveStop(_ stop: UUID, saved: Bool) async throws { if saved { savedIDs.insert(stop) } else { savedIDs.remove(stop) } }
    func savedStops() async throws -> [PlaceResult] { build(); return results { st, _ in savedIDs.contains(st.id) } }
    func searchPlaces(_ query: String) async throws -> [PlaceResult] {
        build()
        let q = query.trimmingCharacters(in: .whitespaces)
        guard q.count >= 2 else { return [] }
        return results { st, c in
            [st.name, st.city, c.place, c.title].contains { $0.localizedCaseInsensitiveContains(q) }
        }.sorted { ($0.stop.rating == .loved ? 0 : 1) < ($1.stop.rating == .loved ? 0 : 1) }
    }

    func currentUserID() async -> UUID? { meID }
    func signInWithApple(idToken: String, nonce: String) async throws {}
    func sendEmailCode(_ email: String) async throws {}
    func verifyEmailCode(_ email: String, code: String) async throws {}
    func signInForTesting(email: String, password: String) async throws {}
    func signIn(fromLink url: URL) async throws {}
    func signOut() async {}
    func myProfile() async throws -> Profile? { build(); return me }
    func usernameAvailable(_ username: String) async throws -> Bool { !["maya.r", "sam_k", "admin"].contains(username) }
    func saveProfile(_ profile: Profile, isNew: Bool) async throws -> Profile { me = profile; return profile }
    func uploadAvatar(_ jpeg: Data) async throws -> String { "local:" }
    func friends() async throws -> [Profile] { build(); return friendList }
    func incomingRequests() async throws -> [FriendRequest] {
        [FriendRequest(from: Profile(id: UUID(uuidString: "00000000-0000-0000-0000-000000000009")!, username: "ari.w", displayName: "Ari Wong",
                                     homeBase: "Seoul", homeCode: "ICN", passportColor: PassportColor.midnight.rawValue), createdAt: Date().addingTimeInterval(-7200))]
    }
    func outgoingRequests() async throws -> [Profile] { [] }
    func sendFriendRequest(username: String) async throws -> FriendRequestResult { username == "nobody" ? .notFound : .sent }
    func respond(to from: UUID, accept: Bool) async throws {}
    func cancelRequest(to: UUID) async throws {}
    func removeFriend(_ id: UUID) async throws { friendList.removeAll { $0.id == id }; cards.removeAll { $0.authorID == id } }
    func block(_ id: UUID) async throws { try await removeFriend(id) }
    func unblock(_ id: UUID) async throws {}
    func blocked() async throws -> [Profile] { [] }
    func createInvite() async throws -> String { String(repeating: "ab", count: 32) }
    func redeemInvite(_ token: String) async throws -> Profile { build(); return friendList[0] }
    func feed(before: Date?, limit: Int) async throws -> [Postcard] {
        build()
        return cards.filter { before == nil || $0.createdAt < before! }.sorted { $0.createdAt > $1.createdAt }.prefix(limit).map(withSaved)
    }
    func postcards(of user: UUID, before: Date?, limit: Int) async throws -> [Postcard] {
        build()
        return (user == meID ? mine : cards.filter { $0.authorID == user }).map(withSaved)
    }
    func post(_ draft: PostcardDraft, images: [(full: Data, thumb: Data, width: Int, height: Int)]) async throws -> Postcard {
        let photos = draft.photos.enumerated().map { i, d in
            PostcardPhoto(id: UUID(), path: "local:" + d.id, thumbPath: "local:" + d.id,
                          lat: d.lat.map { draft.neighbourhoodOnly ? Blur.neighbourhood($0) : $0 },
                          lng: d.lng.map { draft.neighbourhoodOnly ? Blur.neighbourhood($0) : $0 },
                          precise: !draft.neighbourhoodOnly, takenAt: d.date, caption: d.caption,
                          width: images[i].width, height: images[i].height, position: i)
        }
        let cardID = UUID()
        let stops = draft.stops.enumerated().map { i, st in
            GuideStop(id: UUID(), postcardID: cardID, authorID: meID, photoID: st.photoIndex.flatMap { photos.indices.contains($0) ? photos[$0].id : nil },
                      position: i, name: st.name, category: st.category, city: st.city, lat: st.lat, lng: st.lng,
                      rating: st.rating, tip: st.tip, visitedAt: st.visitedAt)
        }
        let card = Postcard(id: cardID, authorID: meID, kind: draft.kind, title: draft.title, caption: draft.caption, place: draft.place,
                            createdAt: Date(), startDate: draft.photos.map(\.date).min() ?? Date(), endDate: draft.photos.map(\.date).max() ?? Date(),
                            photos: photos, stops: stops)
        mine.insert(card, at: 0)
        return card
    }
    func deletePostcard(_ postcard: Postcard) async throws { mine.removeAll { $0.id == postcard.id } }
    func react(_ postcard: UUID, kind: ReactionKind?) async throws {}
    func replies(_ postcard: UUID) async throws -> [Reply] { repliesBy[postcard] ?? [] }
    func reply(_ postcard: UUID, body: String) async throws -> Reply {
        let r = Reply(id: UUID(), postcardID: postcard, authorID: meID, body: body, createdAt: Date())
        repliesBy[postcard, default: []].append(r)
        return r
    }
    func activity(limit: Int) async throws -> [ActivityItem] {
        build()
        guard friendList.count > 2 else { return [] }
        return [ActivityItem(id: "a1", kind: .reaction(.wish), actor: friendList[0], postcardID: nil, postcardTitle: "Your week", date: Date().addingTimeInterval(-1200)),
                ActivityItem(id: "a2", kind: .reply("Where was the second photo?"), actor: friendList[2], postcardID: nil, postcardTitle: "Your week", date: Date().addingTimeInterval(-5400)),
                ActivityItem(id: "a3", kind: .friendAccepted, actor: friendList[1], postcardID: nil, postcardTitle: nil, date: Date().addingTimeInterval(-86400 * 2))]
    }
    func report(postcard: UUID?, user: UUID?, reason: String) async throws {}
    func imageURLs(paths: [String]) async throws -> [String: URL] { [:] }
    func deleteAccount() async throws {}
}
