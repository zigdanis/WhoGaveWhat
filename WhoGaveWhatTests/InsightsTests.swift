import Foundation
import Testing
@testable import WhoGaveWhat

struct InsightsTests {
    private let calendar = Calendar.current
    private let useCase = BuildInsightsUseCase()
    private var year: Int { calendar.component(.year, from: Date()) }

    private let me = Person(id: "me", name: "Me", colorHex: 0x112233)
    private let alice = Person(id: "alice", name: "Alice", colorHex: 0x223344)
    private let bob = Person(id: "bob", name: "Bob", colorHex: 0x334455)
    private let carol = Person(id: "carol", name: "Carol", colorHex: 0x445566)
    private let dave = Person(id: "dave", name: "Dave", colorHex: 0x556677)
    private var people: [Person] { [me, bob, carol, alice] }

    private func gift(_ id: String, from giver: Person, to recipient: Person, _ value: Double, year: Int) -> Gift {
        let date = calendar.date(from: DateComponents(year: year, month: 6, day: 15, hour: 12))!
        return Gift(
            id: id, emoji: "🎁", name: id, giverID: giver.id, recipientID: recipient.id,
            paidByYou: false, occasion: "", date: date, value: value, currency: .usd, createdAt: date)
    }

    private var gifts: [Gift] {
        [
            gift("a-to-me", from: alice, to: me, 100, year: year),
            gift("me-to-a", from: me, to: alice, 40, year: year),
            gift("b-to-me", from: bob, to: me, 30, year: year),
            gift("me-to-b", from: me, to: bob, 90, year: year),
            gift("c-to-me-old", from: carol, to: me, 500, year: year - 1),
            gift("a-to-b", from: alice, to: bob, 999, year: year)
        ]
    }

    // MARK: Years

    @Test func availableYearsAreDistinctAndNewestFirst() {
        #expect(useCase.availableYears(gifts: gifts) == [year, year - 1])
        #expect(useCase.availableYears(gifts: []).isEmpty)
    }

    @Test func giftsAreFilteredByYear() {
        #expect(useCase.gifts(gifts, in: year).count == 5)
        #expect(useCase.gifts(gifts, in: year - 1).map(\.id) == ["c-to-me-old"])
        #expect(useCase.gifts(gifts, in: nil).count == 6)
    }

    // MARK: Pairs

    @Test func pairsPutTheViewpointFirstThenTheMostGiftsThenTheName() {
        let gifts =
            self.gifts + [
                gift("d-to-c-1", from: dave, to: carol, 1, year: year), gift("c-to-d-2", from: carol, to: dave, 1, year: year),
                gift("d-to-c-3", from: dave, to: carol, 1, year: year)
            ]
        let everyone = people + [dave]
        func shown(as selfPersonID: String?, year: Int?) -> [String] {
            useCase.pairs(gifts: gifts, people: everyone, selfPersonID: selfPersonID, year: year)
                .map { "\($0.id) \($0.giftCount)" }
        }
        #expect(shown(as: me.id, year: nil) == ["me|alice 2", "me|bob 2", "me|carol 1", "carol|dave 3", "alice|bob 1"])
        #expect(shown(as: me.id, year: year - 1) == ["me|carol 1"])
        #expect(shown(as: nil, year: year) == ["carol|dave 3", "alice|me 2", "bob|me 2", "alice|bob 1"])
    }

    @Test func pairsLeaveOutPeopleWhoAreGone() {
        #expect(useCase.pairs(gifts: gifts, people: [me], selfPersonID: me.id, year: nil).isEmpty)
    }

    // MARK: Balances

    @Test func balancesListEveryoneTheViewpointExchangedWith() {
        let balances = useCase.balances(gifts: gifts, people: people, relativeTo: me.id, year: year)
        #expect(balances.map(\.person.id) == ["alice", "bob"])
        #expect(balances[0].receivedValue[.usd] == 100)
        #expect(balances[0].givenValue[.usd] == 40)
        #expect(balances[1].receivedValue[.usd] == 30)
        #expect(balances[1].givenValue[.usd] == 90)
        #expect(balances[0].receivedCount == 1)
        #expect(balances[0].givenCount == 1)
    }

    @Test func balancesPutTheMostGiftsFirst() {
        let mixed = [
            gift("a-in", from: alice, to: me, 1_000, year: year),
            gift("b-in", from: bob, to: me, 5, year: year), gift("b-out", from: me, to: bob, 5, year: year)
        ]
        let balances = useCase.balances(gifts: mixed, people: people, relativeTo: me.id, year: year)
        #expect(balances.map(\.person.id) == ["bob", "alice"])
    }

    @Test func balancesWithEqualCountsSortByName() {
        let tied = [
            gift("b-in", from: bob, to: me, 10, year: year),
            gift("a-in", from: alice, to: me, 10, year: year)
        ]
        let balances = useCase.balances(gifts: tied, people: people, relativeTo: me.id, year: year)
        #expect(balances.map(\.person.id) == ["alice", "bob"])
    }

    @Test func balancesExcludeTheViewpointAndGiftsBetweenOthers() {
        let balances = useCase.balances(gifts: gifts, people: people, relativeTo: alice.id, year: year)
        // Alice also gave to Bob, which only Alice's own view counts.
        #expect(balances.map(\.person.id) == ["me", "bob"])
        #expect(balances.last?.givenValue[.usd] == 999)
    }

    @Test func balancesAreEmptyWithoutSharedGifts() {
        #expect(useCase.balances(gifts: [], people: people, relativeTo: me.id, year: year).isEmpty)
        #expect(useCase.balances(gifts: gifts, people: people, relativeTo: carol.id, year: year).isEmpty)
        #expect(useCase.balances(gifts: gifts, people: [me], relativeTo: me.id, year: nil).isEmpty)
    }

    // MARK: Comparison

    @Test func comparisonTotalsBothDirections() {
        let result = useCase.comparison(gifts: gifts, a: me, b: alice, year: year)
        #expect(result.aToBValue[.usd] == 40)
        #expect(result.aToBCount == 1)
        #expect(result.bToAValue[.usd] == 100)
        #expect(result.bToACount == 1)
        #expect(result.net[.usd] == 60)
    }

    @Test func comparisonRespectsTheYearAndIgnoresOtherPeople() {
        #expect(useCase.comparison(gifts: gifts, a: me, b: carol, year: year).bToAValue[.usd] == 0)
        #expect(useCase.comparison(gifts: gifts, a: me, b: carol, year: year - 1).bToAValue[.usd] == 500)
        #expect(useCase.comparison(gifts: gifts, a: bob, b: carol, year: nil).aToBCount == 0)
    }

    // MARK: Defaults

    @Test func focusPersonIsTheViewpointOtherwiseFirstAlphabetically() {
        #expect(useCase.focusPerson(people: people, selfPersonID: bob.id)?.id == "bob")
        #expect(useCase.focusPerson(people: people, selfPersonID: nil)?.id == "alice")
        #expect(useCase.focusPerson(people: people, selfPersonID: "missing")?.id == "alice")
        #expect(useCase.focusPerson(people: [], selfPersonID: nil) == nil)
        // By name, not by ID.
        let zoe = Person(id: "a", name: "Zoe", colorHex: 0)
        let adam = Person(id: "z", name: "Adam", colorHex: 0)
        #expect(useCase.alphabetical([zoe, adam]).map(\.name) == ["Adam", "Zoe"])
    }

    @Test func defaultCounterpartSharesTheMostGiftsOrIsTheFirstOtherPerson() {
        #expect(useCase.defaultCounterpart(gifts: gifts, people: people, for: me, year: year - 1)?.id == "carol")
        #expect(useCase.defaultCounterpart(gifts: gifts, people: people, for: me, year: year)?.id == "alice")
        #expect(useCase.defaultCounterpart(gifts: [], people: people, for: alice, year: year)?.id == "bob")
        #expect(useCase.defaultCounterpart(gifts: [], people: [alice], for: alice, year: year) == nil)
    }
}
