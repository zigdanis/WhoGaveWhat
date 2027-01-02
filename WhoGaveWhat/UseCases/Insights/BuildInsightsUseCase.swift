import Foundation

/// What the viewpoint person exchanged with one other person. Values are kept per currency.
struct PersonBalance: Identifiable, Equatable {
    let person: Person
    /// Gifts the viewpoint person received from `person`.
    let receivedValue: CurrencyAmounts
    let receivedCount: Int
    /// Gifts the viewpoint person gave to `person`.
    let givenValue: CurrencyAmounts
    let givenCount: Int

    var id: String { person.id }
    var giftCount: Int { receivedCount + givenCount }
}

/// Gifts exchanged between two people, in both directions. Values are kept per currency.
struct PersonComparison: Equatable {
    let a: Person
    let b: Person
    let aToBValue: CurrencyAmounts
    let aToBCount: Int
    let bToAValue: CurrencyAmounts
    let bToACount: Int

    /// From A's side, per currency: positive when A received more from B than A gave to B.
    var net: CurrencyAmounts { bToAValue - aToBValue }
}

/// Two people who exchanged gifts.
struct GiftPair: Identifiable, Equatable {
    let a: Person
    let b: Person
    let giftCount: Int

    var id: String { "\(a.id)|\(b.id)" }
}

struct BuildInsightsUseCase {
    let calendar: Calendar

    init(calendar: Calendar = .current) {
        self.calendar = calendar
    }

    // MARK: Years

    /// Years that have at least one gift, newest first.
    func availableYears(gifts: [Gift]) -> [Int] {
        Set(gifts.map { calendar.component(.year, from: $0.date) }).sorted(by: >)
    }

    /// Gifts dated in `year`, or all gifts when `year` is nil.
    func gifts(_ gifts: [Gift], in year: Int?) -> [Gift] {
        guard let year else { return gifts }
        return gifts.filter { calendar.component(.year, from: $0.date) == year }
    }

    // MARK: Exchanges

    /// Every two people with gifts between them: the viewpoint's pairs first, then the pairs with the most gifts,
    /// then by name. The viewpoint stands first in a pair; otherwise the names are in alphabetical order.
    func pairs(gifts: [Gift], people: [Person], selfPersonID: String?, year: Int?) -> [GiftPair] {
        let counts = self.gifts(gifts, in: year).reduce(into: [Set<String>: Int]()) { counts, gift in
            counts[[gift.giverID, gift.recipientID], default: 0] += 1
        }
        let ordered = alphabetical(people)
        let ranked = ordered.filter { $0.id == selfPersonID } + ordered.filter { $0.id != selfPersonID }
        var pairs: [GiftPair] = []
        for (index, a) in ranked.enumerated() {
            for b in ranked[(index + 1)...] {
                if let count = counts[[a.id, b.id]] { pairs.append(GiftPair(a: a, b: b, giftCount: count)) }
            }
        }
        return pairs.enumerated().sorted { lhs, rhs in
            let isSelf = (lhs.element.a.id == selfPersonID, rhs.element.a.id == selfPersonID)
            if isSelf.0 != isSelf.1 { return isSelf.0 }
            if lhs.element.giftCount != rhs.element.giftCount { return lhs.element.giftCount > rhs.element.giftCount }
            return lhs.offset < rhs.offset
        }
        .map(\.element)
    }

    /// One entry per person the viewpoint person exchanged gifts with, the most gifts first, then by name.
    /// People without a shared gift are left out.
    func balances(
        gifts: [Gift],
        people: [Person],
        relativeTo personID: String,
        year: Int?
    ) -> [PersonBalance] {
        let mine = self.gifts(gifts, in: year).filter { $0.direction(relativeTo: personID) != nil }
        return
            people
            .filter { $0.id != personID }
            .compactMap { person -> PersonBalance? in
                let received = mine.filter {
                    $0.direction(relativeTo: personID) == .received && $0.giverID == person.id
                }
                let given = mine.filter {
                    $0.direction(relativeTo: personID) == .given && $0.recipientID == person.id
                }
                guard !received.isEmpty || !given.isEmpty else { return nil }
                return PersonBalance(
                    person: person,
                    receivedValue: received.totals,
                    receivedCount: received.count,
                    givenValue: given.totals,
                    givenCount: given.count
                )
            }
            .sorted { lhs, rhs in
                if lhs.giftCount != rhs.giftCount { return lhs.giftCount > rhs.giftCount }
                return lhs.person.name.localizedStandardCompare(rhs.person.name) == .orderedAscending
            }
    }

    func comparison(gifts: [Gift], a: Person, b: Person, year: Int?) -> PersonComparison {
        let yearGifts = self.gifts(gifts, in: year)
        let aToB = yearGifts.filter { $0.direction(relativeTo: a.id) == .given && $0.recipientID == b.id }
        let bToA = yearGifts.filter { $0.direction(relativeTo: b.id) == .given && $0.recipientID == a.id }
        return PersonComparison(
            a: a,
            b: b,
            aToBValue: aToB.totals,
            aToBCount: aToB.count,
            bToAValue: bToA.totals,
            bToACount: bToA.count
        )
    }

    // MARK: Defaults

    /// The viewpoint person when set and present, otherwise the first person alphabetically.
    func focusPerson(people: [Person], selfPersonID: String?) -> Person? {
        if let selfPersonID, let me = people.first(where: { $0.id == selfPersonID }) { return me }
        return alphabetical(people).first
    }

    /// The counterpart `person` exchanged the most gifts with, or the first
    /// other person alphabetically when they have no shared gifts that year.
    func defaultCounterpart(
        gifts: [Gift],
        people: [Person],
        for person: Person,
        year: Int?
    ) -> Person? {
        let top = balances(gifts: gifts, people: people, relativeTo: person.id, year: year).first
        return top?.person ?? alphabetical(people).first { $0.id != person.id }
    }

    func alphabetical(_ people: [Person]) -> [Person] {
        people.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}
