import Testing
@testable import WhoGaveWhat

struct YearReviewProgressTests {
    private typealias Settings = YearReviewProgress.Settings
    private let standard = Settings()
    private let reduceMotion = Settings(reduceMotion: true)
    private let voiceOver = Settings(isVoiceOverOn: true)

    /// Three pages: the overview, received and given (which has no celebration) and Share.
    private var progress = YearReviewProgress(
        review: YearReview(
            year: 2026, giftCount: 3, peopleCount: 2, directions: .init(receivedCount: 2, givenCount: 1),
            topGivers: [], topRecipients: [], closestPerson: nil, busiestMonth: nil, icons: []))

    @Test mutating func theGiftBoxOpensOntoTheFirstCelebration() {
        #expect(!progress.isOpen(standard))
        #expect(progress.celebration(standard) == nil)
        expectArrival(standard, taps: false)

        progress.unwrap()
        #expect(progress.isOpen(standard))
        #expect(progress.celebration(standard) == .fireworks(rockets: 4))
        expectArrival(standard, taps: false)
    }

    @Test func aSkippedGiftBoxStaysOpenedOnceThePageArrived() {
        for settings in [reduceMotion, voiceOver] {
            var progress = self.progress
            #expect(progress.isOpen(settings))
            #expect(!progress.isOpen(standard))
            _ = progress.arrive(settings)
            #expect(progress.isOpen(standard))
        }
    }

    @Test mutating func reduceMotionGivesATapInsteadOfACelebration() {
        #expect(progress.celebration(reduceMotion) == nil)
        expectArrival(reduceMotion, taps: true)
        #expect(progress.celebration(voiceOver) != nil)
        expectArrival(voiceOver, taps: false)
    }

    @Test mutating func nextStopsAtTheLastPage() {
        progress.unwrap()
        #expect(progress.pages == [.overview, .directions, .share])
        let reachedDirections = progress.showNext()
        #expect(reachedDirections)
        #expect(progress.page == .directions)
        #expect(progress.index == 1)
        #expect(progress.celebration(standard) == nil)
        expectArrival(standard, taps: true)

        let reachedShare = progress.showNext()
        #expect(reachedShare)
        let wentPastShare = progress.showNext()
        #expect(!wentPastShare)
        #expect(progress.page == .share)
    }

    @Test mutating func aStoppedCelebrationReturnsOnlyAfterThePageIsTurned() {
        progress.unwrap()
        progress.stopCelebration()
        #expect(progress.celebration(standard) == nil)
        expectArrival(standard, taps: false)
        #expect(progress.celebration(standard) == nil)

        // A swipe taken back before the other page arrived does not count as a turn.
        progress.page = .directions
        progress.page = .overview
        #expect(progress.celebration(standard) == nil)

        progress.page = .share
        expectArrival(standard, taps: false)
        #expect(progress.celebration(standard) == .fireworks(rockets: 7))
        progress.page = .overview
        #expect(progress.celebration(standard) == .fireworks(rockets: 4))
    }

    @Test mutating func leavingTheAppDuringTheGiftBoxKeepsTheFirstPageQuiet() {
        progress.stopCelebration()
        progress.unwrap()
        #expect(progress.isOpen(standard))
        #expect(progress.celebration(standard) == nil)
        expectArrival(standard, taps: false)
        expectArrival(reduceMotion, taps: false)
    }

    @Test mutating func closingKeepsTheGiftBoxShut() {
        progress.close()
        progress.unwrap()
        #expect(progress.isClosing)
        #expect(!progress.isOpen(standard))
        expectArrival(reduceMotion, taps: false)
        #expect(!progress.isOpen(standard))
    }

    @Test mutating func closingEndsTheCelebration() {
        progress.unwrap()
        progress.close()
        #expect(progress.isOpen(standard))
        #expect(progress.celebration(standard) == nil)
        // A swipe that settles while the story closes sets nothing off either.
        progress.page = .share
        #expect(progress.celebration(standard) == nil)
        progress.page = .directions
        expectArrival(standard, taps: false)
    }

    private mutating func expectArrival(
        _ settings: Settings, taps: Bool, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let isTapped = progress.arrive(settings)
        #expect(isTapped == taps, sourceLocation: sourceLocation)
    }
}
