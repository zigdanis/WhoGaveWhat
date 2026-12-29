import Foundation
import Testing
import UIKit

@testable import WhoGaveWhat

private let calendar = Calendar.current
private let me = Person(id: "me", name: "Me", colorHex: 0x112233)
private let alice = Person(id: "alice", name: "Alice", colorHex: 0x223344)
private let bob = Person(id: "bob", name: "Bob", colorHex: 0x334455)
private let everyone = [me, bob, alice]

private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
    calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12))!
}

private func gift(
    _ id: String, from giver: Person, to recipient: Person, on date: Date, occasion: String = "", icon: String = "🎁"
) -> Gift {
    Gift(
        id: id, emoji: icon, name: id, giverID: giver.id, recipientID: recipient.id, paidByYou: false,
        occasion: occasion, date: date, value: 777, currency: .usd, createdAt: date)
}

struct BuildYearReviewTests {
    private let useCase = BuildYearReviewUseCase()
    private let december = day(2026, 12, 1)

    private func review(
        _ gifts: [Gift], year: Int = 2026, viewpoint: Person? = nil, now: Date? = nil
    ) -> YearReview? {
        useCase.execute(
            year: year, gifts: gifts, people: everyone, selfPersonID: viewpoint?.id, now: now ?? december)
    }

    /// One gift in each of `count` months, all different, so nothing repeats.
    private func scattered(_ count: Int, year: Int = 2026) -> [Gift] {
        (1...count).map { gift("s\($0)", from: alice, to: bob, on: day(year, $0, 10)) }
    }

    // MARK: Availability

    @Test func needsThreeGiftsInThatYear() {
        #expect(review(scattered(2) + scattered(3, year: 2025)) == nil)
        #expect(review(scattered(3))?.giftCount == 3)
    }

    @Test func theCurrentYearOpensOnTheFirstOfDecember() {
        #expect(review(scattered(3), now: day(2026, 11, 30)) == nil)
        #expect(review(scattered(3), now: calendar.startOfDay(for: december)) != nil)
        #expect(review(scattered(3), now: day(2026, 12, 31)) != nil)
    }

    @Test func pastYearsAreAlwaysOpenAndFutureOnesNever() {
        #expect(review(scattered(3, year: 2024), year: 2024, now: day(2026, 6, 1)) != nil)
        #expect(review(scattered(3, year: 2027), year: 2027, now: day(2026, 12, 31)) == nil)
    }

    @Test func seasonRunsFromDecemberThroughJanuary() {
        #expect(useCase.seasonYear(now: day(2026, 11, 30)) == nil)
        #expect(useCase.seasonYear(now: day(2026, 12, 1)) == 2026)
        #expect(useCase.seasonYear(now: day(2027, 1, 31)) == 2026)
        #expect(useCase.seasonYear(now: day(2027, 2, 1)) == nil)
    }

    // MARK: Contents

    @Test func countsAgreeWithInsights() throws {
        let gifts = [
            gift("1", from: alice, to: me, on: day(2026, 1, 1)),
            gift("2", from: me, to: bob, on: day(2026, 12, 31)),
            gift("3", from: bob, to: me, on: day(2026, 5, 5)),
            gift("4", from: alice, to: bob, on: day(2026, 5, 6)),
            gift("old", from: alice, to: me, on: day(2025, 12, 31))
        ]
        let review = try #require(review(gifts, viewpoint: me))
        let summary = useCase.insights.summary(gifts: gifts, relativeTo: me.id, year: 2026)

        #expect(review.giftCount == summary.giftCount)
        #expect(review.directions?.receivedCount == summary.receivedCount)
        #expect(review.directions?.givenCount == summary.givenCount)
        #expect(review.directions == .init(receivedCount: 2, givenCount: 1))
        #expect(review.peopleCount == 3)
    }

    @Test func viewpointPicksThePersonSharedWithMostInBothDirections() throws {
        let gifts = [
            gift("1", from: alice, to: me, on: day(2026, 1, 1)),
            gift("2", from: me, to: alice, on: day(2026, 2, 1)),
            gift("3", from: bob, to: alice, on: day(2026, 3, 1)),
            gift("4", from: bob, to: alice, on: day(2026, 4, 1)),
            gift("5", from: bob, to: me, on: day(2026, 5, 1))
        ]
        #expect(review(gifts, viewpoint: me)?.topPerson == .init(person: alice, giftCount: 2, role: .sharedMost))

        let withoutViewpoint = try #require(review(gifts))
        #expect(withoutViewpoint.directions == nil)
        #expect(withoutViewpoint.topPerson == .init(person: bob, giftCount: 3, role: .gaveMost))
    }

    @Test func aViewpointThatNoLongerExistsCountsAsNone() throws {
        let stranger = Person(id: "gone", name: "Gone", colorHex: 0)
        let review = try #require(review(scattered(3), viewpoint: stranger))
        #expect(review.directions == nil)
        #expect(review.topPerson?.role == .gaveMost)
    }

    @Test func tiesAreSettledTheSameWayWhateverTheOrder() throws {
        let gifts = [
            gift("1", from: bob, to: me, on: day(2026, 3, 1), occasion: "Wedding", icon: "📚"),
            gift("2", from: bob, to: me, on: day(2026, 3, 2), occasion: "Wedding", icon: "📚"),
            gift("3", from: alice, to: me, on: day(2026, 8, 1), occasion: "Birthday", icon: "🍷"),
            gift("4", from: alice, to: me, on: day(2026, 8, 2), occasion: "Birthday", icon: "🍷"),
            gift("5", from: me, to: bob, on: day(2026, 9, 1), occasion: "A party", icon: "🧦⚽️"),
            gift("6", from: me, to: alice, on: day(2026, 10, 1), occasion: "A party", icon: "🎁")
        ]
        for order in [gifts, gifts.reversed()] {
            let review = try #require(review(order, viewpoint: me))
            #expect(review.topPerson?.person == alice)
            #expect(review.busiestMonth?.start == calendar.startOfDay(for: day(2026, 8, 1)))
            #expect(review.topOccasion == .init(name: "Birthday", giftCount: 2))
            #expect(review.icons == ["🍷", "📚", "🎁", "🧦⚽️"])
        }
    }

    @Test func occasionSkipsTheFallbackAndKeepsCustomOnes() {
        let dates = (1...5).map { day(2026, $0, 1) }
        func gifts(_ occasions: [String]) -> [Gift] {
            zip(occasions, dates).map { gift("\($1)", from: alice, to: bob, on: $1, occasion: $0) }
        }
        #expect(review(gifts(["Just because", "Just because", "Just because", ""]))?.topOccasion == nil)
        let custom = review(gifts(["Just because", "Just because", "Just because", "Name day", "Name day"]))?.topOccasion
        #expect(custom == .init(name: "Name day", giftCount: 2))
        #expect(custom?.isBuiltIn == false)
    }

    @Test func iconsAreLimited() {
        let icons = ["🍎", "🍐", "🍊", "🍋", "🍌", "🍉", "🍇", "🍓", "🫐", "🍈", "🍒", "🍑", "🥭", "🍍"]
        let gifts = icons.enumerated().map { gift("\($0)", from: alice, to: bob, on: day(2026, 1, $0 + 1), icon: $1) }
        #expect(review(gifts)?.icons.count == 12)
    }

    // MARK: Pages

    @Test func highlightsWithOneGiftGetNoPage() throws {
        let gifts = [
            gift("1", from: alice, to: bob, on: day(2026, 1, 1), occasion: "Birthday"),
            gift("2", from: bob, to: me, on: day(2026, 2, 1), occasion: "Wedding"),
            gift("3", from: me, to: alice, on: day(2026, 3, 1))
        ]
        let review = try #require(review(gifts))
        #expect(review.topPerson == nil)
        #expect(review.busiestMonth == nil)
        #expect(review.topOccasion == nil)
        #expect(YearReviewPage.pages(for: review) == [.overview, .share])
    }

    @Test func aFullYearHasEveryPageInOrder() throws {
        let gifts = (1...3).map { gift("\($0)", from: alice, to: me, on: day(2026, 5, $0), occasion: "Birthday") }
        #expect(
            YearReviewPage.pages(for: try #require(review(gifts, viewpoint: me)))
                == [.overview, .directions, .topPerson, .busiestMonth, .topOccasion, .share])
        // Bob took no part, so two zeros would say nothing.
        #expect(
            YearReviewPage.pages(for: try #require(review(gifts, viewpoint: bob)))
                == [.overview, .busiestMonth, .topOccasion, .share])
    }
}

@MainActor
struct YearReviewShareTests {
    private func review(occasion: String) throws -> YearReview {
        let gifts = (1...3).map { gift("Ring \($0)", from: alice, to: me, on: day(2026, 5, $0), occasion: occasion) }
        return try #require(
            BuildYearReviewUseCase().execute(
                year: 2026, gifts: gifts, people: everyone, selfPersonID: me.id, now: day(2026, 12, 1)))
    }

    @Test func thePictureLeavesOutTypedOccasionsAndNames() throws {
        let custom = YearReviewShareContent(review: try review(occasion: "Alice's secret party"))
        #expect(custom.topOccasion == nil)
        #expect(!String(describing: custom).contains("Alice"))
        #expect(!String(describing: custom).contains("777"))

        let builtIn = YearReviewShareContent(review: try review(occasion: "Birthday"))
        #expect(builtIn.topOccasion == String(localized: "Birthday"))
    }

    @Test func thePictureKeepsOnlyEmojiIcons() throws {
        let icons = ["Alice", "李", "🧦⚽️", "🍷"]
        let gifts = icons.enumerated().map {
            gift("\($0)", from: alice, to: me, on: day(2026, 5, 9 - $0), icon: $1)
        }
        let review = try #require(
            BuildYearReviewUseCase().execute(
                year: 2026, gifts: gifts, people: everyone, selfPersonID: nil, now: day(2026, 12, 1)))
        #expect(YearReviewShareContent(review: review).icons == ["🧦⚽️", "🍷"])
    }

    @Test func monthStandsAsAHeadline() throws {
        let month = try #require(try review(occasion: "").busiestMonth)
        #expect(month.title(locale: Locale(identifier: "ru_RU")) == "Май")
        #expect(month.title(locale: Locale(identifier: "en_US")) == "May")
    }

    @Test func writesAPictureOfTheFixedSizeAndReportsAFailedWrite() throws {
        let content = YearReviewShareContent(review: try review(occasion: "Birthday"))
        let directory = URL.temporaryDirectory.appending(path: UUID().uuidString)
        #expect(throws: (any Error).self) { try YearReviewShareImage.write(content, to: directory) }

        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try YearReviewShareImage.write(content, to: directory)
        let image = try #require(UIImage(data: Data(contentsOf: url))?.cgImage)
        #expect(image.width == 1080)
        #expect(image.height == 1350)
    }
}

@MainActor
struct YearReviewCompositionTests {
    private let december = day(2026, 12, 20)

    private func makeComposition(
        preferences: TestPreferencesGateway? = nil,
        analytics: AnalyticsGateway = NoopAnalyticsGateway(),
        launchEnvironment: [String: String] = [:]
    ) throws -> AppComposition {
        // The sample journal has twelve gifts in 2026.
        AppComposition(
            store: try SwiftDataStore(inMemory: true, seed: true), preferences: preferences ?? TestPreferencesGateway(),
            intelligence: TestIntelligenceGateway(), launchEnvironment: launchEnvironment, analytics: analytics)
    }

    @Test func homeOffersTheReviewOnlyInSeason() throws {
        let composition = try makeComposition()
        #expect(composition.homeYearReview(now: december)?.year == 2026)
        #expect(composition.homeYearReview(now: day(2027, 1, 15))?.year == 2026)
        #expect(composition.homeYearReview(now: day(2027, 2, 1)) == nil)
        #expect(composition.yearReview(for: 2026, now: day(2027, 2, 1)) != nil)
    }

    @Test func anAppLeftOpenOffersTheReviewOnceDecemberBegins() throws {
        let composition = try makeComposition()
        composition.refreshToday(now: day(2026, 11, 30))
        #expect(composition.homeYearReview() == nil)
        composition.refreshToday(now: day(2026, 12, 1))
        #expect(composition.homeYearReview()?.year == 2026)
        #expect(composition.yearReview(for: 2026) != nil)
        composition.refreshToday(now: day(2027, 2, 1))
        #expect(composition.homeYearReview() == nil)
    }

    @Test func notNowHidesThatYearOnHomeForGoodAndLeavesInsights() throws {
        let preferences = TestPreferencesGateway()
        let analytics = RecordingAnalyticsGateway()
        let composition = try makeComposition(preferences: preferences, analytics: analytics)
        composition.dismissHomeYearReview(year: 2026)
        composition.dismissHomeYearReview(year: 2026)

        #expect(analytics.events == [.yearReviewDismissed])
        #expect(composition.homeYearReview(now: december) == nil)
        #expect(composition.yearReview(for: 2026, now: december) != nil)
        #expect(try makeComposition(preferences: preferences).homeYearReview(now: december) == nil)

        preferences.setDismissedYearReviews([2025])
        #expect(try makeComposition(preferences: preferences).homeYearReview(now: december) != nil)
    }

    @Test func dismissedYearsSurviveInUserDefaults() {
        let suiteName = "YearReviewTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        #expect(UserDefaultsPreferencesGateway(defaults: defaults).dismissedYearReviews.isEmpty)
        UserDefaultsPreferencesGateway(defaults: defaults).setDismissedYearReviews([2025, 2026])
        #expect(UserDefaultsPreferencesGateway(defaults: defaults).dismissedYearReviews == [2025, 2026])
    }

    @Test func openingIsTrackedOnceKeepsItsSnapshotAndTheHomeCard() throws {
        let analytics = RecordingAnalyticsGateway()
        let composition = try makeComposition(analytics: analytics)
        let review = try #require(composition.homeYearReview(now: december))

        composition.openYearReview(review, from: .home, now: december)
        composition.openYearReview(review, from: .insights, now: december)
        #expect(analytics.events == [.yearReviewOpened(source: .home, isCurrentYear: true, giftsCount: 12)])

        composition.deleteGift(id: "g1", source: .home)
        #expect(composition.router.yearReview == review)

        composition.router.dismissYearReview()
        #expect(composition.router.yearReview == nil)
        let updated = try #require(composition.homeYearReview(now: december))
        #expect(updated.giftCount == 11)

        composition.openYearReview(updated, from: .insights, now: day(2027, 1, 5))
        #expect(analytics.events.last == .yearReviewOpened(source: .insights, isCurrentYear: false, giftsCount: 11))
    }

    @Test func nothingIsOfferedWhileLoadingFails() throws {
        let composition = try makeComposition()
        composition.data.noteLoadFailed()
        #expect(composition.homeYearReview(now: december) == nil)
        #expect(composition.yearReview(for: 2026, now: december) == nil)
    }
}
