import Foundation

/// Which part of a person's history the person screen lists. The raw values are the filter's keys.
enum PersonGiftFilter: String, CaseIterable {
    case all, received, given
}

/// A person's gift history: every gift they gave or received, newest first, split by direction
/// as seen by that person.
struct PersonGiftHistory {
    let personID: String
    /// Every gift the person gave or received, newest first.
    let all: [Gift]
    /// The gifts the person received, newest first.
    let received: [Gift]
    /// The gifts the person gave, newest first. A gift with the person on both sides counts as given.
    let given: [Gift]

    /// Picks the person's gifts out of `gifts`, which may hold anyone's.
    init(personID: String, gifts: [Gift]) {
        self.personID = personID
        all =
            gifts
            .filter { $0.giverID == personID || $0.recipientID == personID }
            .sorted(by: Gift.newestFirst)
        func direction(_ gift: Gift) -> GiftDirection? {
            GiftDirectionResolver.resolve(giverID: gift.giverID, recipientID: gift.recipientID, relativeTo: personID)
        }
        received = all.filter { direction($0) == .received }
        given = all.filter { direction($0) == .given }
    }

    /// The gifts the filter shows, newest first.
    func gifts(for filter: PersonGiftFilter) -> [Gift] {
        switch filter {
        case .all: all
        case .received: received
        case .given: given
        }
    }
}

/// The warnings shown before a person and all their gifts are deleted.
enum PersonDeletionText {
    /// Names the person and how many gifts go with them.
    static func message(name: String, giftsCount: Int) -> String {
        let fmt = NSLocalizedString(
            "This permanently deletes %1$@ and all %2$lld of their gifts. This cannot be undone.",
            comment: "")
        return String(format: fmt, name, giftsCount)
    }

    /// The confirm button's title, with the number of gifts deleted along with the person.
    static func actionLabel(giftsCount: Int) -> String {
        let fmt = NSLocalizedString("Delete person and %lld gifts", comment: "")
        return String(format: fmt, giftsCount)
    }
}
