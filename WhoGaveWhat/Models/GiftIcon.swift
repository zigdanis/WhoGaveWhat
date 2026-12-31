import Foundation

/// A gift's icon as the gift sheet holds it: the emoji the user picked, or else the one inferred from the
/// name. It owns the rules for which of them is shown and saved, and for when an edited gift still has the
/// icon it was stored with.
struct GiftIcon: Equatable {
    /// The emoji the user chose. No answer or rename replaces it.
    private(set) var picked: String?
    /// The emoji the model suggested for the current name, or the stored one an edited gift keeps.
    private(set) var inferred: String?
    /// The inferred emoji the edited gift was opened with; nil for a new gift or a hand-picked emoji.
    private var stored: String?
    /// True while `inferred` is still `stored`: neither a rename nor an answer replaced it.
    private var inheritsStored = false

    /// A new gift: nothing is picked or inferred yet.
    init() {}

    /// An edited gift: an emoji the user picked stays picked, an inferred one is inferred again on rename.
    init(editing gift: Gift) {
        if gift.emojiPickedByUser {
            picked = gift.emoji
        } else {
            inferred = gift.emoji
            stored = gift.emoji
            inheritsStored = true
        }
    }

    var isPicked: Bool { picked != nil }

    /// True while an edited gift leaves its icon to the stored one. Saving then keeps the inferred
    /// icon the stored gift has by then, including a **Late icon** (`keepingStored(from:)`).
    var keepsStored: Bool { !isPicked && inheritsStored }

    /// The emoji the sheet shows and the gift is saved with. `fallback` is the keyword guess for the name.
    func shown(fallback: @autoclosure () -> String) -> String { picked ?? automatic(fallback: fallback()) }

    /// The emoji the gift has without the user's pick.
    func automatic(fallback: @autoclosure () -> String) -> String { inferred ?? fallback() }

    /// Makes `emoji` the user's own. The inferred emoji stays known as the automatic one.
    mutating func pick(_ emoji: String) { picked = emoji }

    /// The name changed, so an emoji inferred for the earlier name is dropped. Without a keyword match for
    /// the new name, the emoji the gift was stored with comes back instead of the generic one.
    mutating func renamed(hasKeywordMatch: Bool) {
        inheritsStored = !hasKeywordMatch && stored != nil
        inferred = inheritsStored ? stored : nil
    }

    /// The model suggested `emoji` for the current name. It counts as a new choice even when it equals the
    /// stored one, and changes nothing once the user picked an emoji.
    mutating func answered(_ emoji: String) {
        guard !isPicked else { return }
        inferred = emoji
        inheritsStored = false
    }

    /// The icon with the emoji `gift` is stored with now, when this one keeps the stored icon and the
    /// stored one is not hand-picked. Any other icon comes back unchanged.
    func keepingStored(from gift: Gift) -> GiftIcon {
        guard keepsStored, !gift.emojiPickedByUser else { return self }
        return GiftIcon(editing: gift)
    }
}
