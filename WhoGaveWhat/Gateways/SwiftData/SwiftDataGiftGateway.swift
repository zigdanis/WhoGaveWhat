import Foundation
import SwiftData

@MainActor
final class SwiftDataGiftGateway: GiftGateway {
    private let context: ModelContext
    /// The currency a gift saved before per-gift currencies has, until the store has saved it on the gift.
    private let legacyGiftCurrency: SupportedCurrency?

    init(context: ModelContext, legacyGiftCurrency: SupportedCurrency? = nil) {
        self.context = context
        self.legacyGiftCurrency = legacyGiftCurrency
    }

    func loadGifts() throws -> [Gift] {
        let descriptor = FetchDescriptor<StoredGift>(sortBy: [
            SortDescriptor(\StoredGift.date, order: .reverse),
            SortDescriptor(\StoredGift.createdAt, order: .reverse)
        ])
        return try context.fetch(descriptor).map { try Gift($0, legacyCurrency: legacyGiftCurrency) }
    }

    func save(_ gift: Gift) throws {
        try context.store(gift)
        try context.saveOrRollBack()
    }

    func deleteGift(id: String) throws {
        if let gift = try context.gift(id: id) {
            context.delete(gift)
            try context.saveOrRollBack()
        }
    }
}

extension Gift {
    /// `legacyCurrency` applies only to a gift with no stored currency, one saved before gifts had their own.
    init(_ storedGift: StoredGift, legacyCurrency: SupportedCurrency?) throws {
        // Never fall back to the current default currency: that would relabel the amount.
        let currency =
            if let code = storedGift.currencyCode {
                SupportedCurrency(rawValue: code)
            } else {
                legacyCurrency
            }
        guard let currency else {
            throw SwiftDataPersistenceError.missingCurrency(giftID: storedGift.id)
        }
        self.init(
            id: storedGift.id,
            emoji: storedGift.emoji,
            name: storedGift.name,
            giverID: storedGift.giver.id,
            recipientID: storedGift.recipient.id,
            paidByYou: storedGift.paidByYou,
            occasion: storedGift.occasion,
            date: storedGift.date,
            value: storedGift.value,
            currency: currency,
            createdAt: storedGift.createdAt,
            emojiPickedByUser: storedGift.emojiPickedByUser,
            lastSavedAt: storedGift.lastSavedAt
        )
    }
}
