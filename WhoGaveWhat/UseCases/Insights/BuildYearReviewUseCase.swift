import Foundation

/// A look back at one year's gifts, with no money in it. A highlight that needs at least two gifts to
/// mean anything is nil when the year has none.
struct YearReview: Identifiable, Equatable {
    let year: Int
    let giftCount: Int
    /// Everyone who gave or received a gift that year.
    let peopleCount: Int
    /// What the viewpoint person received and gave, as on Insights; nil without a viewpoint.
    let directions: Directions?
    /// Who gave the most gifts to anyone, up to three, most first. Empty unless the first gave at least two.
    let topGivers: [PersonCount]
    /// Who received the most gifts from anyone, counted and limited like `topGivers`.
    let topRecipients: [PersonCount]
    /// The person the viewpoint person exchanged the most gifts with; nil without a viewpoint.
    let closestPerson: PersonCount?
    let busiestMonth: BusiestMonth?
    /// The year's distinct gift icons, most frequent first. One icon can be a composite.
    let icons: [String]

    var id: Int { year }

    struct Directions: Equatable {
        let receivedCount: Int
        let givenCount: Int
    }

    struct PersonCount: Identifiable, Equatable {
        let person: Person
        let giftCount: Int

        var id: String { person.id }
    }

    struct BusiestMonth: Equatable {
        /// The first day of the month.
        let start: Date
        let giftCount: Int
        /// That month's distinct gift icons, most frequent first.
        let icons: [String]
    }
}

/// Builds a `YearReview` from the same year and direction rules as Insights.
struct BuildYearReviewUseCase {
    static let minimumGifts = 3
    static let minimumHighlightGifts = 2
    static let maximumIcons = 12
    static let maximumLeaders = 3

    let insights: BuildInsightsUseCase

    init(insights: BuildInsightsUseCase = BuildInsightsUseCase()) {
        self.insights = insights
    }

    private var calendar: Calendar { insights.calendar }

    /// Months and years are those of the device calendar, like the years on Insights.
    /// The year Home looks back at: this one in December, the previous one in January, otherwise none.
    func seasonYear(now: Date) -> Int? {
        let year = calendar.component(.year, from: now)
        switch calendar.component(.month, from: now) {
        case 12: return year
        case 1: return year - 1
        default: return nil
        }
    }

    /// The review of `year`, or nil while it has too few gifts.
    func execute(year: Int, gifts: [Gift], people: [Person], selfPersonID: String?) -> YearReview? {
        let yearGifts = insights.gifts(gifts, in: year)
        guard yearGifts.count >= Self.minimumGifts else { return nil }
        let viewpoint = selfPersonID.flatMap { id in people.first { $0.id == id } }
        return YearReview(
            year: year,
            giftCount: yearGifts.count,
            peopleCount: Set(yearGifts.flatMap { [$0.giverID, $0.recipientID] }).count,
            directions: viewpoint.map { directions(gifts: gifts, viewpointID: $0.id, year: year) },
            topGivers: leaders(yearGifts.map(\.giverID), people: people),
            topRecipients: leaders(yearGifts.map(\.recipientID), people: people),
            closestPerson: viewpoint.flatMap { me in
                leaders(
                    yearGifts.compactMap { gift in
                        switch gift.direction(relativeTo: me.id) {
                        case .received: gift.giverID
                        case .given: gift.recipientID
                        case nil: nil
                        }
                    }, people: people
                ).first
            },
            busiestMonth: busiestMonth(yearGifts),
            icons: icons(yearGifts))
    }

    private func directions(gifts: [Gift], viewpointID: String, year: Int) -> YearReview.Directions {
        let history = PersonGiftHistory(personID: viewpointID, gifts: insights.gifts(gifts, in: year))
        return YearReview.Directions(receivedCount: history.received.count, givenCount: history.given.count)
    }

    /// The people whose IDs come up most, highest count first; among equals, by name.
    private func leaders(_ personIDs: [String], people: [Person]) -> [YearReview.PersonCount] {
        let counts = personIDs.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        let ranked = people.compactMap { person in
            counts[person.id].map { YearReview.PersonCount(person: person, giftCount: $0) }
        }
        .sorted { lhs, rhs in
            if lhs.giftCount != rhs.giftCount { return lhs.giftCount > rhs.giftCount }
            let order = lhs.person.name.localizedStandardCompare(rhs.person.name)
            // Two people can share a name, so the ID settles what the name does not.
            return order == .orderedSame ? lhs.id < rhs.id : order == .orderedAscending
        }
        guard let first = ranked.first, first.giftCount >= Self.minimumHighlightGifts else { return [] }
        return Array(ranked.prefix(Self.maximumLeaders))
    }

    /// Among months with equally many gifts, the latest.
    private func busiestMonth(_ yearGifts: [Gift]) -> YearReview.BusiestMonth? {
        let counts = yearGifts.reduce(into: [Date: Int]()) { counts, gift in
            guard let start = calendar.dateInterval(of: .month, for: gift.date)?.start else { return }
            counts[start, default: 0] += 1
        }
        guard let top = counts.max(by: { ($0.value, $0.key) < ($1.value, $1.key) }),
            top.value >= Self.minimumHighlightGifts
        else { return nil }
        return YearReview.BusiestMonth(
            start: top.key, giftCount: top.value,
            icons: icons(yearGifts.filter { calendar.isDate($0.date, equalTo: top.key, toGranularity: .month) }))
    }

    /// Among equally frequent icons, the one on the newest gift comes first.
    private func icons(_ yearGifts: [Gift]) -> [String] {
        let icons = yearGifts.sorted(by: Gift.newestFirst).map(\.emoji).filter { !$0.isEmpty }
        let counts = icons.reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        let ranks = Dictionary(zip(icons, icons.indices), uniquingKeysWith: { first, _ in first })
        return
            counts.keys
            .sorted { lhs, rhs in
                if counts[lhs] != counts[rhs] { return counts[lhs, default: 0] > counts[rhs, default: 0] }
                return ranks[lhs, default: 0] < ranks[rhs, default: 0]
            }
            .prefix(Self.maximumIcons)
            .map { $0 }
    }
}
