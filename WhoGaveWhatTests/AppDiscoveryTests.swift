import CoreSpotlight
import Foundation
import Testing

@testable import WhoGaveWhat

@MainActor
struct AppDiscoveryTests {
    @Test(arguments: ["Who Gave", "Кто Чё"])
    func launcherKeepsBothPublicNamesRegardlessOfLocalizedTitle(title: String) {
        let item = AppDiscoveryIndexer.makeItem(title: title)
        let attributes = item.attributeSet

        #expect(attributes.title == title)
        #expect(attributes.displayName == "Who Gave · Кто Чё")
        #expect(attributes.contentDescription == "Who Gave; Who Gave What; WhoGaveWhat; кто че; кто чё")
        for alias in ["Who Gave", "Who Gave What", "WhoGaveWhat", "кто че", "кто чё"] {
            #expect(attributes.alternateNames?.contains(alias) == true)
        }
        #expect(item.uniqueIdentifier == "pro.ziganshin.WhoGaveWhat.launch")
        #expect(item.domainIdentifier == "pro.ziganshin.WhoGaveWhat.app-discovery")
        #expect(item.expirationDate == .distantFuture)
    }

    @Test(arguments: ["en", "ru"])
    func spotlightDisplayNameResourceKeepsBothNames(language: String) throws {
        let path = try #require(Bundle.main.path(forResource: language, ofType: "lproj"))
        let bundle = try #require(Bundle(path: path))
        #expect(
            bundle.localizedString(forKey: "app-discovery.display-name", value: nil, table: nil)
                == "Who Gave · Кто Чё"
        )
    }

    @Test func launcherDoesNotIndexPrivateAppData() async throws {
        let recorder = AppDiscoveryIndexRecorder()
        let indexer = AppDiscoveryIndexer(indexItems: recorder.indexItems)

        await indexer.refresh()

        let items = try #require(recorder.attempts.first)
        #expect(items.count == 1)
        let attributes = try #require(items.first).attributeSet
        // The searchable description contains public app names only, never gift or person data.
        #expect(attributes.contentDescription == "Who Gave; Who Gave What; WhoGaveWhat; кто че; кто чё")
        #expect(attributes.textContent == nil)
        #expect(attributes.contentURL == nil)
        #expect(attributes.relatedUniqueIdentifier == nil)
        #expect(
            attributes.keywords == [
                "Who Gave", "Who Gave What", "WhoGaveWhat", "кто че", "кто чё",
                "who", "gave", "what", "кто", "че", "чё"
            ])
    }

    @Test func aLaterActivationRetriesAfterFailureAndRefreshesAfterSuccess() async {
        let recorder = AppDiscoveryIndexRecorder()
        recorder.failuresRemaining = 1
        let indexer = AppDiscoveryIndexer(indexItems: recorder.indexItems)

        await indexer.refresh()
        await indexer.refresh()
        await indexer.refresh()

        #expect(recorder.attempts.count == 3)
        #expect(recorder.failuresRemaining == 0)
        #expect(recorder.attempts.allSatisfy { $0.count == 1 })
        #expect(recorder.attempts.allSatisfy { $0.first?.uniqueIdentifier == AppDiscoveryIndexer.itemIdentifier })
    }

    @Test(.timeLimit(.minutes(1))) func overlappingRequestsCoalesceAndNextActivationStillRefreshes() async throws {
        let recorder = AppDiscoveryIndexRecorder()
        recorder.blocksNextRequest = true
        let indexer = AppDiscoveryIndexer(indexItems: recorder.indexItems)
        let firstRequest = Task { await indexer.refresh() }
        defer { recorder.releaseRequest() }
        try await recorder.waitUntilBlocked()

        // Bounded, because a request that waited for the blocked one would never return.
        var secondReturned = false
        Task {
            await indexer.refresh()
            secondReturned = true
        }
        for _ in 0..<500 where !secondReturned { try await Task.sleep(for: .milliseconds(10)) }
        #expect(secondReturned)
        #expect(recorder.attempts.count == 1)

        recorder.releaseRequest()
        await firstRequest.value
        await indexer.refresh()
        #expect(recorder.attempts.count == 2)
    }

    @Test func coldLaunchOpensHomeAndLaunchActivityKeepsIt() throws {
        let composition = try makeTestComposition()
        #expect(composition.router.tab == .home)
        #expect(composition.router.giftSheet == nil)

        #expect(composition.continueAppDiscovery(launcherActivity()))
        #expect(composition.router.tab == .home)
        #expect(composition.router.giftSheet == nil)
    }

    @Test func launchActivityPreservesWarmNavigationAndOpenGift() throws {
        let composition = try makeTestComposition()
        let router = composition.router
        router.selectTab(.people)
        router.presentEditGift(id: "g1")

        #expect(composition.continueAppDiscovery(launcherActivity()))
        #expect(router.tab == .people)
        #expect(router.giftSheet == .edit(giftID: "g1"))

        router.presentNewGift(from: .floatingButton)
        #expect(composition.continueAppDiscovery(launcherActivity()))
        #expect(router.giftSheet == .create)
    }

    @Test func rejectsUnrelatedMissingAndMalformedActivitiesWithoutChangingRoute() throws {
        let composition = try makeTestComposition()
        composition.router.selectTab(.people)
        composition.router.presentNewGift(from: .floatingButton)
        let unrelated = NSUserActivity(activityType: "pro.ziganshin.WhoGaveWhat.unrelated")
        unrelated.userInfo = [CSSearchableItemActivityIdentifier: AppDiscoveryIndexer.itemIdentifier]
        let missing = NSUserActivity(activityType: CSSearchableItemActionType)
        let wrongIdentifier = launcherActivity()
        wrongIdentifier.userInfo = [CSSearchableItemActivityIdentifier: "unknown"]
        let malformed = launcherActivity()
        malformed.userInfo = [CSSearchableItemActivityIdentifier: 42]

        for activity in [unrelated, missing, wrongIdentifier, malformed] {
            #expect(!composition.continueAppDiscovery(activity))
            #expect(composition.router.tab == .people)
            #expect(composition.router.giftSheet == .create)
        }
    }

    private func launcherActivity() -> NSUserActivity {
        let activity = NSUserActivity(activityType: CSSearchableItemActionType)
        activity.userInfo = [CSSearchableItemActivityIdentifier: AppDiscoveryIndexer.itemIdentifier]
        return activity
    }
}

@MainActor
private final class AppDiscoveryIndexRecorder {
    var attempts: [[CSSearchableItem]] = []
    var failuresRemaining = 0
    var blocksNextRequest = false
    private var blockedRequest: CheckedContinuation<Void, Never>?

    func indexItems(_ items: [CSSearchableItem]) async throws {
        attempts.append(items)
        if blocksNextRequest {
            blocksNextRequest = false
            await withCheckedContinuation { continuation in
                blockedRequest = continuation
            }
        }
        if failuresRemaining > 0 {
            failuresRemaining -= 1
            throw IndexingFailure.unavailable
        }
    }

    /// Polls, so the test's time limit can cancel the wait when no request ever comes.
    func waitUntilBlocked() async throws {
        while blockedRequest == nil { try await Task.sleep(for: .milliseconds(5)) }
    }

    func releaseRequest() {
        blockedRequest?.resume()
        blockedRequest = nil
    }

    private enum IndexingFailure: Error {
        case unavailable
    }
}
