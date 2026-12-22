import Foundation
import SwiftUI
import TripCore

/// One place on a friend's trip guide: the restaurant, sight or hotel, with their rating and tip.
struct GuideStop: Codable, Identifiable, Hashable, Sendable {
    var id: UUID
    var postcardID: UUID
    var authorID: UUID
    var photoID: UUID?
    var position: Int
    var name: String
    var category: StopCategory
    var city: String
    var lat: Double
    var lng: Double
    var rating: StopRating?
    var tip: String
    var visitedAt: Date
    var saved: Bool

    enum CodingKeys: String, CodingKey {
        case id, position, name, category, city, lat, lng, rating, tip, saved
        case postcardID = "postcard_id", authorID = "author_id", photoID = "photo_id", visitedAt = "visited_at"
    }

    init(id: UUID, postcardID: UUID, authorID: UUID, photoID: UUID?, position: Int, name: String, category: StopCategory,
         city: String, lat: Double, lng: Double, rating: StopRating?, tip: String, visitedAt: Date, saved: Bool = false) {
        self.id = id; self.postcardID = postcardID; self.authorID = authorID; self.photoID = photoID; self.position = position
        self.name = name; self.category = category; self.city = city; self.lat = lat; self.lng = lng; self.rating = rating
        self.tip = tip; self.visitedAt = visitedAt; self.saved = saved
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        postcardID = try c.decode(UUID.self, forKey: .postcardID)
        authorID = try c.decode(UUID.self, forKey: .authorID)
        photoID = try c.decodeIfPresent(UUID.self, forKey: .photoID)
        position = try c.decodeIfPresent(Int.self, forKey: .position) ?? 0
        name = try c.decode(String.self, forKey: .name)
        category = (try? c.decode(StopCategory.self, forKey: .category)) ?? .other
        city = try c.decodeIfPresent(String.self, forKey: .city) ?? ""
        lat = try c.decode(Double.self, forKey: .lat)
        lng = try c.decode(Double.self, forKey: .lng)
        rating = try? c.decodeIfPresent(StopRating.self, forKey: .rating)
        tip = try c.decodeIfPresent(String.self, forKey: .tip) ?? ""
        visitedAt = try c.decodeIfPresent(Date.self, forKey: .visitedAt) ?? Date()
        saved = try c.decodeIfPresent(Bool.self, forKey: .saved) ?? false
    }
}

enum StopRating: String, Codable, Sendable, CaseIterable {
    case loved, fine, skip
    var title: String { switch self { case .loved: "Loved it"; case .fine: "Fine"; case .skip: "Skip it" } }
}

/// What kind of place a stop is. Matches the server's list and the review screen's chips.
enum StopCategory: String, Codable, Sendable, CaseIterable, Identifiable {
    case food, cafe, night, shop, sight, stay, nature, transit, other
    var id: String { rawValue }
    init(_ kind: PlaceKind?) { self = kind.flatMap { StopCategory(rawValue: $0.rawValue) } ?? .other }
    var title: String {
        switch self {
        case .food: "Eat"; case .cafe: "Café"; case .night: "Night"; case .shop: "Shop"; case .sight: "See"
        case .stay: "Stay"; case .nature: "Nature"; case .transit: "Transit"; case .other: "Other"
        }
    }
    /// Guide sections: a few big groups read better than nine tiny ones.
    var section: GuideSection {
        switch self {
        case .food, .cafe: .eat
        case .sight, .nature: .see
        case .stay: .stay
        case .shop: .shop
        case .night: .night
        case .transit, .other: .more
        }
    }
    var kind: PlaceKind { PlaceKind(rawValue: rawValue) ?? .other }
    var tint: Color { kind.tint }
    var symbol: String { kind.symbol }
}

enum GuideSection: String, CaseIterable, Identifiable, Sendable {
    case eat = "Eat", see = "See", stay = "Stay", shop = "Shop", night = "Night", more = "More"
    var id: String { rawValue }
}

/// A place found by search or saved for later, with who shared it.
struct PlaceResult: Decodable, Identifiable, Hashable, Sendable {
    var stop: GuideStop
    var author: Profile
    var postcardTitle: String
    var thumbPath: String?
    var id: UUID { stop.id }

    enum CodingKeys: String, CodingKey { case author, postcard_title, thumb_path }
    init(stop: GuideStop, author: Profile, postcardTitle: String, thumbPath: String?) {
        self.stop = stop; self.author = author; self.postcardTitle = postcardTitle; self.thumbPath = thumbPath
    }
    init(from decoder: Decoder) throws {
        stop = try GuideStop(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        author = try c.decode(Profile.self, forKey: .author)
        postcardTitle = try c.decodeIfPresent(String.self, forKey: .postcard_title) ?? ""
        thumbPath = try c.decodeIfPresent(String.self, forKey: .thumb_path)
    }
}

/// A place to attach to a trip postcard when posting it as a guide.
struct StopDraft: Sendable, Hashable {
    var photoIndex: Int?     // which of the draft's photos shows it
    var name: String
    var category: StopCategory
    var city: String
    var lat: Double
    var lng: Double
    var rating: StopRating?
    var tip: String
    var visitedAt: Date
}

extension Postcard {
    /// A trip postcard with places on it reads as a guide.
    var isGuide: Bool { !stops.isEmpty }
    func photo(for stop: GuideStop) -> PostcardPhoto? {
        stop.photoID.flatMap { id in photos.first { $0.id == id } }
    }
}
