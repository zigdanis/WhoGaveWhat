import Foundation
import SwiftData

extension ModelContext {
    func person(id: String) throws -> StoredPerson? {
        let requestedID = id
        var descriptor = FetchDescriptor<StoredPerson>(
            predicate: #Predicate { person in
                person.id == requestedID
            })
        descriptor.fetchLimit = 1
        return try fetch(descriptor).first
    }

    func gift(id: String) throws -> StoredGift? {
        let requestedID = id
        var descriptor = FetchDescriptor<StoredGift>(
            predicate: #Predicate { gift in
                gift.id == requestedID
            })
        descriptor.fetchLimit = 1
        return try fetch(descriptor).first
    }

    /// Adds the gift or updates the stored one, without saving.
    func store(_ gift: Gift) throws {
        try store(gift, over: try self.gift(id: gift.id)) { try person(id: $0) }
    }

    /// Updates `existing` or adds the gift, without saving. Whoever stores many gifts passes what they fetched once: a
    /// fetch gets slower with every unsaved record.
    func store(_ gift: Gift, over existing: StoredGift?, findPerson: (String) throws -> StoredPerson?) throws {
        guard gift.giverID != gift.recipientID else {
            throw SwiftDataPersistenceError.identicalGiftEndpoints(id: gift.giverID)
        }
        guard let giver = try findPerson(gift.giverID) else {
            throw SwiftDataPersistenceError.missingPerson(endpoint: .giver, id: gift.giverID)
        }
        guard let recipient = try findPerson(gift.recipientID) else {
            throw SwiftDataPersistenceError.missingPerson(endpoint: .recipient, id: gift.recipientID)
        }

        let storedGift: StoredGift
        if let existing {
            storedGift = existing
        } else {
            storedGift = StoredGift(
                id: gift.id,
                emoji: gift.emoji,
                name: gift.name,
                giver: giver,
                recipient: recipient,
                paidByYou: gift.paidByYou,
                occasion: gift.occasion,
                date: gift.date,
                value: gift.value,
                createdAt: gift.createdAt,
                emojiPickedByUser: gift.emojiPickedByUser,
                lastSavedAt: gift.lastSavedAt,
                currencyCode: gift.currency.code
            )
            insert(storedGift)
        }
        storedGift.emoji = gift.emoji
        storedGift.name = gift.name
        storedGift.giver = giver
        storedGift.recipient = recipient
        storedGift.paidByYou = gift.paidByYou
        storedGift.occasion = gift.occasion
        storedGift.date = gift.date
        storedGift.value = gift.value
        storedGift.currencyCode = gift.currency.code
        storedGift.createdAt = gift.createdAt
        storedGift.emojiPickedByUser = gift.emojiPickedByUser
        storedGift.lastSavedAt = gift.lastSavedAt
    }

    /// Deletes the person together with their gifts, without saving.
    func deleteWithGifts(_ person: StoredPerson) {
        // The cascade alone is not enough. iOS 18 SwiftData traps ("an appropriate default value is not configured")
        // when the person still has to be detached from a gift's non-optional giver or recipient, and on every
        // version up to iOS 27 `rollback` traps when a save fails after the cascade took gifts that were never read.
        // So the gifts are deleted first and the context processes those deletions before the person goes.
        // processPendingChanges writes nothing to the store, so the one save that follows still commits or rolls
        // back all of it.
        let gifts = person.giftsGiven + person.giftsReceived
        if !gifts.isEmpty {
            gifts.forEach(delete)
            processPendingChanges()
        }
        delete(person)
    }

    /// Saves, or drops the unsaved changes and throws, so a failed save never leaves them for the next one.
    /// Tests pass `save` to simulate a failed save.
    func saveOrRollBack(_ save: (ModelContext) throws -> Void = { try $0.save() }) throws {
        do {
            try save(self)
        } catch {
            rollback()
            throw error
        }
    }
}
