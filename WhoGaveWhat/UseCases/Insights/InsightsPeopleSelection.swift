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
        /// The year picked on the summary card, if any. Person B's default is resolved for that year.
        let selectedYear: Int?
        var insights = BuildInsightsUseCase()

        fileprivate func person(id: String?) -> Person? {
            guard let id else { return nil }
            return people.first { $0.id == id }
        }

        fileprivate var selfPerson: Person? {
            person(id: selfPersonID)
        }
    }

    private(set) var subjectID: String?
    private(set) var compareAID: String?
    private(set) var compareBID: String?

    /// Who the slot shows. Each slot is resolved on its own, since Person B's default scans the year's gifts.
    func person(for slot: InsightsPickerSlot, in context: Context) -> Person? {
        switch slot {
        case .subject: subject(in: context)
        case .compareA: compareA(in: context)
        case .compareB: compareB(in: context)
        }
    }

    /// Whose balances are listed: you, or the person picked under "Balances for".
    private func subject(in context: Context) -> Person? {
        context.selfPerson
            ?? context.person(id: subjectID)
            ?? context.insights.focusPerson(people: context.people, selfPersonID: nil)
    }

    private func compareA(in context: Context) -> Person? {
        context.person(id: compareAID)
            ?? context.insights.focusPerson(people: context.people, selfPersonID: context.selfPersonID)
    }

    /// Person B never repeats Person A; without another pick it is A's default counterpart that year.
    private func compareB(in context: Context) -> Person? {
        guard let compareA = compareA(in: context) else { return nil }
        if let explicit = context.person(id: compareBID), explicit.id != compareA.id { return explicit }
        return context.insights.defaultCounterpart(
            gifts: context.gifts, people: context.people, for: compareA,
            year: context.insights.resolvedYear(selected: context.selectedYear, gifts: context.gifts))
    }

    /// Choosing the person already on the other side swaps the two.
    mutating func select(_ id: String, for slot: InsightsPickerSlot, in context: Context) {
        switch slot {
        case .subject:
            subjectID = id
        case .compareA:
            let previous = compareA(in: context)?.id
            if id == compareB(in: context)?.id { compareBID = previous }
            compareAID = id
        case .compareB:
            let previous = compareB(in: context)?.id
            if id == compareA(in: context)?.id { compareAID = previous }
            compareBID = id
        }
    }

    /// Swaps Person A and Person B, so the flows and net read from the other side.
    mutating func swapCompared(in context: Context) {
        let previousA = compareA(in: context)?.id
        compareAID = compareB(in: context)?.id
        compareBID = previousA
    }
}
