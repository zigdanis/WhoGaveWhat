import SwiftUI

/// The story's pages. A highlight the year does not have gets no page.
enum YearReviewPage: Hashable {
    case overview
    case directions
    case topGivers
    case topRecipients
    case closestPerson
    case busiestMonth
    case share

    static func pages(for review: YearReview) -> [YearReviewPage] {
        var pages = [YearReviewPage.overview]
        if !review.topGivers.isEmpty { pages.append(.topGivers) }
        if !review.topRecipients.isEmpty { pages.append(.topRecipients) }
        // Like every highlight, it takes more than one gift.
        if let directions = review.directions,
            directions.receivedCount + directions.givenCount >= BuildYearReviewUseCase.minimumHighlightGifts
        {
            pages.append(.directions)
        }
        if review.closestPerson != nil { pages.append(.closestPerson) }
        if review.busiestMonth != nil { pages.append(.busiestMonth) }
        return pages + [.share]
    }

    /// The page's backdrop from top to bottom, the same in light and dark mode. Every shade is deep enough
    /// for white text.
    var backdrop: (top: Color, bottom: Color) {
        switch self {
        // A night sky, which fireworks need to glow.
        case .overview, .share: (Color(hex: 0x070B22), Color(hex: 0x1E2A5E))
        case .topGivers: (Color(hex: 0x7A3FB0), Color(hex: 0x3D1A63))
        case .topRecipients: (Color(hex: 0xB8235A), Color(hex: 0x5E0F2D))
        case .directions: (Color(hex: 0x1D5FA8), Color(hex: 0x0E2F5C))
        case .closestPerson: (Color(hex: 0xA83232), Color(hex: 0x561414))
        case .busiestMonth: (Color(hex: 0x9C4510), Color(hex: 0x512005))
        }
    }

    /// What greets the page; a page without one gets a soft tap.
    func celebration(for review: YearReview) -> YearReviewCelebration? {
        switch self {
        case .overview: .fireworks(rockets: 4)
        case .share: .fireworks(rockets: 7)
        case .topGivers, .topRecipients: .confetti
        case .closestPerson: .icons(["❤️", "💖", "💝"])
        case .busiestMonth: review.busiestMonth.flatMap { $0.icons.isEmpty ? nil : .icons($0.icons) }
        case .directions: nil
        }
    }
}

extension YearReview.BusiestMonth {
    /// The month's name on its own, capitalized to stand as a headline ("Май").
    func title(locale: Locale = .current) -> String {
        let name = start.formatted(Date.FormatStyle.dateTime.month(.wide).locale(locale))
        return name.prefix(1).uppercased(with: locale) + name.dropFirst()
    }
}
