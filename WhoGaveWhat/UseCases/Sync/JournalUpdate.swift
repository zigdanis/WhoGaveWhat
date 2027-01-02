import Foundation

/// The edits of a sync as whole people and gifts, ready to store in one step. It fills in what agents leave to the app:
/// a color for a person, and an icon and the currency of an unknown price for a gift.
@MainActor
struct JournalUpdate {
    /// Added or changed people. Their photos and birthdays are the ones already stored.
    private(set) var people: [Person] = []
    /// Added or changed gifts.
    private(set) var gifts: [Gift] = []
    private(set) var deletedPersonIDs: [String] = []
    private(set) var deletedGiftIDs: [String] = []
    /// Gifts that came without an icon and have only the keyword one for now. After a bulk import the rest keep it,
    /// so the icon service is not flooded.
    private(set) var giftIDsToInferIconFor: Set<String> = []

    static let maximumInferredIcons = 20

    init(
        _ edits: JournalEdits, people storedPeople: [Person], gifts storedGifts: [Gift], defaultCurrency: SupportedCurrency,
        suggestGift: SuggestGiftUseCase
    ) {
        let storedPeople = Dictionary(storedPeople.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let storedGifts = Dictionary(storedGifts.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for change in edits.changes {
            switch change.record {
            case .person(let person):
                let old = storedPeople[change.id]
                people.append(
                    Person(
                        id: change.id, name: person.name,
                        colorHex: person.colorHex.map { UInt(bitPattern: $0) } ?? old?.colorHex ?? PersonRoster.randomColorHex(),
                        imageData: old?.imageData, birthday: old?.birthday))
            case .gift(var record):
                // A new gift without a price shows zero, which should be in the person's own currency.
                if record.value == 0, storedGifts[change.id] == nil { record.currency = defaultCurrency }
                let emoji = record.emoji ?? suggestGift.instantSuggestion(for: record.name).emoji
                guard let gift = record.gift(id: change.id, emoji: emoji, replacing: storedGifts[change.id]) else { continue }
                gifts.append(gift)
                if record.emoji == nil, GiftInferenceName(gift.name).isLongEnough,
                    giftIDsToInferIconFor.count < Self.maximumInferredIcons
                {
                    giftIDsToInferIconFor.insert(change.id)
                }
            case nil:
                switch change.kind {
                case .person: deletedPersonIDs.append(change.id)
                case .gift: deletedGiftIDs.append(change.id)
                }
            }
        }
    }
}
