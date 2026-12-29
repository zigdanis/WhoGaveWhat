import Foundation

/// The story's pages. A highlight the year does not have gets no page.
enum YearReviewPage: Hashable {
    case overview
    case directions
    case topPerson
    case busiestMonth
    case topOccasion
    case share

    static func pages(for review: YearReview) -> [YearReviewPage] {
        var pages = [YearReviewPage.overview]
        // A viewpoint outside every gift of the year would only read as two zeros.
        if let directions = review.directions, directions.receivedCount + directions.givenCount > 0 {
            pages.append(.directions)
        }
        if review.topPerson != nil { pages.append(.topPerson) }
        if review.busiestMonth != nil { pages.append(.busiestMonth) }
        if review.topOccasion != nil { pages.append(.topOccasion) }
        return pages + [.share]
    }
}

extension YearReview.BusiestMonth {
    /// The month's name on its own, capitalized to stand as a headline ("Май").
    func title(locale: Locale = .current) -> String {
        let name = start.formatted(Date.FormatStyle.dateTime.month(.wide).locale(locale))
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }
}

extension YearReview.TopOccasion {
    /// The built-in occasion in the app's language, or the user's own text as typed.
    var title: String {
        isBuiltIn ? String(localized: String.LocalizationValue(name)) : name
    }
}
