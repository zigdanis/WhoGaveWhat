import Foundation

struct SaveGiftInput: Equatable {
    var editingGiftID: String?
    var name: String
    /// In an edit that keeps the stored icon (`GiftIcon.keepsStored`), the gift may have received a newer one
    /// while the sheet was open. `AppComposition.saveGift` brings it in with `keepingStoredIcon(of:)` after
    /// reloading the records; this use case writes the input as given and does not read the store.
    var icon: GiftIcon
    var value: Int?
    var valueTouched: Bool
    var estimatedValue: Int?
    /// The currency `estimatedValue` was asked for; nil means `currency`.
    var estimatedCurrency: SupportedCurrency?
    /// The currency of the gift's value: the default currency for a new gift unless the user picked another.
    var currency: SupportedCurrency
    var fromID: String?
    var toID: String?
    var paidByYou: Bool
    var occasion: String?
    var date: Date
    var createdAt: Date?

    var canSave: Bool {
        !name.trimmingCharacters(in: .whitespaces).isEmpty
            && fromID != nil
            && toID != nil
            && fromID != toID
    }
}

extension SaveGiftInput {
    /// The input with the icon the edited gift has in `gifts` when it keeps its stored icon
    /// (`GiftIcon.keepingStored(from:)`). That may be a **Late icon** that arrived after the sheet read the
    /// gift. Any other input comes back unchanged.
    func keepingStoredIcon(of gifts: [Gift]) -> SaveGiftInput {
        guard let id = editingGiftID, let stored = gifts.first(where: { $0.id == id }) else { return self }
        var input = self
        input.icon = icon.keepingStored(from: stored)
        return input
    }

    var price: GiftPrice {
        GiftPrice(
            value: value, valueTouched: valueTouched, estimatedValue: estimatedValue,
            estimatedCurrency: estimatedCurrency, currency: currency)
    }
}

@MainActor
struct SaveGiftUseCase {
    let giftGateway: GiftGateway
    let suggestGift: SuggestGiftUseCase
    /// The clock behind `createdAt` of new gifts and `lastSavedAt` of every save.
    var now: () -> Date = { Date() }

    @discardableResult
    func execute(_ input: SaveGiftInput) throws -> Gift? {
        guard input.canSave, let fromID = input.fromID, let toID = input.toID else {
            return nil
        }

        let savedAt = now()
        let price = input.price
        let gift = Gift(
            id: input.editingGiftID ?? "g\(UUID().uuidString)",
            emoji: input.icon.shown(fallback: suggestGift.instantSuggestion(for: input.name).emoji),
            name: input.name.trimmingCharacters(in: .whitespaces),
            giverID: fromID,
            recipientID: toID,
            paidByYou: input.paidByYou,
            occasion: input.occasion ?? OccasionCatalog.fallback,
            date: input.date,
            value: Double(price.savedValue),
            currency: price.savedCurrency,
            createdAt: input.createdAt ?? savedAt,
            emojiPickedByUser: input.icon.isPicked,
            lastSavedAt: savedAt
        )
        try giftGateway.save(gift)
        return gift
    }
}
