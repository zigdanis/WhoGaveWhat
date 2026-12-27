import Foundation
import SwiftData

extension ModelContext {
    func person(id: String) throws -> StoredPerson? {
        let requestedID = id
        var descriptor = FetchDescriptor<StoredPerson>(
            predicate: #Predicate { person in
                person.id == requestedID
            })
        descriptor.fetchLimit = 1
        return try fetch(descriptor).first
    }

    /// Saves, or drops the unsaved changes and throws, so a failed save never leaves them for the next one.
    /// Tests pass `save` to simulate a failed save.
    func saveOrRollBack(_ save: (ModelContext) throws -> Void = { try $0.save() }) throws {
        do {
            try save(self)
        } catch {
            rollback()
            throw error
        }
    }
}
