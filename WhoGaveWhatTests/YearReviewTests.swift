import Foundation
import SwiftUI
import Testing
import UIKit
import Vortex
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
    private func review(_ gifts: [Gift], viewpoint: Person? = nil) -> YearReview? {
        useCase.execute(year: 2026, gifts: gifts, people: everyone, selfPersonID: viewpoint?.id)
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
        #expect(review(gifts, viewpoint: me)?.closestPerson == .init(person: alice, giftCount: 2))

        let withoutViewpoint = try #require(review(gifts))
        #expect(withoutViewpoint.directions == nil)
        #expect(withoutViewpoint.closestPerson == nil)
    }

    @Test func aViewpointThatNoLongerExistsCountsAsNone() throws {
        let stranger = Person(id: "gone", name: "Gone", colorHex: 0)
        let review = try #require(review(scattered(3), viewpoint: stranger))
        #expect(review.directions == nil)
        #expect(review.closestPerson == nil)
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
            #expect(review.closestPerson?.person == alice)
            #expect(review.topGivers.map(\.person) == [alice, bob, me])
            #expect(review.topRecipients.map(\.person) == [me, alice, bob])
            #expect(review.busiestMonth?.icons == ["🍷"])
            #expect(review.busiestMonth?.start == calendar.startOfDay(for: day(2026, 8, 1)))
            #expect(review.icons == ["🍷", "📚", "🎁", "🧦⚽️"])
        }
    }

    @Test func leadersCountEveryGiftWhoeverTheViewpointIs() throws {
        let gifts = [
            gift("1", from: alice, to: bob, on: day(2026, 1, 1)),
            gift("2", from: alice, to: bob, on: day(2026, 2, 1)),
            gift("3", from: alice, to: me, on: day(2026, 3, 1)),
            gift("4", from: bob, to: me, on: day(2026, 4, 1)),
            gift("old", from: bob, to: me, on: day(2025, 4, 1))
        ]
        for viewpoint in [nil, me, bob] {
            let review = try #require(review(gifts, viewpoint: viewpoint))
            #expect(review.topGivers == [.init(person: alice, giftCount: 3), .init(person: bob, giftCount: 1)])
            #expect(review.topRecipients == [.init(person: bob, giftCount: 2), .init(person: me, giftCount: 2)])
        }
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
        #expect(review.topGivers.isEmpty)
        #expect(review.topRecipients.isEmpty)
        #expect(review.closestPerson == nil)
        #expect(review.busiestMonth == nil)
        #expect(YearReviewPage.pages(for: review) == [.overview, .share])
    }

    @Test func oneReceivedGiftGetsNoReceivedAndGivenPage() throws {
        let gifts = [
            gift("1", from: alice, to: me, on: day(2026, 1, 1)),
            gift("2", from: alice, to: bob, on: day(2026, 2, 1)),
            gift("3", from: alice, to: bob, on: day(2026, 3, 1))
        ]
        #expect(!YearReviewPage.pages(for: try #require(review(gifts, viewpoint: me))).contains(.directions))
    }

    @Test func aFullYearHasEveryPageInOrder() throws {
        let gifts = (1...3).map { gift("\($0)", from: alice, to: me, on: day(2026, 5, $0), occasion: "Birthday") }
        #expect(
            YearReviewPage.pages(for: try #require(review(gifts, viewpoint: me)))
                == [.overview, .topGivers, .topRecipients, .directions, .closestPerson, .busiestMonth, .share])
        // Bob took no part, so two zeros would say nothing.
        #expect(
            YearReviewPage.pages(for: try #require(review(gifts, viewpoint: bob)))
                == [.overview, .topGivers, .topRecipients, .busiestMonth, .share])
    }
}

@MainActor
struct YearReviewCelebrationTests {
    @Test func everyRocketHasItsOwnBang() throws {
        for rockets in [1, 4, 7] {
            let fireworks = YearReviewCelebration.fireworks(rockets: rockets)
            let system = fireworks.makeSystem(in: EnvironmentValues())
            #expect(fireworks.bangs.count == rockets)
            #expect(system.emissionLimit == rockets)
            // A rocket bangs when it dies, and they leave one by one.
            #expect(fireworks.bangs.first == 1 / system.birthRate + system.lifespan)
            #expect(fireworks.length > (try #require(fireworks.bangs.last)))
        }
    }

    @Test func iconConfettiFliesOnlyTheGivenIcons() {
        let system = YearReviewCelebration.icons(["🧦", "🍷"]).makeSystem(in: EnvironmentValues())
        #expect(system.tags == ["🧦", "🍷"])
        #expect(system.birthRate == 0)
    }
}

@MainActor
struct YearReviewShareTests {
    private func review(occasion: String) throws -> YearReview {
        let gifts = (1...3).map { gift("Ring \($0)", from: alice, to: me, on: day(2026, 5, $0), occasion: occasion) }
        return try #require(
            BuildYearReviewUseCase().execute(
                year: 2026, gifts: gifts, people: everyone, selfPersonID: me.id))
    }

    @Test func thePictureLeavesOutNamesAmountsAndOccasions() throws {
        let custom = YearReviewShareContent(review: try review(occasion: "Alice's secret party"))
        #expect(!String(describing: custom).contains("Alice"))
        #expect(!String(describing: custom).contains("777"))
        #expect(!String(describing: custom).contains("party"))
    }

    @Test func thePictureKeepsOnlyEmojiIcons() throws {
        let icons = ["Alice", "李", "🧦⚽️", "🍷"]
        let gifts = icons.enumerated().map {
            gift("\($0)", from: alice, to: me, on: day(2026, 5, 9 - $0), icon: $1)
        }
        let review = try #require(
            BuildYearReviewUseCase().execute(
                year: 2026, gifts: gifts, people: everyone, selfPersonID: nil))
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
        analytics: AnalyticsGateway = NoopAnalyticsGateway()
    ) throws -> AppComposition {
        // The sample journal has twelve gifts in 2026.
        AppComposition(
            store: try SwiftDataStore(inMemory: true, seed: true), preferences: TestPreferencesGateway(),
            intelligence: TestIntelligenceGateway(), launchEnvironment: [:], analytics: analytics)
    }

    @Test func homeOffersTheReviewOnlyInSeason() throws {
        let composition = try makeComposition()
        #expect(composition.seasonalYearReview(now: december)?.year == 2026)
        #expect(composition.seasonalYearReview(now: day(2027, 1, 15))?.year == 2026)
        #expect(composition.seasonalYearReview(now: day(2027, 2, 1)) == nil)
    }

    @Test func anAppLeftOpenOffersTheReviewOnceDecemberBegins() throws {
        let composition = try makeComposition()
        composition.refreshToday(now: day(2026, 11, 30))
        #expect(composition.seasonalYearReview() == nil)
        composition.refreshToday(now: day(2026, 12, 1))
        #expect(composition.seasonalYearReview()?.year == 2026)
        composition.refreshToday(now: day(2027, 2, 1))
        #expect(composition.seasonalYearReview() == nil)
    }

    @Test func openingIsTrackedOnceAndKeepsItsSnapshot() throws {
        let analytics = RecordingAnalyticsGateway()
        let composition = try makeComposition(analytics: analytics)
        let review = try #require(composition.seasonalYearReview(now: december))

        composition.openYearReview(review, now: december)
        composition.openYearReview(review, now: december)
        #expect(analytics.events == [.yearReviewOpened(isCurrentYear: true, giftsCount: 12)])

        composition.deleteGift(id: "g1", source: .home)
        #expect(composition.router.yearReview == review)

        composition.router.dismissYearReview()
        #expect(composition.router.yearReview == nil)
        let updated = try #require(composition.seasonalYearReview(now: december))
        #expect(updated.giftCount == 11)

        composition.openYearReview(updated, now: day(2027, 1, 5))
        #expect(analytics.events.last == .yearReviewOpened(isCurrentYear: false, giftsCount: 11))
    }

    @Test func nothingIsOfferedWhileLoadingFails() throws {
        let composition = try makeComposition()
        composition.data.noteLoadFailed()
        #expect(composition.seasonalYearReview(now: december) == nil)
    }
}
