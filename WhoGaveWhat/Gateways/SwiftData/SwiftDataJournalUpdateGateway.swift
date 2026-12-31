import Foundation
import SwiftData

@MainActor
final class SwiftDataJournalUpdateGateway: JournalUpdateGateway {
    private let context: ModelContext
    /// Saves an update; tests replace it to make the save fail.
    private let save: (ModelContext) throws -> Void

    init(context: ModelContext, save: @escaping (ModelContext) throws -> Void = { try $0.save() }) {
        self.context = context
        self.save = save
    }

    func apply(_ update: JournalUpdate) throws {
        try context.saveOrRollBack { context in
            let people = try storePeople(update.people)
            let gifts = Dictionary(
                try context.fetch(FetchDescriptor<StoredGift>()).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            for gift in update.gifts { try context.store(gift, over: gifts[gift.id]) { people[$0] } }
            for id in update.deletedGiftIDs {
                if let gift = gifts[id] { context.delete(gift) }
            }
            // A gift that moved to someone else must have left the deleted person's gifts by now.
            context.processPendingChanges()
            for id in update.deletedPersonIDs {
                if let person = people[id] { context.deleteWithGifts(person) }
            }
            try save(context)
        }
    }

    /// Returns everyone in the store by ID.
    private func storePeople(_ people: [Person]) throws -> [String: StoredPerson] {
        let all = try context.fetch(FetchDescriptor<StoredPerson>())
        var storedByID = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var nextSortIndex = (all.map(\.sortIndex).max() ?? -1) + 1
        for person in people {
            let colorHex = Int64(Int(bitPattern: person.colorHex))
            if let stored = storedByID[person.id] {
                stored.name = person.name
                stored.colorHex = colorHex
            } else {
                let stored = StoredPerson(id: person.id, name: person.name, colorHex: colorHex, sortIndex: nextSortIndex)
                context.insert(stored)
                storedByID[person.id] = stored
                nextSortIndex += 1
            }
        }
        return storedByID
    }
}
