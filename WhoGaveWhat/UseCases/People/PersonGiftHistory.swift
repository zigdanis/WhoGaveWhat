import Foundation

/// Which part of a person's history the person screen lists. The raw values are the filter's keys.
enum PersonGiftFilter: String, CaseIterable {
    case all, received, given
}

/// A person's gift history: every gift they gave or received, newest first, split by direction
/// as seen by that person.
struct PersonGiftHistory {
    /// Every gift the person gave or received, newest first.
    let all: [Gift]
    /// The gifts the person received, newest first.
    let received: [Gift]
    /// The gifts the person gave, newest first. A gift with the person on both sides counts as given.
    let given: [Gift]

    /// Picks the person's gifts out of `gifts`, which may hold anyone's.
    init(personID: String, gifts: [Gift]) {
        all =
            gifts
            .filter { $0.direction(relativeTo: personID) != nil }
            .sorted(by: Gift.newestFirst)
        received = all.filter { $0.direction(relativeTo: personID) == .received }
        given = all.filter { $0.direction(relativeTo: personID) == .given }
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
        giftsCount == 0
            ? String(localized: "This permanently deletes \(name). This cannot be undone.")
            : String(localized: "This permanently deletes \(name) and all \(giftsCount) of their gifts. This cannot be undone.")
    }

    /// The confirm button's title, with the number of gifts deleted along with the person.
    static func actionLabel(giftsCount: Int) -> String {
        giftsCount == 0
            ? String(localized: "Delete person") : String(localized: "Delete person and \(giftsCount) gifts")
    }
}
