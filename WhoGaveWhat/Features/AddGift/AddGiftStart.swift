import Foundation

/// How the gift sheet starts for a route: the draft it opens with, and the inferred icon an edited gift
/// already has.
struct AddGiftStart: Equatable {
    let draft: AddGiftDraft
    /// The automatically chosen emoji of the gift being edited; nil for a new gift or an emoji the user picked.
    let storedEmoji: String?

    init(
        route: GiftSheetRoute,
        gifts: [Gift],
        people: [Person],
        selfPersonID: String?,
        defaultCurrency: SupportedCurrency
    ) {
        if let giftID = route.editingGiftID, let gift = gifts.first(where: { $0.id == giftID }) {
            draft = Self.draft(editing: gift)
            storedEmoji = gift.emojiPickedByUser ? nil : gift.emoji
            return
        }
        // A new gift starts in the default currency; an edited one keeps its own.
        var draft = AddGiftDraft()
        draft.currency = defaultCurrency
        if let personID = route.prefilledPersonID {
            Self.prefill(&draft, personID: personID, people: people, selfPersonID: selfPersonID)
        }
        self.draft = draft
        storedEmoji = nil
    }

    /// An emoji the user picked stays sticky; an inferred one is re-inferred on rename.
    private static func draft(editing gift: Gift) -> AddGiftDraft {
        AddGiftDraft(
            name: gift.name,
            emoji: gift.emojiPickedByUser ? gift.emoji : nil,
            value: Int(gift.value),
            valueTouched: true,
            currency: gift.currency,
            fromID: gift.giverID,
            toID: gift.recipientID,
            paidByYou: gift.paidByYou,
            occasion: gift.occasion,
            date: gift.date,
            createdAt: gift.createdAt,
            aiEmoji: gift.emojiPickedByUser ? nil : gift.emoji
        )
    }

    /// From a person's screen the person is usually the giver and the viewpoint ("This is me") the recipient;
    /// on the viewpoint's own screen they are the recipient. The swap button turns either around.
    private static func prefill(
        _ draft: inout AddGiftDraft, personID: String, people: [Person], selfPersonID: String?
    ) {
        guard people.contains(where: { $0.id == personID }) else { return }
        guard let selfID = selfPersonID, people.contains(where: { $0.id == selfID }) else {
            draft.fromID = personID
            return
        }
        if selfID == personID {
            draft.toID = personID
        } else {
            draft.fromID = personID
            draft.toID = selfID
        }
    }
}
