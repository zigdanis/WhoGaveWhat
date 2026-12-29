import Foundation

extension AppComposition {
    /// The review Home offers during the season, until "Not now" hides that year's.
    func homeYearReview(now: Date? = nil) -> YearReview? {
        let now = now ?? today
        guard let year = buildYearReview.seasonYear(now: now), !dismissedYearReviews.contains(year) else { return nil }
        return yearReview(for: year, now: now)
    }

    /// The review of any year that has one. Nothing is offered while the records may be out of date.
    func yearReview(for year: Int, now: Date? = nil) -> YearReview? {
        guard data.hasLoadedSnapshot, !data.isLoadFailing else { return nil }
        return buildYearReview.execute(
            year: year, gifts: data.gifts, people: data.people, selfPersonID: data.selfPersonID, now: now ?? today)
    }

    /// Opens the story on `review` as it is now; later changes to the journal do not move its pages.
    func openYearReview(_ review: YearReview, from source: YearReviewSource, now: Date = Date()) {
        let currentYear = buildInsights.calendar.component(.year, from: now)
        router.presentYearReview(review, from: source, isCurrentYear: review.year == currentYear)
    }
}
