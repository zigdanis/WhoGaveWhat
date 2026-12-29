import Foundation
import Testing

@testable import WhoGaveWhat

private let day: TimeInterval = 86_400

private var utcCalendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

/// Noon UTC on 1 November 2026 plus `days`.
private func date(_ days: Double = 0) -> Date {
    Date(timeIntervalSince1970: 1_793_534_400).addingTimeInterval(days * day)
}

/// A state on its third day of use with no request yet.
private func thirdDayState() -> ReviewPromptState {
    ReviewPromptState(activeDays: 3, lastActiveDay: "2026-11-01", firstActiveDate: date(-2))
}

struct ReviewPromptPolicyTests {
    let policy = ReviewPromptPolicy()

    @Test func countsEachCalendarDayOnce() {
        var state = ReviewPromptState()
        state = policy.recordingActiveDay(state, now: date(), calendar: utcCalendar)
        state = policy.recordingActiveDay(state, now: date(0.4), calendar: utcCalendar)
        #expect(state.activeDays == 1)
        #expect(state.firstActiveDate == date())
        #expect(state.lastActiveDay == "2026-11-01")

        state = policy.recordingActiveDay(state, now: date(1), calendar: utcCalendar)
        state = policy.recordingActiveDay(state, now: date(5), calendar: utcCalendar)
        #expect(state.activeDays == 3)
        #expect(state.firstActiveDate == date())
        #expect(policy.daysSinceFirstActive(state, now: date(5), calendar: utcCalendar) == 5)
    }

    @Test func asksFromTheThirdDayWithEnoughGiftsAndPeople() {
        var early = thirdDayState()
        early.activeDays = 2
        #expect(!policy.shouldRequest(early, now: date(), version: "1.1", giftsCount: 10, peopleCount: 4))
        #expect(policy.shouldRequest(thirdDayState(), now: date(), version: "1.1", giftsCount: 5, peopleCount: 2))
        #expect(!policy.shouldRequest(thirdDayState(), now: date(), version: "1.1", giftsCount: 4, peopleCount: 2))
        #expect(!policy.shouldRequest(thirdDayState(), now: date(), version: "1.1", giftsCount: 5, peopleCount: 1))
    }

    @Test func recordingARequestResetsTheEngagementSinceIt() {
        var state = thirdDayState()
        state.giftsCreatedSinceRequest = 4
        state.activeDaysSinceRequest = 3
        state.requestDates = [date(-400), date(-200)]
        state.requestCount = 2
        state = policy.recordingRequest(state, now: date(), version: "1.1")
        #expect(state.requestDates == [date(-200), date()])
        #expect(state.requestCount == 3)
        #expect(state.lastRequestVersion == "1.1")
        #expect(state.giftsCreatedSinceRequest == 0)
        #expect(state.activeDaysSinceRequest == 0)
    }

    @Test func asksAgainOnlyForANewVersionAfterTheCooldownAndNewUse() {
        let asked = policy.recordingRequest(thirdDayState(), now: date(), version: "1.1")
        var later = asked
        later.giftsCreatedSinceRequest = 3
        later.activeDaysSinceRequest = 2

        #expect(!policy.shouldRequest(later, now: date(200), version: "1.1", giftsCount: 20, peopleCount: 5))
        #expect(!policy.shouldRequest(later, now: date(119), version: "1.2", giftsCount: 20, peopleCount: 5))
        #expect(policy.shouldRequest(later, now: date(120), version: "1.2", giftsCount: 20, peopleCount: 5))

        var fewGifts = later
        fewGifts.giftsCreatedSinceRequest = 2
        #expect(!policy.shouldRequest(fewGifts, now: date(200), version: "1.2", giftsCount: 20, peopleCount: 5))
        var fewDays = later
        fewDays.activeDaysSinceRequest = 1
        #expect(!policy.shouldRequest(fewDays, now: date(200), version: "1.2", giftsCount: 20, peopleCount: 5))
    }

    @Test func asksAtMostThreeTimesInAYear() {
        var state = thirdDayState()
        state.requestDates = [date(-360), date(-240), date(-121)]
        state.lastRequestVersion = "1.3"
        state.giftsCreatedSinceRequest = 5
        state.activeDaysSinceRequest = 5
        #expect(!policy.shouldRequest(state, now: date(), version: "1.4", giftsCount: 20, peopleCount: 5))

        state.requestDates[0] = date(-366)
        #expect(policy.shouldRequest(state, now: date(), version: "1.4", giftsCount: 20, peopleCount: 5))
    }
}

@MainActor
struct ReviewPromptUseCaseTests {
    private func makeUseCase(
        state: ReviewPromptState = thirdDayState(), isEnabled: Bool = true
    ) -> (ReviewPromptUseCase, TestPreferencesGateway) {
        let preferences = TestPreferencesGateway()
        preferences.reviewPromptState = state
        let useCase = ReviewPromptUseCase(
            preferences: preferences, version: "1.1", isEnabled: isEnabled, now: { date() }, calendar: utcCalendar)
        return (useCase, preferences)
    }

    @Test func asksAndRecordsTheRequest() {
        let (useCase, preferences) = makeUseCase()
        useCase.newGiftSaved(giftsCount: 5, peopleCount: 2)
        #expect(useCase.isRequestPending)
        #expect(preferences.reviewPromptState.giftsCreatedSinceRequest == 1)

        let event = useCase.requestPresented(giftsCount: 5, peopleCount: 2)
        #expect(
            event == .reviewPromptRequested(activeDays: 3, daysSinceFirstLaunch: 2, giftsCount: 5, peopleCount: 2, requestNumber: 1))
        #expect(preferences.reviewPromptState.lastRequestVersion == "1.1")
    }

    @Test func anEarlyDayDoesNotAsk() {
        var early = thirdDayState()
        early.activeDays = 2
        let (useCase, _) = makeUseCase(state: early)
        useCase.newGiftSaved(giftsCount: 5, peopleCount: 2)
        #expect(!useCase.isRequestPending)
    }

    @Test func aSetbackWaitsForTheNextSession() {
        let (useCase, _) = makeUseCase()
        useCase.noteSetback()
        useCase.newGiftSaved(giftsCount: 5, peopleCount: 2)
        #expect(!useCase.isRequestPending)
        useCase.appEnteredBackground()
        useCase.newGiftSaved(giftsCount: 6, peopleCount: 2)
        #expect(useCase.isRequestPending)
    }

    @Test func aSetbackCancelsTheWaitingRequest() {
        let (useCase, _) = makeUseCase()
        useCase.newGiftSaved(giftsCount: 5, peopleCount: 2)
        #expect(useCase.isRequestPending)
        useCase.noteSetback()
        #expect(!useCase.isRequestPending)
    }

    @Test func leavingTheAppCancelsTheWaitingRequest() {
        let (useCase, _) = makeUseCase()
        useCase.newGiftSaved(giftsCount: 5, peopleCount: 2)
        #expect(useCase.isRequestPending)
        useCase.appEnteredBackground()
        #expect(!useCase.isRequestPending)
    }

    @Test func aSkippedRequestLetsALaterGiftAskInTheSameSession() {
        let (useCase, preferences) = makeUseCase()
        useCase.newGiftSaved(giftsCount: 5, peopleCount: 2)
        useCase.requestSkipped()
        #expect(!useCase.isRequestPending)
        #expect(preferences.reviewPromptState.requestCount == 0)
        useCase.newGiftSaved(giftsCount: 6, peopleCount: 2)
        #expect(useCase.isRequestPending)
    }

    @Test func presentingWithNothingWaitingRecordsNothing() {
        let (useCase, preferences) = makeUseCase()
        #expect(useCase.requestPresented(giftsCount: 5, peopleCount: 2) == nil)
        #expect(preferences.reviewPromptState == thirdDayState())
        // It does not use up the session's request either.
        useCase.newGiftSaved(giftsCount: 5, peopleCount: 2)
        #expect(useCase.isRequestPending)
    }

    @Test func aPresentedRequestDoesNotRepeatInTheSession() {
        let (useCase, preferences) = makeUseCase()
        useCase.newGiftSaved(giftsCount: 5, peopleCount: 2)
        #expect(useCase.requestPresented(giftsCount: 5, peopleCount: 2) != nil)
        #expect(!useCase.isRequestPending)

        // The stored rules would allow another request here, so only the session holds it back.
        preferences.reviewPromptState = thirdDayState()
        useCase.newGiftSaved(giftsCount: 6, peopleCount: 2)
        #expect(!useCase.isRequestPending)
        useCase.appEnteredBackground()
        useCase.newGiftSaved(giftsCount: 7, peopleCount: 2)
        #expect(useCase.isRequestPending)
    }

    @Test func aSessionPastMidnightCountsTheNewDayBeforeDeciding() {
        var state = thirdDayState()
        state.activeDays = 2
        state.lastActiveDay = "2026-10-31"
        let (useCase, preferences) = makeUseCase(state: state)
        useCase.newGiftSaved(giftsCount: 5, peopleCount: 2)
        #expect(useCase.isRequestPending)
        #expect(preferences.reviewPromptState.activeDays == 3)
    }

    @Test func aDisabledLaunchStillCountsGiftsButNeverAsks() {
        let (useCase, preferences) = makeUseCase(isEnabled: false)
        useCase.newGiftSaved(giftsCount: 5, peopleCount: 2)
        #expect(!useCase.isRequestPending)
        #expect(preferences.reviewPromptState.giftsCreatedSinceRequest == 1)
    }

    @Test func comingToTheForegroundCountsTheDay() {
        var state = thirdDayState()
        state.activeDays = 2
        state.lastActiveDay = "2026-10-31"
        let (useCase, preferences) = makeUseCase(state: state)
        useCase.appBecameActive()
        useCase.appBecameActive()
        #expect(preferences.reviewPromptState.activeDays == 3)
        useCase.newGiftSaved(giftsCount: 5, peopleCount: 2)
        #expect(useCase.isRequestPending)
    }
}

@MainActor
struct ReviewPromptCompositionTests {
    private func makeComposition(
        state: ReviewPromptState = thirdDayState(),
        launchEnvironment: [String: String] = [:],
        analytics: AnalyticsGateway = NoopAnalyticsGateway()
    ) throws -> (AppComposition, TestPreferencesGateway) {
        let preferences = TestPreferencesGateway()
        preferences.selfPersonID = SwiftDataStore.seedSelfPersonID
        preferences.reviewPromptState = state
        let composition = AppComposition(
            store: try SwiftDataStore(inMemory: true, seed: true),
            preferences: preferences,
            intelligence: TestIntelligenceGateway(),
            launchEnvironment: launchEnvironment,
            analytics: analytics)
        return (composition, preferences)
    }

    private var newGift: SaveGiftInput {
        makeGiftInput(name: "Book set", fromID: "maria", toID: "anton")
    }

    /// A composition on screen at Home with a request waiting to be shown.
    private func makePendingComposition(
        analytics: AnalyticsGateway = NoopAnalyticsGateway()
    ) throws -> (AppComposition, TestPreferencesGateway) {
        let (composition, preferences) = try makeComposition(analytics: analytics)
        composition.sceneBecameActive()
        try #require(composition.saveGift(newGift) == .saved)
        try #require(composition.reviewPrompt.isRequestPending)
        return (composition, preferences)
    }

    @Test func aNewGiftOnTheThirdDayIsPresentedOnHomeOnce() async throws {
        let analytics = RecordingAnalyticsGateway()
        let (composition, preferences) = try makePendingComposition(analytics: analytics)

        var presentations = 0
        await composition.presentPendingReviewRequest(pause: {}) {
            presentations += 1
            // The request is recorded only after it was made.
            #expect(composition.reviewPrompt.isRequestPending)
            #expect(preferences.reviewPromptState.requestCount == 0)
        }
        #expect(presentations == 1)
        #expect(!composition.reviewPrompt.isRequestPending)
        #expect(analytics.eventNames.last == "review_prompt_requested")
        #expect(preferences.reviewPromptState.requestCount == 1)

        #expect(composition.saveGift(newGift) == .saved)
        #expect(!composition.reviewPrompt.isRequestPending)
    }

    @Test func nothingPendingReturnsWithoutPresenting() async throws {
        let (composition, preferences) = try makeComposition()
        composition.sceneBecameActive()
        await composition.presentPendingReviewRequest(
            pause: { Issue.record("Nothing to wait for") }, present: { Issue.record("Nothing was pending") })
        #expect(preferences.reviewPromptState.requestCount == 0)
    }

    @Test(arguments: ["another tab", "gift sheet", "year review", "inactive scene"])
    func movingOnDuringThePauseSkipsTheMomentAndALaterGiftTriesAgain(_ reason: String) async throws {
        let analytics = RecordingAnalyticsGateway()
        let (composition, preferences) = try makePendingComposition(analytics: analytics)
        await composition.presentPendingReviewRequest(
            pause: {
                switch reason {
                case "another tab": composition.router.tab = .people
                case "gift sheet": composition.router.giftSheet = .create
                case "year review":
                    let review = BuildYearReviewUseCase().execute(
                        year: 2026, gifts: composition.data.gifts, people: composition.data.people, selfPersonID: nil,
                        now: Date(timeIntervalSince1970: 1_800_000_000))
                    #expect(review != nil, "The sample year has a review")
                    if let review { composition.router.presentYearReview(review, from: .home, isCurrentYear: false) }
                default: composition.sceneBecameInactive()
                }
            }, present: { Issue.record("The user has moved on") })
        #expect(!composition.reviewPrompt.isRequestPending)
        #expect(preferences.reviewPromptState.requestCount == 0)
        #expect(!analytics.eventNames.contains("review_prompt_requested"))

        #expect(composition.saveGift(newGift) == .saved)
        #expect(composition.reviewPrompt.isRequestPending)
    }

    @Test func cancellingDuringThePauseLeavesTheRequestPending() async throws {
        let (composition, preferences) = try makePendingComposition()
        await Task {
            await composition.presentPendingReviewRequest(
                pause: { withUnsafeCurrentTask { $0?.cancel() } }, present: { Issue.record("The wait was cancelled") })
        }.value
        #expect(composition.reviewPrompt.isRequestPending)
        #expect(preferences.reviewPromptState.requestCount == 0)
    }

    @Test func anotherWindowTakingTheMomentDuringThePausePresentsOnce() async throws {
        let (composition, preferences) = try makePendingComposition()
        var otherWindowPresentations = 0
        await composition.presentPendingReviewRequest(
            pause: {
                await composition.presentPendingReviewRequest(pause: {}, present: { otherWindowPresentations += 1 })
            }, present: { Issue.record("The other window has asked already") })
        #expect(otherWindowPresentations == 1)
        #expect(preferences.reviewPromptState.requestCount == 1)
    }

    @Test func editsDoNotAsk() throws {
        let (composition, preferences) = try makeComposition()
        let existing = try #require(composition.data.gifts.first)
        var edit = newGift
        edit.editingGiftID = existing.id
        edit.createdAt = existing.createdAt
        #expect(composition.saveGift(edit) == .saved)
        #expect(!composition.reviewPrompt.isRequestPending)
        #expect(preferences.reviewPromptState.giftsCreatedSinceRequest == 0)
    }

    @Test func aDeletionWaitsForTheNextSession() throws {
        let (composition, _) = try makeComposition()
        let existing = try #require(composition.data.gifts.first)
        composition.deleteGift(id: existing.id, source: .home)
        #expect(composition.saveGift(newGift) == .saved)
        #expect(!composition.reviewPrompt.isRequestPending)

        composition.sceneEnteredBackground()
        #expect(!composition.isSceneActive)
        composition.sceneBecameActive()
        #expect(composition.isSceneActive)
        #expect(composition.saveGift(newGift) == .saved)
        #expect(composition.reviewPrompt.isRequestPending)

        composition.sceneBecameInactive()
        #expect(!composition.isSceneActive)
    }

    @Test func verificationLaunchesAskOnlyWhenReady() throws {
        let (silent, _) = try makeComposition(launchEnvironment: ["KS_TAB": "home"])
        #expect(silent.saveGift(newGift) == .saved)
        #expect(!silent.reviewPrompt.isRequestPending)

        let (ready, preferences) = try makeComposition(
            state: ReviewPromptState(), launchEnvironment: ["KS_REVIEW_PROMPT": "ready"])
        #expect(preferences.reviewPromptState.activeDays == 3)
        #expect(ready.saveGift(newGift) == .saved)
        #expect(ready.reviewPrompt.isRequestPending)
    }

    @Test func userDefaultsGatewayKeepsTheState() throws {
        let suite = "ReviewPromptTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let gateway = UserDefaultsPreferencesGateway(defaults: defaults)
        #expect(gateway.reviewPromptState == ReviewPromptState())

        let state = ReviewPromptPolicy().recordingRequest(thirdDayState(), now: date(), version: "1.1")
        gateway.setReviewPromptState(state)
        #expect(UserDefaultsPreferencesGateway(defaults: defaults).reviewPromptState == state)
    }
}
