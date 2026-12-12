import Foundation
import Testing

@testable import WhoGaveWhat

@MainActor
private final class RecordingPeopleGateway: PeopleGateway {
    enum Write: Equatable {
        case create(name: String, sortIndex: Int)
        case update(id: String, name: String, imageData: Data?)
        case delete(id: String)
    }

    var writes: [Write] = []

    func loadPeople() throws -> PeopleSnapshot { PeopleSnapshot(people: []) }
    func createPerson(id: String, name: String, colorHex: UInt, sortIndex: Int) throws {
        writes.append(.create(name: name, sortIndex: sortIndex))
    }
    func renamePerson(id: String, name: String) throws {}
    func updatePerson(id: String, name: String, imageData: Data?) throws {
        writes.append(.update(id: id, name: name, imageData: imageData))
    }
    func deletePerson(id: String) throws { writes.append(.delete(id: id)) }
}

@MainActor
struct PersonRosterTests {
    private let gateway = RecordingPeopleGateway()
    private var roster: PersonRoster { PersonRoster(gateway: gateway) }
    private let current = PeopleSnapshot(people: [
        Person(id: "maria", name: "Maria", colorHex: 0x7A5CCB),
        Person(id: "igor", name: "Igor", colorHex: 0x0E7C8C)
    ])

    @Test func aBlankNameCreatesNobody() throws {
        #expect(try roster.create(name: "", current: current) == nil)
        #expect(try roster.create(name: "   ", current: current) == nil)
        #expect(gateway.writes.isEmpty)
    }

    @Test func aTakenNameReturnsThatPerson() throws {
        #expect(try roster.create(name: "maria", current: current) == "maria")
        #expect(try roster.create(name: "  IGOR ", current: current) == "igor")
        #expect(gateway.writes.isEmpty)
    }

    @Test func aNewNameIsTrimmedAndCreated() throws {
        let id = try #require(try roster.create(name: "  Olga ", current: current))

        #expect(id.hasPrefix("p"))
        #expect(gateway.writes == [.create(name: "Olga", sortIndex: 102)])
    }

    @Test func updatingToAnotherPersonsNameThrows() {
        #expect(throws: PersonUpdateError.duplicateName) {
            try roster.update(id: "maria", name: " igor", imageData: nil, current: current)
        }
        #expect(gateway.writes.isEmpty)
    }

    @Test func updatingKeepsTheOwnNameInAnotherCase() throws {
        try roster.update(id: "maria", name: " MARIA ", imageData: Data([1]), current: current)

        #expect(gateway.writes == [.update(id: "maria", name: "MARIA", imageData: Data([1]))])
    }

    @Test func updatingToAFreeNameSavesIt() throws {
        try roster.update(id: "maria", name: " Masha ", imageData: nil, current: current)

        #expect(gateway.writes == [.update(id: "maria", name: "Masha", imageData: nil)])
    }

    @Test func aBlankNameUpdatesNothing() throws {
        try roster.update(id: "maria", name: "  ", imageData: Data([1]), current: current)

        #expect(gateway.writes.isEmpty)
    }

    @Test func deleteRemovesThePerson() throws {
        try roster.delete(id: "igor")

        #expect(gateway.writes == [.delete(id: "igor")])
    }
}
