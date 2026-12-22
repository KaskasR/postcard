import Foundation
import SwiftUI

/// A person on Postcard: their passport page.
struct Profile: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var username: String
    var displayName: String
    var bio: String
    var homeBase: String
    var homeCode: String
    var nextStop: String
    var passportColor: String
    var avatarPath: String?
    var favourites: [FavouritePlace]
    var createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id, username, bio, favourites
        case displayName = "display_name", homeBase = "home_base", homeCode = "home_code", nextStop = "next_stop"
        case passportColor = "passport_color", avatarPath = "avatar_path", createdAt = "created_at"
    }

    init(id: UUID, username: String, displayName: String, bio: String = "", homeBase: String = "", homeCode: String = "",
         nextStop: String = "", passportColor: String = PassportColor.plum.rawValue, avatarPath: String? = nil,
         favourites: [FavouritePlace] = [], createdAt: Date = Date()) {
        self.id = id; self.username = username; self.displayName = displayName; self.bio = bio
        self.homeBase = homeBase; self.homeCode = homeCode; self.nextStop = nextStop; self.passportColor = passportColor
        self.avatarPath = avatarPath; self.favourites = favourites; self.createdAt = createdAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        username = try c.decode(String.self, forKey: .username)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? ""
        bio = try c.decodeIfPresent(String.self, forKey: .bio) ?? ""
        homeBase = try c.decodeIfPresent(String.self, forKey: .homeBase) ?? ""
        homeCode = try c.decodeIfPresent(String.self, forKey: .homeCode) ?? ""
        nextStop = try c.decodeIfPresent(String.self, forKey: .nextStop) ?? ""
        passportColor = try c.decodeIfPresent(String.self, forKey: .passportColor) ?? PassportColor.plum.rawValue
        avatarPath = try c.decodeIfPresent(String.self, forKey: .avatarPath)
        favourites = (try? c.decodeIfPresent([FavouritePlace].self, forKey: .favourites)) ?? []
        createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
    }

    var name: String { displayName.isEmpty ? username : displayName }
    var initials: String {
        let parts = name.split(separator: " ").prefix(2)
        let s = parts.compactMap(\.first).map(String.init).joined()
        return s.isEmpty ? "?" : s.uppercased()
    }
    var color: PassportColor { PassportColor(rawValue: passportColor) ?? .plum }
}

/// One of a person's four favourite places (a stamp on the first passport page).
struct FavouritePlace: Codable, Hashable, Sendable, Identifiable {
    var id: String { "\(name)-\(lat)-\(lng)" }
    var name: String
    var country: String
    var countryCode: String
    var lat: Double
    var lng: Double
}

/// Passport cover colours: deep enough for white type, each tied to the app palette.
enum PassportColor: String, CaseIterable, Identifiable, Sendable {
    case plum, navy, forest, oxblood, midnight, teal
    var id: String { rawValue }
    var color: Color {
        switch self {
        case .plum: return Color(UIColor(hex: 0x4A2A5C))
        case .navy: return Color(UIColor(hex: 0x1F2F5C))
        case .forest: return Color(UIColor(hex: 0x1F4A3A))
        case .oxblood: return Color(UIColor(hex: 0x5C1F2E))
        case .midnight: return Color(UIColor(hex: 0x15151F))
        case .teal: return Color(UIColor(hex: 0x1A4A52))
        }
    }
    /// The friend colour used for their pins and rings: a light accent that reads on the map.
    var accent: Color {
        switch self {
        case .plum: return .pcLilac
        case .navy: return .pcSky
        case .forest: return .pcLime
        case .oxblood: return .pcPink
        case .midnight: return Color(UIColor(hex: 0xF5D28A))
        case .teal: return .pcAqua
        }
    }
    var title: String { rawValue.capitalized }
}

enum PostcardKind: String, Codable, Sendable, CaseIterable {
    case today, week, trip
    var title: String {
        switch self { case .today: return "Today"; case .week: return "Week"; case .trip: return "Trip" }
    }
}

struct PostcardPhoto: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var path: String
    var thumbPath: String
    var lat: Double?
    var lng: Double?
    var precise: Bool
    var takenAt: Date
    var caption: String
    var width: Int
    var height: Int
    var position: Int

    enum CodingKeys: String, CodingKey {
        case id, path, lat, lng, precise, caption, width, height, position
        case thumbPath = "thumb_path", takenAt = "taken_at"
    }

    var coordinate: (lat: Double, lng: Double)? { lat.flatMap { la in lng.map { (la, $0) } } }
}

/// A post: some photos from a day, a week or a trip, with words.
struct Postcard: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var authorID: UUID
    var kind: PostcardKind
    var title: String
    var caption: String
    var place: String
    var createdAt: Date
    var startDate: Date
    var endDate: Date
    var photos: [PostcardPhoto]
    var stops: [GuideStop] = []
    var reactions: [ReactionCount]
    var myReaction: ReactionKind?
    var replyCount: Int

    enum CodingKeys: String, CodingKey {
        case id, kind, title, caption, place, photos, reactions, stops
        case authorID = "author_id", createdAt = "created_at", startDate = "start_date", endDate = "end_date"
        case myReaction = "my_reaction", replyCount = "reply_count"
    }

    init(id: UUID, authorID: UUID, kind: PostcardKind, title: String, caption: String, place: String, createdAt: Date,
         startDate: Date, endDate: Date, photos: [PostcardPhoto], reactions: [ReactionCount] = [], myReaction: ReactionKind? = nil,
         replyCount: Int = 0, stops: [GuideStop] = []) {
        self.stops = stops
        self.id = id; self.authorID = authorID; self.kind = kind; self.title = title; self.caption = caption
        self.place = place; self.createdAt = createdAt; self.startDate = startDate; self.endDate = endDate
        self.photos = photos; self.reactions = reactions; self.myReaction = myReaction; self.replyCount = replyCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        authorID = try c.decode(UUID.self, forKey: .authorID)
        kind = (try? c.decode(PostcardKind.self, forKey: .kind)) ?? .week
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        caption = try c.decodeIfPresent(String.self, forKey: .caption) ?? ""
        place = try c.decodeIfPresent(String.self, forKey: .place) ?? ""
        createdAt = try c.decode(Date.self, forKey: .createdAt)
        startDate = try c.decodeIfPresent(Date.self, forKey: .startDate) ?? createdAt
        endDate = try c.decodeIfPresent(Date.self, forKey: .endDate) ?? createdAt
        photos = (try c.decodeIfPresent([PostcardPhoto].self, forKey: .photos) ?? []).sorted { $0.position < $1.position }
        stops = ((try? c.decodeIfPresent([GuideStop].self, forKey: .stops)) ?? []).sorted { $0.position < $1.position }
        reactions = try c.decodeIfPresent([ReactionCount].self, forKey: .reactions) ?? []
        myReaction = try? c.decodeIfPresent(ReactionKind.self, forKey: .myReaction)
        replyCount = try c.decodeIfPresent(Int.self, forKey: .replyCount) ?? 0
    }

    var totalReactions: Int { reactions.reduce(0) { $0 + $1.count } }
    var cover: PostcardPhoto? { photos.first }
}

/// Reactions are drawn glyphs from the Postmark set, never emoji.
enum ReactionKind: String, Codable, CaseIterable, Sendable, Identifiable {
    case wish, been, worthy, save, safe
    var id: String { rawValue }
    var title: String {
        switch self {
        case .wish: return "Wish I was there"
        case .been: return "Been here"
        case .worthy: return "Postcard-worthy"
        case .save: return "Saved for later"
        case .safe: return "Safe travels"
        }
    }
    var icon: PMIcon.Kind {
        switch self {
        case .wish: return .wish
        case .been: return .beenHere
        case .worthy: return .stamp
        case .save: return .save
        case .safe: return .safe
        }
    }
    var tint: Color {
        switch self {
        case .wish: return .pcPink
        case .been: return .pcLime
        case .worthy: return .pcSky
        case .save: return .pcLilac
        case .safe: return .pcAqua
        }
    }
}

struct ReactionCount: Codable, Hashable, Sendable {
    var kind: ReactionKind
    var count: Int
}

struct Reply: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var postcardID: UUID
    var authorID: UUID
    var body: String
    var createdAt: Date
    enum CodingKeys: String, CodingKey {
        case id, body
        case postcardID = "postcard_id", authorID = "author_id", createdAt = "created_at"
    }
}

struct FriendRequest: Codable, Identifiable, Hashable, Sendable {
    var id: UUID { from.id }
    var from: Profile
    var createdAt: Date
}

/// Something in your Activity: what friends did with your postcards, and requests.
struct ActivityItem: Identifiable, Hashable, Sendable {
    enum Kind: Hashable, Sendable {
        case reaction(ReactionKind)
        case reply(String)
        case friendAccepted
    }
    var id: String
    var kind: Kind
    var actor: Profile
    var postcardID: UUID?
    var postcardTitle: String?
    var date: Date
}

/// A photo picked for a new postcard, read from the library on this phone.
struct DraftPhoto: Identifiable, Hashable, Sendable {
    var id: String          // local photo id
    var date: Date
    var lat: Double?
    var lng: Double?
    var caption: String = ""
}

struct PostcardDraft: Sendable {
    var kind: PostcardKind
    var title: String
    var caption: String
    var place: String
    var photos: [DraftPhoto]
    var neighbourhoodOnly: Bool
    var stops: [StopDraft] = []
}

/// Rounds a location to about a kilometre, for "neighbourhood only" pins.
enum Blur {
    static func neighbourhood(_ v: Double) -> Double { (v * 100).rounded() / 100 }
}
