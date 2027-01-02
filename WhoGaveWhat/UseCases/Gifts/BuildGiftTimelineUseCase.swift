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

/// The gifts of one day for one occasion.
struct GiftDay: Identifiable, Equatable {
    let date: Date
    let occasion: String
    /// Whether this is the day's first occasion, the one that shows the date.
    let startsDate: Bool
    private(set) var gifts: [Gift]

    var id: String { "\(date.timeIntervalSinceReferenceDate)-\(occasion)" }

    /// Groups gifts sorted newest first; a day's occasions keep the order of their newest gifts.
    static func days(of gifts: [Gift], calendar: Calendar = .current) -> [GiftDay] {
        var days: [GiftDay] = []
        for gift in gifts {
            let date = calendar.startOfDay(for: gift.date)
            if let index = days.lastIndex(where: { $0.date == date && $0.occasion == gift.occasion }) {
                days[index].gifts.append(gift)
            } else {
                days.append(
                    GiftDay(date: date, occasion: gift.occasion, startsDate: days.last?.date != date, gifts: [gift]))
            }
        }
        return days
    }
}
