import Foundation
import SwiftData

@Model
final class StoredPerson {
    @Attribute(.unique) var id: String
    var name: String
    var colorHex: Int64
    var sortIndex: Int
    @Attribute(.externalStorage) var imageData: Data?
    /// `Birthday.code`. Optional, so stores created before this attribute open with a lightweight migration.
    var birthday: String?
    @Relationship(deleteRule: .cascade, inverse: \StoredGift.giver)
    var giftsGiven: [StoredGift] = []
    @Relationship(deleteRule: .cascade, inverse: \StoredGift.recipient)
    var giftsReceived: [StoredGift] = []

    init(id: String, name: String, colorHex: Int64, sortIndex: Int, imageData: Data? = nil, birthday: String? = nil) {
        self.id = id
        self.name = name
        self.colorHex = colorHex
        self.sortIndex = sortIndex
        self.imageData = imageData
        self.birthday = birthday
    }
}

@Model
final class StoredGift {
    @Attribute(.unique) var id: String
    var emoji: String
    var name: String
    var giver: StoredPerson
    var recipient: StoredPerson
    var paidByYou: Bool
    var occasion: String
    var date: Date
    var value: Double
    var createdAt: Date
    // The default lets stores created before this attribute open with a lightweight migration.
    var emojiPickedByUser: Bool = false
    // Optional, so stores created before this attribute open with a lightweight migration.
    var lastSavedAt: Date?
    /// The ISO code of the currency `value` is in. Optional, so stores from 1.2.0 and earlier open
    /// with a lightweight migration; `SwiftDataStore` then gives those gifts the currency they were
    /// shown in, and every gift saved since has one.
    var currencyCode: String?

    init(
        id: String,
        emoji: String,
        name: String,
        giver: StoredPerson,
        recipient: StoredPerson,
        paidByYou: Bool,
        occasion: String,
        date: Date,
        value: Double,
        createdAt: Date,
        emojiPickedByUser: Bool = false,
        lastSavedAt: Date? = nil,
        currencyCode: String?
    ) {
        self.id = id
        self.emoji = emoji
        self.name = name
        self.giver = giver
        self.recipient = recipient
        self.paidByYou = paidByYou
        self.occasion = occasion
        self.date = date
        self.value = value
        self.createdAt = createdAt
        self.emojiPickedByUser = emojiPickedByUser
        self.lastSavedAt = lastSavedAt
        self.currencyCode = currencyCode
    }
}
