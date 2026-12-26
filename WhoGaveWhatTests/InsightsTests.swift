import Foundation
import Testing

@testable import WhoGaveWhat

struct InsightsTests {
    private let calendar = Calendar.current
    private let useCase = BuildInsightsUseCase()
    private let now = Date()
    private var year: Int { calendar.component(.year, from: now) }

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

    @Test func resolvedYearPrefersASelectionThatStillHasGifts() {
        #expect(useCase.resolvedYear(selected: year - 1, gifts: gifts, now: now) == year - 1)
        #expect(useCase.resolvedYear(selected: year + 5, gifts: gifts, now: now) == year)
        #expect(useCase.resolvedYear(selected: nil, gifts: gifts, now: now) == year)
    }

    @Test func resolvedYearFallsBackToTheLatestYearWithGifts() {
        let older = gifts.filter { calendar.component(.year, from: $0.date) == year - 1 }
        #expect(useCase.resolvedYear(selected: nil, gifts: older, now: now) == year - 1)
    }

    @Test func resolvedYearWithoutGiftsIsTheCurrentYear() {
        #expect(useCase.resolvedYear(selected: nil, gifts: [], now: now) == year)
        #expect(useCase.resolvedYear(selected: year - 2, gifts: [], now: now) == year)
    }

    @Test func giftsAreFilteredByYear() {
        #expect(useCase.gifts(gifts, in: year).count == 5)
        #expect(useCase.gifts(gifts, in: year - 1).map(\.id) == ["c-to-me-old"])
        #expect(useCase.gifts(gifts, in: nil).count == 6)
    }

    // MARK: Summary

    @Test func summarySplitsRelativeToTheViewpoint() {
        // One more gift for me than from me, so the two sides cannot be swapped unnoticed.
        let gifts = self.gifts + [gift("b-to-me-2", from: bob, to: me, 5, year: year)]
        let summary = useCase.summary(gifts: gifts, relativeTo: me.id, year: year)
        #expect(summary.year == year)
        #expect(summary.circulatedValue[.usd] == 100 + 40 + 30 + 90 + 999 + 5)
        #expect(summary.giftCount == 6)
        #expect(summary.receivedValue[.usd] == 135)
        #expect(summary.receivedCount == 3)
        #expect(summary.givenValue[.usd] == 130)
        #expect(summary.givenCount == 2)
        #expect(summary.net[.usd] == 5)
    }

    @Test func summaryWithoutViewpointOnlyCirculates() {
        let summary = useCase.summary(gifts: gifts, relativeTo: nil, year: year)
        #expect(summary.circulatedValue[.usd] == 1_259)
        #expect(summary.receivedCount == 0)
        #expect(summary.givenCount == 0)
    }

    // MARK: Balances

    @Test func balancesListEveryoneTheViewpointExchangedWith() {
        let balances = useCase.balances(gifts: gifts, people: people, relativeTo: me.id, year: year)
        #expect(balances.map(\.person.id) == ["alice", "bob"])
        #expect(balances[0].receivedValue[.usd] == 100)
        #expect(balances[0].givenValue[.usd] == 40)
        #expect(balances[0].net[.usd] == 60)
        #expect(balances[1].net[.usd] == -60)
        #expect(balances[0].receivedCount == 1)
        #expect(balances[0].givenCount == 1)
    }

    @Test func balancesSortByAbsoluteCountBalanceThenMoneyThenName() {
        let mixed = [
            // Alice: even count, large money gap.
            gift("a-in", from: alice, to: me, 1_000, year: year),
            gift("a-out", from: me, to: alice, 2_500, year: year),
            // Bob: two gifts given, tiny money.
            gift("b-out-1", from: me, to: bob, 5, year: year),
            gift("b-out-2", from: me, to: bob, 5, year: year),
            // Carol: one gift received, small money.
            gift("c-in", from: carol, to: me, 50, year: year),
            // Dave: one gift given, big money; ties with Carol on count, wins on money.
            gift("d-out", from: me, to: dave, 9_000, year: year)
        ]
        let balances = useCase.balances(gifts: mixed, people: people + [dave], relativeTo: me.id, year: year)
        #expect(balances.map(\.person.id) == ["bob", "dave", "carol", "alice"])
        #expect(balances.map(\.countNet) == [-2, -1, 1, 0])
    }

    @Test func balancesWithEqualCountAndMoneySortByName() {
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
        #expect(balances.map(\.person.id) == ["bob", "me"])
        #expect(balances.first?.net[.usd] == -999)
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

    @Test func defaultCounterpartIsTheLargestBalanceOrFirstOtherPerson() {
        #expect(useCase.defaultCounterpart(gifts: gifts, people: people, for: me, year: nil)?.id == "carol")
        #expect(useCase.defaultCounterpart(gifts: gifts, people: people, for: me, year: year)?.id == "alice")
        #expect(useCase.defaultCounterpart(gifts: [], people: people, for: alice, year: year)?.id == "bob")
        #expect(useCase.defaultCounterpart(gifts: [], people: [alice], for: alice, year: year) == nil)
    }
}
