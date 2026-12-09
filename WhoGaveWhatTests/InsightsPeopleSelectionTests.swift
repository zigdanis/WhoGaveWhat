import Foundation
import Testing

@testable import WhoGaveWhat

struct InsightsPeopleSelectionTests {
    private let year = 2026
    private let alice = Person(id: "alice", name: "Alice", colorHex: 0x223344)
    private let bob = Person(id: "bob", name: "Bob", colorHex: 0x334455)
    private let carol = Person(id: "carol", name: "Carol", colorHex: 0x445566)
    private let dave = Person(id: "dave", name: "Dave", colorHex: 0x556677)
    private var people: [Person] { [dave, carol, bob, alice] }

    /// Carol gave Alice one gift this year, so Carol is Alice's default counterpart.
    private var gifts: [Gift] {
        let date = Calendar.current.date(from: DateComponents(year: year, month: 6, day: 15, hour: 12))!
        return [
            Gift(
                id: "c-to-a", emoji: "🎁", name: "c-to-a", giverID: carol.id, recipientID: alice.id,
                paidByYou: false, occasion: "", date: date, value: 10, currency: .usd, createdAt: date)
        ]
    }

    private func context(people: [Person]? = nil, selfPersonID: String? = nil) -> InsightsPeopleSelection.Context {
        InsightsPeopleSelection.Context(
            gifts: gifts, people: people ?? self.people, selfPersonID: selfPersonID, selectedYear: year)
    }

    private func shown(_ selection: InsightsPeopleSelection, in context: InsightsPeopleSelection.Context) -> [String?] {
        [.subject, .compareA, .compareB].map { selection.person(for: $0, in: context)?.id }
    }

    @Test func defaultsWithoutViewpointStartFromTheFirstPersonAlphabetically() {
        #expect(shown(InsightsPeopleSelection(), in: context()) == ["alice", "alice", "carol"])
    }

    @Test func defaultsWithViewpointStartFromYou() {
        // Bob has no gifts, so Person B is the first other person alphabetically.
        #expect(shown(InsightsPeopleSelection(), in: context(selfPersonID: "bob")) == ["bob", "bob", "alice"])
    }

    @Test func noPeopleShowsNoOne() {
        #expect(shown(InsightsPeopleSelection(), in: context(people: [])) == [nil, nil, nil])
        #expect(shown(InsightsPeopleSelection(), in: context(people: [alice])) == ["alice", "alice", nil])
    }

    @Test func subjectPickAppliesOnlyWithoutViewpoint() {
        var selection = InsightsPeopleSelection()
        selection.select("dave", for: .subject, in: context())
        #expect(selection.person(for: .subject, in: context())?.id == "dave")
        #expect(selection.person(for: .subject, in: context(selfPersonID: "bob"))?.id == "bob")
    }

    @Test func pickingAnotherPersonReplacesOnlyThatSlot() {
        var selection = InsightsPeopleSelection()
        selection.select("dave", for: .compareB, in: context())
        #expect(shown(selection, in: context()) == ["alice", "alice", "dave"])
        selection.select("bob", for: .compareA, in: context())
        #expect(shown(selection, in: context()) == ["alice", "bob", "dave"])
    }

    @Test func pickingPersonBAsPersonASwapsThem() {
        var selection = InsightsPeopleSelection()
        selection.select("carol", for: .compareA, in: context())
        #expect(shown(selection, in: context()) == ["alice", "carol", "alice"])
    }

    @Test func pickingPersonAAsPersonBSwapsThem() {
        var selection = InsightsPeopleSelection()
        selection.select("alice", for: .compareB, in: context())
        #expect(shown(selection, in: context()) == ["alice", "carol", "alice"])
    }

    @Test func swapFixesTheShownDefaults() {
        var selection = InsightsPeopleSelection()
        selection.swapCompared(in: context())
        #expect(selection.compareAID == "carol")
        #expect(selection.compareBID == "alice")
        selection.swapCompared(in: context())
        #expect(shown(selection, in: context()) == ["alice", "alice", "carol"])
    }

    @Test func swapWithoutPersonBLeavesPersonAAlone() {
        var selection = InsightsPeopleSelection()
        selection.swapCompared(in: context(people: [alice]))
        #expect(selection.compareAID == nil)
        #expect(selection.compareBID == "alice")
        #expect(shown(selection, in: context(people: [alice])) == ["alice", "alice", nil])
    }

    @Test func personBNeverRepeatsPersonA() {
        var selection = InsightsPeopleSelection()
        selection.select("dave", for: .compareB, in: context())
        // Marking Dave as "You" makes him Person A, so his pick as Person B gives way to his default.
        #expect(shown(selection, in: context(selfPersonID: "dave")) == ["dave", "dave", "alice"])
    }

    @Test func deletedPickFallsBackToTheDefault() {
        var selection = InsightsPeopleSelection()
        selection.select("dave", for: .compareA, in: context())
        selection.select("dave", for: .subject, in: context())
        #expect(shown(selection, in: context(people: [carol, bob, alice])) == ["alice", "alice", "carol"])
    }
}
