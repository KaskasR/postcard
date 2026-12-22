import Foundation
import UIKit

/// Everything the app asks of the friends server. Screens never talk to the network directly:
/// they go through `SocialStore`, which goes through one of these. Swapping the server later
/// (or splitting it up at scale) means writing another one of these, not touching screens.
protocol SocialService: Sendable {
    var isDemo: Bool { get }
    func currentUserID() async -> UUID?
    func signInWithApple(idToken: String, nonce: String) async throws
    func sendEmailCode(_ email: String) async throws
    func verifyEmailCode(_ email: String, code: String) async throws
    func signIn(fromLink url: URL) async throws
    func signInForTesting(email: String, password: String) async throws
    func signOut() async

    func myProfile() async throws -> Profile?
    func usernameAvailable(_ username: String) async throws -> Bool
    func saveProfile(_ profile: Profile, isNew: Bool) async throws -> Profile
    func uploadAvatar(_ jpeg: Data) async throws -> String

    func friends() async throws -> [Profile]
    func incomingRequests() async throws -> [FriendRequest]
    func outgoingRequests() async throws -> [Profile]
    func sendFriendRequest(username: String) async throws -> FriendRequestResult
    func respond(to from: UUID, accept: Bool) async throws
    func cancelRequest(to: UUID) async throws
    func removeFriend(_ id: UUID) async throws
    func block(_ id: UUID) async throws
    func unblock(_ id: UUID) async throws
    func blocked() async throws -> [Profile]
    func createInvite() async throws -> String
    func redeemInvite(_ token: String) async throws -> Profile

    func feed(before: Date?, limit: Int) async throws -> [Postcard]
    func postcards(of user: UUID, before: Date?, limit: Int) async throws -> [Postcard]
    func post(_ draft: PostcardDraft, images: [(full: Data, thumb: Data, width: Int, height: Int)]) async throws -> Postcard
    func deletePostcard(_ postcard: Postcard) async throws
    func react(_ postcard: UUID, kind: ReactionKind?) async throws
    func replies(_ postcard: UUID) async throws -> [Reply]
    func reply(_ postcard: UUID, body: String) async throws -> Reply
    func activity(limit: Int) async throws -> [ActivityItem]
    func report(postcard: UUID?, user: UUID?, reason: String) async throws

    func imageURLs(paths: [String]) async throws -> [String: URL]
    func saveStop(_ stop: UUID, saved: Bool) async throws
    func savedStops() async throws -> [PlaceResult]
    func searchPlaces(_ query: String) async throws -> [PlaceResult]
    func deleteAccount() async throws
}

enum FriendRequestResult: String, Decodable, Sendable {
    case sent, accepted, notFound = "not_found", isSelf = "self", already, blocked
    var message: String {
        switch self {
        case .sent: return "Request sent"
        case .accepted: return "You're now friends"
        case .notFound: return "No one has that username"
        case .isSelf: return "That's you"
        case .already: return "Already friends or requested"
        case .blocked: return "You can't add this person"
        }
    }
}

// MARK: - Supabase

struct SupabaseService: SocialService {
    let client: SupabaseClient
    var isDemo: Bool { false }
    static let bucket = "postcards"

    init?() {
        guard let url = ServerConfig.url, let key = ServerConfig.anonKey else { return nil }
        client = SupabaseClient(url: url, anonKey: key)
    }

    func currentUserID() async -> UUID? { await client.userID }
    func signInWithApple(idToken: String, nonce: String) async throws { _ = try await client.signInWithApple(idToken: idToken, nonce: nonce) }
    func sendEmailCode(_ email: String) async throws { try await client.sendEmailCode(to: email) }
    func verifyEmailCode(_ email: String, code: String) async throws { _ = try await client.verifyEmailCode(email: email, code: code) }
    func signInForTesting(email: String, password: String) async throws { _ = try await client.signInWithPassword(email: email, password: password) }
    func signIn(fromLink url: URL) async throws { _ = try await client.signIn(fromLink: url) }
    func signOut() async { await client.signOut() }

    private func uid() async throws -> UUID {
        guard let id = await client.userID else { throw ServerError.signedOut }
        return id
    }

    func myProfile() async throws -> Profile? {
        let id = try await uid()
        let rows: [Profile] = try await client.select("profiles?id=eq.\(id.uuidString.lowercased())&select=*")
        return rows.first
    }

    func usernameAvailable(_ username: String) async throws -> Bool {
        try await client.rpc("username_available", ["p_username": username], as: Bool.self)
    }

    private struct ProfileBody: Encodable {
        let username: String, display_name: String, bio: String, home_base: String, home_code: String
        let next_stop: String, passport_color: String, avatar_path: String?, favourites: [FavouritePlace]
        init(_ p: Profile) {
            username = p.username.lowercased(); display_name = p.displayName; bio = p.bio; home_base = p.homeBase
            home_code = p.homeCode; next_stop = p.nextStop; passport_color = p.passportColor; avatar_path = p.avatarPath
            favourites = p.favourites
        }
    }

    func saveProfile(_ profile: Profile, isNew: Bool) async throws -> Profile {
        let id = try await uid()
        if isNew {
            let rows: [Profile] = try await client.insert("profiles", ProfileBody(profile))
            guard let p = rows.first else { throw ServerError(status: 0, message: "Couldn't create your profile") }
            return p
        }
        try await client.update("profiles?id=eq.\(id.uuidString.lowercased())", ProfileBody(profile))
        return try await myProfile() ?? profile
    }

    func uploadAvatar(_ jpeg: Data) async throws -> String {
        let id = try await uid()
        let path = "\(id.uuidString.lowercased())/avatar-\(UUID().uuidString.lowercased()).jpg"
        try await client.upload(bucket: Self.bucket, path: path, data: jpeg)
        return path
    }

    func friends() async throws -> [Profile] { try await client.rpc("my_friends", [String: String](), as: [Profile].self) }
    func incomingRequests() async throws -> [FriendRequest] {
        struct Row: Decodable { let profile: Profile; let created_at: Date }
        let rows = try await client.rpc("incoming_requests", [String: String](), as: [Row].self)
        return rows.map { FriendRequest(from: $0.profile, createdAt: $0.created_at) }
    }
    func outgoingRequests() async throws -> [Profile] { try await client.rpc("outgoing_requests", [String: String](), as: [Profile].self) }
    func sendFriendRequest(username: String) async throws -> FriendRequestResult {
        try await client.rpc("send_friend_request", ["p_username": username.lowercased()], as: FriendRequestResult.self)
    }
    func respond(to from: UUID, accept: Bool) async throws {
        struct B: Encodable { let p_from: UUID; let p_accept: Bool }
        try await client.rpcVoid("respond_friend_request", B(p_from: from, p_accept: accept))
    }
    func cancelRequest(to: UUID) async throws { try await client.rpcVoid("remove_friend", ["p_other": to]) }
    func removeFriend(_ id: UUID) async throws { try await client.rpcVoid("remove_friend", ["p_other": id]) }
    func block(_ id: UUID) async throws { try await client.rpcVoid("block_user", ["p_other": id]) }
    func unblock(_ id: UUID) async throws { try await client.rpcVoid("unblock_user", ["p_other": id]) }
    func blocked() async throws -> [Profile] { try await client.rpc("my_blocked", [String: String](), as: [Profile].self) }
    func createInvite() async throws -> String { try await client.rpc("create_invite", [String: String](), as: String.self) }
    func redeemInvite(_ token: String) async throws -> Profile { try await client.rpc("redeem_invite", ["p_token": token], as: Profile.self) }

    private struct PageBody: Encodable { let p_before: Date?; let p_limit: Int }
    func feed(before: Date?, limit: Int) async throws -> [Postcard] {
        try await client.rpc("feed", PageBody(p_before: before, p_limit: limit), as: [Postcard].self)
    }
    func postcards(of user: UUID, before: Date?, limit: Int) async throws -> [Postcard] {
        struct B: Encodable { let p_user: UUID; let p_before: Date?; let p_limit: Int }
        return try await client.rpc("user_postcards", B(p_user: user, p_before: before, p_limit: limit), as: [Postcard].self)
    }

    func post(_ draft: PostcardDraft, images: [(full: Data, thumb: Data, width: Int, height: Int)]) async throws -> Postcard {
        let me = try await uid().uuidString.lowercased()
        let postID = UUID()
        let pid = postID.uuidString.lowercased()
        var photos: [PhotoBody] = []
        var uploaded: [String] = []
        do {
            for (i, img) in images.enumerated() {
                let photoID = UUID().uuidString.lowercased()
                let path = "\(me)/\(pid)/\(photoID).jpg", thumb = "\(me)/\(pid)/\(photoID)-t.jpg"
                try await client.upload(bucket: Self.bucket, path: path, data: img.full); uploaded.append(path)
                try await client.upload(bucket: Self.bucket, path: thumb, data: img.thumb); uploaded.append(thumb)
                let d = draft.photos[i]
                let blur = draft.neighbourhoodOnly
                photos.append(PhotoBody(id: photoID, path: path, thumb_path: thumb,
                                        lat: d.lat.map { blur ? Blur.neighbourhood($0) : $0 },
                                        lng: d.lng.map { blur ? Blur.neighbourhood($0) : $0 },
                                        precise: !blur, taken_at: d.date, caption: d.caption,
                                        width: img.width, height: img.height, position: i))
            }
            let start = draft.photos.map(\.date).min() ?? Date(), end = draft.photos.map(\.date).max() ?? Date()
            struct B: Encodable {
                let p_id: String, p_kind: String, p_title: String, p_caption: String, p_place: String
                let p_start: Date, p_end: Date, p_photos: [PhotoBody]
            }
            let card = try await client.rpc("create_postcard", B(p_id: pid, p_kind: draft.kind.rawValue, p_title: draft.title,
                                                              p_caption: draft.caption, p_place: draft.place,
                                                              p_start: start, p_end: end, p_photos: photos), as: Postcard.self)
            guard !draft.stops.isEmpty else { return card }
            struct StopBody: Encodable {
                let position: Int, name: String, category: String, city: String, lat: Double, lng: Double
                let rating: String?, tip: String, visited_at: Date, photo_id: String?
            }
            struct SB: Encodable { let p_postcard: String; let p_stops: [StopBody] }
            let body = draft.stops.prefix(100).enumerated().map { i, st in
                StopBody(position: i, name: String(st.name.prefix(80)), category: st.category.rawValue, city: String(st.city.prefix(60)),
                         lat: st.lat, lng: st.lng, rating: st.rating?.rawValue, tip: String(st.tip.prefix(200)), visited_at: st.visitedAt,
                         photo_id: st.photoIndex.flatMap { photos.indices.contains($0) ? photos[$0].id : nil })
            }
            do {
                return try await client.rpc("set_stops", SB(p_postcard: pid, p_stops: body), as: Postcard.self)
            } catch {
                // The postcard went up but its places didn't: take it down so nothing is half-posted.
                if let paths = try? await client.rpc("delete_postcard", ["p_id": pid], as: [String].self) {
                    try? await client.removeObjects(bucket: Self.bucket, paths: paths)
                }
                uploaded = []
                throw error
            }
        } catch {
            // Never leave half a postcard behind.
            try? await client.removeObjects(bucket: Self.bucket, paths: uploaded)
            throw error
        }
    }

    private struct PhotoBody: Encodable {
        let id: String, path: String, thumb_path: String
        let lat: Double?, lng: Double?
        let precise: Bool, taken_at: Date, caption: String, width: Int, height: Int, position: Int
    }

    func deletePostcard(_ postcard: Postcard) async throws {
        let paths = try await client.rpc("delete_postcard", ["p_id": postcard.id], as: [String].self)
        try? await client.removeObjects(bucket: Self.bucket, paths: paths)
    }

    func react(_ postcard: UUID, kind: ReactionKind?) async throws {
        struct B: Encodable { let p_postcard: UUID; let p_kind: String? }
        try await client.rpcVoid("set_reaction", B(p_postcard: postcard, p_kind: kind?.rawValue))
    }

    func replies(_ postcard: UUID) async throws -> [Reply] {
        try await client.select("replies?postcard_id=eq.\(postcard.uuidString.lowercased())&select=*&order=created_at.asc&limit=200")
    }

    func reply(_ postcard: UUID, body: String) async throws -> Reply {
        struct B: Encodable { let postcard_id: UUID; let body: String }
        let rows: [Reply] = try await client.insert("replies", B(postcard_id: postcard, body: body))
        guard let r = rows.first else { throw ServerError(status: 0, message: "Couldn't send") }
        return r
    }

    func activity(limit: Int) async throws -> [ActivityItem] {
        struct Row: Decodable {
            let id: String, kind: String, detail: String?, actor: Profile, postcard_id: UUID?, postcard_title: String?, created_at: Date
        }
        let rows = try await client.rpc("activity", ["p_limit": limit], as: [Row].self)
        return rows.compactMap { r in
            let kind: ActivityItem.Kind
            switch r.kind {
            case "reaction": guard let k = r.detail.flatMap(ReactionKind.init(rawValue:)) else { return nil }; kind = .reaction(k)
            case "reply": kind = .reply(r.detail ?? "")
            case "friend": kind = .friendAccepted
            default: return nil
            }
            return ActivityItem(id: r.id, kind: kind, actor: r.actor, postcardID: r.postcard_id, postcardTitle: r.postcard_title, date: r.created_at)
        }
    }

    func report(postcard: UUID?, user: UUID?, reason: String) async throws {
        struct B: Encodable { let postcard_id: UUID?; let reported_user: UUID?; let reason: String }
        try await client.rpcVoid("report_content", ["p_postcard": postcard?.uuidString.lowercased() ?? "", "p_user": user?.uuidString.lowercased() ?? "", "p_reason": reason])
    }

    func imageURLs(paths: [String]) async throws -> [String: URL] {
        try await client.signedURLs(bucket: Self.bucket, paths: paths)
    }

    func saveStop(_ stop: UUID, saved: Bool) async throws {
        struct B: Encodable { let p_stop: UUID; let p_saved: Bool }
        try await client.rpcVoid("save_stop", B(p_stop: stop, p_saved: saved))
    }
    func savedStops() async throws -> [PlaceResult] { try await client.rpc("my_saved_stops", [String: String](), as: [PlaceResult].self) }
    func searchPlaces(_ query: String) async throws -> [PlaceResult] {
        try await client.rpc("search_places", ["p_query": query], as: [PlaceResult].self)
    }

    func deleteAccount() async throws {
        let paths = try await client.rpc("delete_my_account_prepare", [String: String](), as: [String].self)
        // Storage first (the database rows say what to delete), then the account itself.
        for chunk in stride(from: 0, to: paths.count, by: 100) {
            try? await client.removeObjects(bucket: Self.bucket, paths: Array(paths[chunk..<min(chunk + 100, paths.count)]))
        }
        try await client.rpcVoid("delete_my_account", [String: String]())
        await client.forget()
    }
}
