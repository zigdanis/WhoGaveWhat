import Foundation
import SwiftData

@MainActor
final class SwiftDataPeopleGateway: PeopleGateway {
    private let context: ModelContext

    init(context: ModelContext) {
        self.context = context
    }

    func loadPeople() throws -> PeopleSnapshot {
        let descriptor = FetchDescriptor<StoredPerson>(sortBy: [
            SortDescriptor(\StoredPerson.sortIndex)
        ])
        return PeopleSnapshot(people: try context.fetch(descriptor).map(Person.init))
    }

    func createPerson(
        id: String,
        name: String,
        colorHex: UInt,
        sortIndex: Int,
        imageData: Data?,
        birthday: Birthday?
    ) throws {
        let person = StoredPerson(
            id: id,
            name: name,
            colorHex: Int64(colorHex),
            sortIndex: sortIndex,
            imageData: imageData,
            birthday: birthday?.code
        )
        context.insert(person)
        try context.saveOrRollBack()
    }

    func updatePerson(id: String, name: String, imageData: Data?, birthday: Birthday?) throws {
        guard let person = try context.person(id: id) else { return }
        let oldName = person.name
        let oldImageData = person.imageData
        let oldBirthday = person.birthday
        person.name = name
        person.imageData = imageData
        person.birthday = birthday?.code
        do {
            try context.save()
        } catch {
            person.name = oldName
            person.imageData = oldImageData
            person.birthday = oldBirthday
            context.rollback()
            throw error
        }
    }

    func deletePerson(id: String) throws {
        if let person = try context.person(id: id) {
            context.deleteWithGifts(person)
            try context.saveOrRollBack()
        }
    }
}

private extension Person {
    init(_ storedPerson: StoredPerson) {
        self.init(
            id: storedPerson.id,
            name: storedPerson.name,
            colorHex: UInt(bitPattern: Int(storedPerson.colorHex)),
            imageData: storedPerson.imageData,
            birthday: storedPerson.birthday.flatMap(Birthday.init(code:))
        )
    }
}
