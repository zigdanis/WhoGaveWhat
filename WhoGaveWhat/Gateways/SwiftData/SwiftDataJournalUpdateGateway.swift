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
            try storePeople(update.people)
            for gift in update.gifts { try context.store(gift) }
            for id in update.deletedGiftIDs {
                if let gift = try context.gift(id: id) { context.delete(gift) }
            }
            // A gift that moved to someone else must have left the deleted person's gifts by now.
            context.processPendingChanges()
            for id in update.deletedPersonIDs {
                if let person = try context.person(id: id) { context.deleteWithGifts(person) }
            }
            try save(context)
        }
    }

    private func storePeople(_ people: [Person]) throws {
        var last = FetchDescriptor<StoredPerson>(sortBy: [SortDescriptor(\StoredPerson.sortIndex, order: .reverse)])
        last.fetchLimit = 1
        var nextSortIndex = (try context.fetch(last).first?.sortIndex ?? -1) + 1
        for person in people {
            let colorHex = Int64(Int(bitPattern: person.colorHex))
            if let stored = try context.person(id: person.id) {
                stored.name = person.name
                stored.colorHex = colorHex
            } else {
                context.insert(StoredPerson(id: person.id, name: person.name, colorHex: colorHex, sortIndex: nextSortIndex))
                nextSortIndex += 1
            }
        }
    }
}
