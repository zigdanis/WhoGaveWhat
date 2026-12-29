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
    let topPerson: TopPerson?
    let busiestMonth: BusiestMonth?
    let topOccasion: TopOccasion?
    /// The year's distinct gift icons, most frequent first. One icon can be a composite.
    let icons: [String]

    var id: Int { year }

    struct Directions: Equatable {
        let receivedCount: Int
        let givenCount: Int
    }

    struct TopPerson: Equatable {
        enum Role: Equatable {
            /// The person the viewpoint person exchanged the most gifts with.
            case sharedMost
            /// The person who gave the most gifts to anyone; used without a viewpoint.
            case gaveMost
        }

        let person: Person
        let giftCount: Int
        let role: Role
    }

    struct BusiestMonth: Equatable {
        /// The first day of the month.
        let start: Date
        let giftCount: Int
    }

    struct TopOccasion: Equatable {
        /// The stored name: an English key when it is built in, otherwise the user's own text.
        let name: String
        let giftCount: Int

        var isBuiltIn: Bool { OccasionCatalog.builtIn.contains { $0.name == name } }
    }
}

/// Builds a `YearReview` from the same year and direction rules as Insights.
struct BuildYearReviewUseCase {
    static let minimumGifts = 3
    static let minimumHighlightGifts = 2
    static let maximumIcons = 12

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

    /// The review of `year`, or nil while it has too few gifts or has not reached its December.
    func execute(year: Int, gifts: [Gift], people: [Person], selfPersonID: String?, now: Date) -> YearReview? {
        guard hasReached(year, now: now) else { return nil }
        let yearGifts = insights.gifts(gifts, in: year)
        guard yearGifts.count >= Self.minimumGifts else { return nil }
        let viewpoint = selfPersonID.flatMap { id in people.first { $0.id == id } }
        return YearReview(
            year: year,
            giftCount: yearGifts.count,
            peopleCount: Set(yearGifts.flatMap { [$0.giverID, $0.recipientID] }).count,
            directions: viewpoint.map { directions(gifts: gifts, viewpointID: $0.id, year: year) },
            topPerson: topPerson(gifts: gifts, people: people, viewpointID: viewpoint?.id, year: year),
            busiestMonth: busiestMonth(yearGifts),
            topOccasion: topOccasion(yearGifts),
            icons: icons(yearGifts))
    }

    private func hasReached(_ year: Int, now: Date) -> Bool {
        let current = calendar.component(.year, from: now)
        return year < current || (year == current && calendar.component(.month, from: now) == 12)
    }

    private func directions(gifts: [Gift], viewpointID: String, year: Int) -> YearReview.Directions {
        let summary = insights.summary(gifts: gifts, relativeTo: viewpointID, year: year)
        return YearReview.Directions(receivedCount: summary.receivedCount, givenCount: summary.givenCount)
    }

    /// The highest count wins; among equals, the first person by name.
    private func topPerson(
        gifts: [Gift], people: [Person], viewpointID: String?, year: Int
    ) -> YearReview.TopPerson? {
        let role: YearReview.TopPerson.Role
        let counts: [String: Int]
        if let viewpointID {
            role = .sharedMost
            let balances = insights.balances(gifts: gifts, people: people, relativeTo: viewpointID, year: year)
            counts = Dictionary(uniqueKeysWithValues: balances.map { ($0.id, $0.receivedCount + $0.givenCount) })
        } else {
            role = .gaveMost
            counts = insights.gifts(gifts, in: year).reduce(into: [:]) { $0[$1.giverID, default: 0] += 1 }
        }
        guard let most = counts.values.max(), most >= Self.minimumHighlightGifts else { return nil }
        // Two people can share a name, so the ID settles what the name does not.
        let leaders = people.filter { counts[$0.id] == most }.sorted { $0.id < $1.id }
        guard let person = insights.alphabetical(leaders).first else { return nil }
        return YearReview.TopPerson(person: person, giftCount: most, role: role)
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
        return YearReview.BusiestMonth(start: top.key, giftCount: top.value)
    }

    /// "Just because" and no occasion say nothing about the year, so they never win. Among equals the
    /// built-in occasions come first, in catalog order, then custom ones by name.
    private func topOccasion(_ yearGifts: [Gift]) -> YearReview.TopOccasion? {
        let counts = yearGifts.map(\.occasion)
            .filter { !$0.isEmpty && $0 != OccasionCatalog.fallback }
            .reduce(into: [String: Int]()) { $0[$1, default: 0] += 1 }
        guard let most = counts.values.max(), most >= Self.minimumHighlightGifts else { return nil }
        let leaders = counts.filter { $0.value == most }.keys
        let name = OccasionCatalog.builtIn.map(\.name).first { leaders.contains($0) } ?? leaders.min()
        return name.map { YearReview.TopOccasion(name: $0, giftCount: most) }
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
