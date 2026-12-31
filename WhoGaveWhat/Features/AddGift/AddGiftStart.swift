import Foundation

/// The draft the gift sheet opens with.
enum AddGiftStart {
    /// A new gift starts blank in the default currency.
    static func blank(defaultCurrency: SupportedCurrency) -> AddGiftDraft {
        var draft = AddGiftDraft()
        draft.currency = defaultCurrency
        return draft
    }

    /// An edited gift keeps its own currency and icon (`GiftIcon.init(editing:)`).
    static func editing(_ gift: Gift) -> AddGiftDraft {
        AddGiftDraft(
            name: gift.name,
            icon: GiftIcon(editing: gift),
            // Earlier versions stored `Int.max` as 2^63, which does not fit `Int`; `Int.max` saves as 2^63 again.
            value: Int(exactly: gift.value.rounded(.towardZero)) ?? .max,
            valueTouched: true,
            currency: gift.currency,
            fromID: gift.giverID,
            toID: gift.recipientID,
            paidByYou: gift.paidByYou,
            occasion: gift.occasion,
            date: gift.date,
            createdAt: gift.createdAt
        )
    }

    /// From a person's screen the person is usually the giver and the viewpoint ("This is me") the recipient;
    /// on the viewpoint's own screen they are the recipient. The swap button turns either around. A person
    /// who no longer exists leaves the new gift blank.
    static func prefilled(
        personID: String,
        people: [Person],
        selfPersonID: @autoclosure () -> String?,
        defaultCurrency: SupportedCurrency
    ) -> AddGiftDraft {
        var draft = blank(defaultCurrency: defaultCurrency)
        guard people.contains(where: { $0.id == personID }) else {
            return draft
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
        return draft
    }
}
