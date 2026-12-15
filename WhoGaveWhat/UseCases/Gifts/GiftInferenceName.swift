import Foundation

/// The gift name an icon and price inference is for: the name without the whitespace and newlines around it.
/// An answer for this name still belongs to a gift whose name differs only in those.
struct GiftInferenceName: Hashable {
    let text: String

    init(_ giftName: String) {
        text = giftName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The model is asked only about a name of at least two characters.
    var isLongEnough: Bool { text.count >= 2 }

    /// Says whether an icon inferred for this name may still go to the saved gift: the gift has the same
    /// inference name and the user has not picked its icon by hand.
    func iconStillFits(_ gift: Gift) -> Bool {
        !gift.emojiPickedByUser && GiftInferenceName(gift.name) == self
    }
}
