import Foundation

@MainActor
enum PersonUpdateError: Error {
    case duplicateName
}

@MainActor
protocol PeopleGateway: AnyObject {
    func loadPeople() throws -> PeopleSnapshot
    func createPerson(
        id: String,
        name: String,
        colorHex: UInt,
        sortIndex: Int,
        imageData: Data?,
        birthday: Birthday?
    ) throws
    func updatePerson(id: String, name: String, imageData: Data?, birthday: Birthday?) throws
    func deletePerson(id: String) throws
}
