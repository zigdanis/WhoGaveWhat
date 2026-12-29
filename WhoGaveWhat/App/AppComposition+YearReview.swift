import Foundation

extension AppComposition {
    /// The review Home offers in December and January. Nothing is offered while the records may be out of date.
    func seasonalYearReview(now: Date? = nil) -> YearReview? {
        guard data.hasLoadedSnapshot, !data.isLoadFailing,
            let year = buildYearReview.seasonYear(now: now ?? today)
        else { return nil }
        return buildYearReview.execute(
            year: year, gifts: data.gifts, people: data.people, selfPersonID: data.selfPersonID)
    }

    /// Opens the story on `review` as it is now; later changes to the journal do not move its pages.
    func openYearReview(_ review: YearReview, now: Date = Date()) {
        let currentYear = buildInsights.calendar.component(.year, from: now)
        router.presentYearReview(review, isCurrentYear: review.year == currentYear)
    }
}
