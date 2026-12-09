import Foundation

/// The people the Insights pickers show: whose balances are listed and the two people compared.
/// It keeps only the explicit picks; who is shown follows from them and from the journal, so a
/// deleted pick falls back to the default and the defaults follow new gifts.
struct InsightsPeopleSelection: Equatable {
    /// The journal the picks are resolved against.
    struct Context {
        let gifts: [Gift]
        let people: [Person]
        let selfPersonID: String?
        /// The resolved year, which picks Person B's default.
        let year: Int
        var insights = BuildInsightsUseCase()

        fileprivate func person(id: String?) -> Person? {
            guard let id else { return nil }
            return people.first { $0.id == id }
        }

        fileprivate var selfPerson: Person? {
            person(id: selfPersonID)
        }
    }

    /// Who each slot shows.
    struct People: Equatable {
        /// Whose balances are listed: you, or the person picked under "Balances for".
        let subject: Person?
        let compareA: Person?
        let compareB: Person?

        func person(for slot: InsightsPickerSlot) -> Person? {
            switch slot {
            case .subject: subject
            case .compareA: compareA
            case .compareB: compareB
            }
        }
    }

    private(set) var subjectID: String?
    private(set) var compareAID: String?
    private(set) var compareBID: String?

    func people(in context: Context) -> People {
        let subject =
            context.selfPerson
            ?? context.person(id: subjectID)
            ?? context.insights.focusPerson(people: context.people, selfPersonID: nil)
        let compareA =
            context.person(id: compareAID)
            ?? context.insights.focusPerson(people: context.people, selfPersonID: context.selfPersonID)
        return People(subject: subject, compareA: compareA, compareB: compareB(for: compareA, in: context))
    }

    /// Person B never repeats Person A; without another pick it is A's default counterpart that year.
    private func compareB(for compareA: Person?, in context: Context) -> Person? {
        guard let compareA else { return nil }
        if let explicit = context.person(id: compareBID), explicit.id != compareA.id { return explicit }
        return context.insights.defaultCounterpart(
            gifts: context.gifts, people: context.people, for: compareA, year: context.year)
    }

    /// Choosing the person already on the other side swaps the two.
    mutating func select(_ id: String, for slot: InsightsPickerSlot, in context: Context) {
        let shown = people(in: context)
        switch slot {
        case .subject:
            subjectID = id
        case .compareA:
            if id == shown.compareB?.id { compareBID = shown.compareA?.id }
            compareAID = id
        case .compareB:
            if id == shown.compareA?.id { compareAID = shown.compareB?.id }
            compareBID = id
        }
    }

    /// Swaps Person A and Person B, so the flows and net read from the other side.
    mutating func swapCompared(in context: Context) {
        let shown = people(in: context)
        compareAID = shown.compareB?.id
        compareBID = shown.compareA?.id
    }
}
