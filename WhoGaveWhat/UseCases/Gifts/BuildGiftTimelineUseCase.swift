import Foundation

struct GiftTimelineSection: Identifiable, Equatable {
    let id: String
    let label: String
    let gifts: [Gift]

    /// The month's total, one per currency.
    var total: CurrencyAmounts { gifts.totals }
}

struct BuildGiftTimelineUseCase {
    func execute(
        gifts: [Gift],
        displayYear: Int? = nil,
        locale: Locale = .current
    ) -> [GiftTimelineSection] {
        let sorted = gifts.sorted(by: Gift.newestFirst)
        let grouped = Dictionary(grouping: sorted) { $0.date.giftMonthLabel(displayYear: displayYear, locale: locale) }
        var seen = Set<String>()
        let labels = sorted.compactMap { gift -> String? in
            let label = gift.date.giftMonthLabel(displayYear: displayYear, locale: locale)
            return seen.insert(label).inserted ? label : nil
        }
        return labels.map { label in
            GiftTimelineSection(id: label, label: label, gifts: grouped[label] ?? [])
        }
    }
}
