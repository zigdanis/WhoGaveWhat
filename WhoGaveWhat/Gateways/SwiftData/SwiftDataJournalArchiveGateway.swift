import Foundation
import SwiftData

@MainActor
final class SwiftDataJournalArchiveGateway: JournalArchiveGateway {
    private let context: ModelContext
    /// The currency a gift saved before per-gift currencies has, until the store has saved it on the gift.
    private let legacyGiftCurrency: SupportedCurrency?
    /// Saves a restore; tests replace it to make the save fail.
    private let save: (ModelContext) throws -> Void

    init(
        context: ModelContext,
        legacyGiftCurrency: SupportedCurrency? = nil,
        save: @escaping (ModelContext) throws -> Void = { try $0.save() }
    ) {
        self.context = context
        self.legacyGiftCurrency = legacyGiftCurrency
        self.save = save
    }

    func loadArchive() throws -> (people: [DataBackup.Person], gifts: [DataBackup.Gift]) {
        let people = try context.fetch(
            FetchDescriptor<StoredPerson>(sortBy: [SortDescriptor(\StoredPerson.sortIndex)]))
        let gifts = try context.fetch(
            FetchDescriptor<StoredGift>(sortBy: [
                SortDescriptor(\StoredGift.createdAt), SortDescriptor(\StoredGift.id)
            ]))
        return (
            people.map { person in
                DataBackup.Person(
                    id: person.id, name: person.name, colorHex: UInt(bitPattern: Int(person.colorHex)),
                    sortIndex: person.sortIndex, photo: person.imageData,
                    birthday: person.birthday.flatMap(Birthday.init(code:)))
            },
            try gifts.map { try Gift($0, legacyCurrency: legacyGiftCurrency) }
        )
    }

    @discardableResult
    func restore(_ backup: DataBackup) throws -> DataRestoreSummary {
        let backup = try backup.validated()
        let storedPeople = try context.fetch(FetchDescriptor<StoredPerson>())
        let storedGiftIDs = Set(try context.fetch(FetchDescriptor<StoredGift>()).map(\.id))
        var summary = DataRestoreSummary()
        summary.restoredIntoEmptyJournal = storedPeople.isEmpty && storedGiftIDs.isEmpty

        var peopleByID = Dictionary(storedPeople.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        // Names identify people in the app (see `PersonRoster`), so a backup person with the name
        // of someone already here is that person, whatever id each install gave them.
        var peopleByName = Dictionary(
            storedPeople.map { (PersonRoster.nameKey($0.name), $0) }, uniquingKeysWith: { first, _ in first })
        var nextSortIndex = (storedPeople.map(\.sortIndex).max() ?? -1) + 1
        var restoredPeople: [String: StoredPerson] = [:]

        // Backup order decides, but places are renumbered from here, so no stored sort index comes from the file.
        for person in backup.people.sorted(by: { $0.sortIndex < $1.sortIndex }) {
            if let existing = peopleByID[person.id] ?? peopleByName[PersonRoster.nameKey(person.name)] {
                restoredPeople[person.id] = existing
                // Someone who came from the agent access server has no photo or birthday until now.
                if existing.imageData == nil, let photo = person.photo {
                    existing.imageData = photo
                    summary.photosAdded += 1
                }
                if existing.birthday == nil, let birthday = person.birthday {
                    existing.birthday = birthday.code
                    summary.birthdaysAdded += 1
                }
                continue
            }
            let sortIndex = nextSortIndex
            nextSortIndex += 1
            let stored = StoredPerson(
                id: person.id, name: person.name, colorHex: Int64(Int(bitPattern: person.colorHex)),
                sortIndex: sortIndex, imageData: person.photo, birthday: person.birthday?.code)
            context.insert(stored)
            peopleByID[person.id] = stored
            peopleByName[PersonRoster.nameKey(person.name)] = stored
            restoredPeople[person.id] = stored
            summary.peopleAdded += 1
        }

        summary.restoredSelfPersonID = backup.selfPersonID.flatMap { restoredPeople[$0]?.id }

        for gift in backup.gifts {
            guard !storedGiftIDs.contains(gift.id) else { continue }
            // Validation guarantees both people; two backup people can match one person here, and a gift
            // from someone to themselves cannot be stored.
            guard let giver = restoredPeople[gift.giverID], let recipient = restoredPeople[gift.recipientID],
                giver.id != recipient.id
            else {
                summary.giftsWithoutPlace += 1
                continue
            }
            context.insert(
                StoredGift(
                    id: gift.id, emoji: gift.emoji, name: gift.name, giver: giver, recipient: recipient,
                    paidByYou: gift.paidByYou, occasion: gift.occasion, date: gift.date, value: gift.value,
                    createdAt: gift.createdAt, emojiPickedByUser: gift.emojiPickedByUser,
                    lastSavedAt: gift.lastSavedAt, currencyCode: gift.currency.code))
            summary.giftsAdded += 1
        }

        guard summary.addedAnything else { return summary }
        try context.saveOrRollBack(save)
        return summary
    }
}
