import Foundation

/// How the gift sheet starts: the draft it opens with, and the inferred icon an edited gift already has.
struct AddGiftStart: Equatable {
    let draft: AddGiftDraft
    /// The automatically chosen emoji of the gift being edited; nil for a new gift or an emoji the user picked.
    let storedEmoji: String?

    /// A new gift starts blank in the default currency.
    static func blank(defaultCurrency: SupportedCurrency) -> AddGiftStart {
        var draft = AddGiftDraft()
        draft.currency = defaultCurrency
        return AddGiftStart(draft: draft, storedEmoji: nil)
    }

    /// An edited gift keeps its own currency. An emoji the user picked stays sticky; an inferred one is
    /// re-inferred on rename.
    static func editing(_ gift: Gift) -> AddGiftStart {
        let draft = AddGiftDraft(
            name: gift.name,
            emoji: gift.emojiPickedByUser ? gift.emoji : nil,
            // Earlier versions stored `Int.max` as 2^63, which does not fit `Int`; `Int.max` saves as 2^63 again.
            value: Int(exactly: gift.value.rounded(.towardZero)) ?? .max,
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
        return AddGiftStart(draft: draft, storedEmoji: gift.emojiPickedByUser ? nil : gift.emoji)
    }

    /// From a person's screen the person is usually the giver and the viewpoint ("This is me") the recipient;
    /// on the viewpoint's own screen they are the recipient. The swap button turns either around. A person
    /// who no longer exists leaves the new gift blank.
    static func prefilled(
        personID: String,
        people: [Person],
        selfPersonID: @autoclosure () -> String?,
        defaultCurrency: SupportedCurrency
    ) -> AddGiftStart {
        var draft = blank(defaultCurrency: defaultCurrency).draft
        guard people.contains(where: { $0.id == personID }) else {
            return AddGiftStart(draft: draft, storedEmoji: nil)
        }
        if let selfID = selfPersonID(), people.contains(where: { $0.id == selfID }) {
            if selfID == personID {
                draft.toID = personID
            } else {
                draft.fromID = personID
                draft.toID = selfID
            }
        } else {
            draft.fromID = personID
        }
        return AddGiftStart(draft: draft, storedEmoji: nil)
    }
}
