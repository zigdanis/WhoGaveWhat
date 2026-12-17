import Testing

@testable import WhoGaveWhat

@MainActor
struct GiftInferenceTests {
    /// Runs one inference at a time and writes down what it reports, in order.
    @MainActor
    private final class Sheet {
        let gateway = ScriptedIntelligenceGateway()
        let inference: GiftInference
        var currency = SupportedCurrency.usd
        private(set) var log: [String] = []
        private(set) var answers: [GiftIntelligenceResult?] = []
        private(set) var answered: GiftIconRequest?
        private(set) var waitedDuringAnswer: Bool?

        init() {
            inference = GiftInference(suggestGift: SuggestGiftUseCase(intelligenceGateway: gateway))
            gateway.results["guitar"] = GiftIntelligenceResult(emoji: "🎸", value: 150)
        }

        func start(_ name: String, after delay: Duration = .milliseconds(1)) {
            inference.start(
                GiftInferenceName(name), after: delay,
                currency: { self.currency },
                onSend: { self.log.append("sent \(name)") },
                onAnswer: { result, request in
                    self.log.append("answered \(name)")
                    self.answers.append(result)
                    self.answered = request
                    self.waitedDuringAnswer = self.inference.request != nil
                })
        }
    }

    @Test func anAnswerIsReportedOnceNothingWaitsAnyMore() async throws {
        let sheet = Sheet()
        #expect(sheet.inference.task == nil)
        #expect(sheet.inference.request == nil)

        sheet.start(" guitar ")
        let task = try #require(sheet.inference.task)
        await task.value

        #expect(sheet.log == ["sent  guitar ", "answered  guitar "])
        #expect(sheet.gateway.requests == ["guitar"])
        #expect(sheet.answers == [GiftIntelligenceResult(emoji: "🎸", value: 150)])
        #expect(sheet.answered?.name == GiftInferenceName("guitar"))
        #expect(sheet.waitedDuringAnswer == false)
        #expect(sheet.inference.request == nil)
        // The finished task stays, so it can still be awaited.
        #expect(sheet.inference.task == task)
    }

    @Test func aFailedRequestStillAnswers() async {
        let sheet = Sheet()
        sheet.start("unknown")
        await sheet.inference.task?.value

        #expect(sheet.answers == [nil])
        #expect(sheet.inference.request == nil)
    }

    @Test func aScheduledInferenceHasAnUnsentRequestInTheCurrentCurrency() throws {
        let sheet = Sheet()
        sheet.start("guitar", after: .seconds(30))
        defer { sheet.inference.cancel() }

        #expect(sheet.inference.request?.currency == .usd)
        sheet.currency = .rub
        let request = try #require(sheet.inference.request)
        #expect(request.name == GiftInferenceName("guitar"))
        #expect(request.currency == .rub)
        #expect(request.task == nil)
        #expect(sheet.log.isEmpty)
    }

    @Test func theCurrencyIsReadWhenTheRequestIsSent() async throws {
        let sheet = Sheet()
        sheet.gateway.holdsRequests = true
        sheet.start("guitar")
        sheet.currency = .rub
        await sheet.gateway.waitForRequests(1)
        // Too late for the request already sent.
        sheet.currency = .usd

        let request = try #require(sheet.inference.request)
        #expect(request.task != nil)
        #expect(request.currency == .rub)
        sheet.gateway.releaseRequests()
        await sheet.inference.task?.value

        #expect(sheet.gateway.currencies == [.rub])
        #expect(sheet.answered?.currency == .rub)
        #expect(sheet.answered?.task == request.task)
        #expect(sheet.answered?.startedAt == request.startedAt)
    }

    @Test func cancellingDuringThePauseSendsNothing() async throws {
        let sheet = Sheet()
        sheet.start("guitar", after: .seconds(30))
        let task = try #require(sheet.inference.task)

        sheet.inference.cancel()
        #expect(sheet.inference.task == nil)
        #expect(sheet.inference.request == nil)
        await task.value

        #expect(sheet.gateway.requests.isEmpty)
        #expect(sheet.log.isEmpty)
    }

    @Test func cancellingFromOnSendSendsNothing() async throws {
        let sheet = Sheet()
        sheet.inference.start(
            GiftInferenceName("guitar"), after: .zero,
            currency: { .usd },
            onSend: { sheet.inference.cancel() },
            onAnswer: { _, _ in Issue.record("A cancelled inference answered") })
        let task = try #require(sheet.inference.task)
        await task.value

        #expect(sheet.gateway.requests.isEmpty)
        #expect(sheet.inference.request == nil)
    }

    @Test func cancellingAfterSendCancelsTheRequestAndDropsItsAnswer() async throws {
        let sheet = Sheet()
        sheet.gateway.holdsRequests = true
        sheet.start("guitar")
        await sheet.gateway.waitForRequests(1)
        let task = try #require(sheet.inference.task)
        let sent = try #require(sheet.inference.request?.task)

        sheet.inference.cancel()
        #expect(sent.isCancelled)
        #expect(sheet.inference.task == nil)
        #expect(sheet.inference.request == nil)
        sheet.gateway.releaseRequests()
        await task.value

        #expect(sheet.log == ["sent guitar"])
    }

    @Test func aNewInferenceReplacesTheRunningOne() async throws {
        let sheet = Sheet()
        sheet.gateway.holdsRequests = true
        sheet.start("guitar")
        await sheet.gateway.waitForRequests(1)
        let first = try #require(sheet.inference.task)
        let sent = try #require(sheet.inference.request?.task)

        sheet.start("violin")
        #expect(sent.isCancelled)
        #expect(sheet.inference.request?.name == GiftInferenceName("violin"))
        sheet.gateway.releaseRequests()
        await first.value
        // The old answer does not end the wait for the new one.
        #expect(sheet.inference.request?.name == GiftInferenceName("violin"))
        // Whether the new request is already held or not sent yet, it now gets its answer.
        sheet.gateway.holdsRequests = false
        sheet.gateway.releaseRequests()
        await sheet.inference.task?.value

        #expect(sheet.log == ["sent guitar", "sent violin", "answered violin"])
    }

    @Test func aHandedOverRequestKeepsRunningForItsNewOwner() async throws {
        let sheet = Sheet()
        sheet.gateway.holdsRequests = true
        sheet.start("guitar")
        await sheet.gateway.waitForRequests(1)
        let task = try #require(sheet.inference.task)
        let sent = try #require(sheet.inference.request?.task)

        sheet.inference.handOver()
        #expect(sheet.inference.task == nil)
        #expect(sheet.inference.request == nil)
        // The sheet still cancels as it closes; the request is no longer its own.
        sheet.inference.cancel()
        #expect(!sent.isCancelled)
        sheet.gateway.releaseRequests()

        #expect(await sent.value == GiftIntelligenceResult(emoji: "🎸", value: 150))
        await task.value
        #expect(sheet.log == ["sent guitar"])
    }

    @Test func handingOverDuringThePauseLeavesTheSendingToTheNewOwner() async throws {
        let sheet = Sheet()
        sheet.start("guitar", after: .seconds(30))
        let task = try #require(sheet.inference.task)

        sheet.inference.handOver()
        await task.value

        #expect(sheet.inference.request == nil)
        #expect(sheet.gateway.requests.isEmpty)
        #expect(sheet.log.isEmpty)
    }
}
