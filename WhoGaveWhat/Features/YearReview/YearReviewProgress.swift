/// How far the year review has come: the gift box, the page on screen and what greets it.
struct YearReviewProgress {
    /// The accessibility settings the story follows, which can change while it is open.
    struct Settings {
        var reduceMotion = false
        var isVoiceOverOn = false
    }

    let pages: [YearReviewPage]
    var page = YearReviewPage.overview
    private(set) var isClosing = false
    private let review: YearReview
    private var isUnwrapped = false
    /// The page whose celebration Share, Close or the background ended; turning the page allows the next one.
    private var stoppedPage: YearReviewPage?

    init(review: YearReview) {
        self.review = review
        pages = YearReviewPage.pages(for: review)
    }

    var index: Int { pages.firstIndex(of: page) ?? 0 }

    /// The gift box is all motion, so it is skipped with Reduce Motion and for VoiceOver.
    func isOpen(_ settings: Settings) -> Bool {
        isUnwrapped || settings.reduceMotion || settings.isVoiceOverOn
    }

    /// The celebration of the page on screen, unless it was stopped.
    func celebration(_ settings: Settings) -> YearReviewCelebration? {
        guard isOpen(settings), !isClosing, !settings.reduceMotion, stoppedPage != page else { return nil }
        return page.celebration(for: review)
    }

    /// Opens the gift box, unless the story is closing.
    mutating func unwrap() {
        guard !isClosing else { return }
        isUnwrapped = true
    }

    /// Notes that the page came forward. True when one soft tap should mark it: it has no celebration, or
    /// Reduce Motion is on.
    mutating func arrive(_ settings: Settings) -> Bool {
        guard isOpen(settings), !isClosing else { return false }
        // Turning off the setting that skipped the box must not bring it back.
        isUnwrapped = true
        if stoppedPage != page { stoppedPage = nil }
        return celebration(settings) == nil && stoppedPage == nil
    }

    /// Ends the page's celebration for good, or keeps it from starting, until the page is turned.
    mutating func stopCelebration() {
        stoppedPage = page
    }

    mutating func close() {
        isClosing = true
        stopCelebration()
    }

    /// Turns to the next page. False when this is the last one.
    mutating func showNext() -> Bool {
        guard pages.indices.contains(index + 1) else { return false }
        page = pages[index + 1]
        return true
    }
}
