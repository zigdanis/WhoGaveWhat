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
    func createPerson(
        id: String, name: String, colorHex: UInt, sortIndex: Int, imageData: Data?, birthday: Birthday?
    ) throws {
        writes.append(.create(name: name, sortIndex: sortIndex))
    }
    func updatePerson(id: String, name: String, imageData: Data?, birthday: Birthday?) throws {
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
            try roster.update(id: "maria", name: " igor", imageData: nil, birthday: nil, current: current)
        }
        #expect(gateway.writes.isEmpty)
    }

    @Test func updatingKeepsTheOwnNameInAnotherCase() throws {
        try roster.update(id: "maria", name: " MARIA ", imageData: Data([1]), birthday: nil, current: current)

        #expect(gateway.writes == [.update(id: "maria", name: "MARIA", imageData: Data([1]))])
    }

    @Test func updatingToAFreeNameSavesIt() throws {
        try roster.update(id: "maria", name: " Masha ", imageData: nil, birthday: nil, current: current)

        #expect(gateway.writes == [.update(id: "maria", name: "Masha", imageData: nil)])
    }

    @Test func aBlankNameUpdatesNothing() throws {
        try roster.update(id: "maria", name: "  ", imageData: Data([1]), birthday: nil, current: current)

        #expect(gateway.writes.isEmpty)
    }

    @Test func aTakenNameWithDetailsIsRefusedSoTheyAreNotLost() throws {
        let composition = try makeTestComposition()
        let count = composition.data.people.count
        let birthday = Birthday(month: 5, day: 12)

        #expect(throws: PersonUpdateError.duplicateName) {
            try composition.addPerson(PersonDraft(name: " anton ", birthday: birthday), source: .peopleTab)
        }
        #expect(try composition.addPerson(PersonDraft(name: "anton"), source: .peopleTab) == "anton")
        #expect(composition.data.people.count == count)

        let id = try composition.addPerson(
            PersonDraft(name: "Vera", birthday: birthday, isSelf: true), source: .peopleTab)
        #expect(composition.data.people.first { $0.id == id }?.birthday == birthday)
        #expect(composition.data.selfPersonID == id)
    }

    @Test func theEditorMovesAndClearsTheViewpoint() throws {
        let composition = try makeTestComposition(selfPersonID: "anton")
        try composition.updatePerson(id: "maria", PersonDraft(name: "Maria", isSelf: true))
        #expect(composition.data.selfPersonID == "maria")
        try composition.updatePerson(id: "anton", PersonDraft(name: "Anton", isSelf: false))
        #expect(composition.data.selfPersonID == "maria")
        try composition.updatePerson(id: "maria", PersonDraft(name: "Maria", isSelf: false))
        #expect(composition.data.selfPersonID == nil)
    }
}
