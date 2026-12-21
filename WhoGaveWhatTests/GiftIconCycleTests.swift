import Foundation
import Testing

@testable import WhoGaveWhat

struct GiftIconCycleTests {
    private func cycle(_ result: GiftIntelligenceResult) -> GiftIconCycle {
        var cycle = GiftIconCycle()
        cycle.absorb(result)
        return cycle
    }

    /// Taps from `start`, each landing on the previous step's icon, the way the gift sheet shows them.
    private func taps(_ count: Int, from start: String, in cycle: GiftIconCycle, automatic: String = "🎁") -> [String] {
        var cycle = cycle
        cycle.noteTap(showing: start)
        var shown: [String] = []
        var current = start
        var hasUserPick = false
        for _ in 0..<count {
            guard let step = cycle.step(after: current, automatic: automatic, hasUserPick: hasUserPick) else { break }
            current = step.emoji
            hasUserPick = true
            shown.append(current)
        }
        return shown
    }

    @Test func anAnswerListsItsCandidatesInScoreOrderWithItsIconLastAndNeverTheGift() {
        #expect(
            cycle(GiftIntelligenceResult(emoji: "🎻", value: nil, alternatives: ["🎤", "🎸"])).alternatives
                == ["🎤", "🎸", "🎻"])
        #expect(
            cycle(GiftIntelligenceResult(emoji: "🎂", value: nil, alternatives: ["🎂", "🎁", "🎈"])).alternatives
                == ["🎂", "🎈"])
    }

    @Test func aCompositeIconLeadsItsAnswer() {
        let composite = cycle(GiftIntelligenceResult(emoji: "🎂🎈", value: nil, alternatives: ["🎈", "🎂", "🍰"]))
        #expect(composite.alternatives == ["🎂🎈", "🎈", "🎂", "🍰"])
    }

    @Test func anAnswerWithoutRankedCandidatesKeepsTheKnownList() {
        var known = cycle(GiftIntelligenceResult(emoji: "🎸", value: nil, alternatives: ["🎸", "🎻"]))
        known.absorb(GiftIntelligenceResult(emoji: "🎹", value: nil))
        #expect(known.alternatives == ["🎸", "🎻"])

        var empty = GiftIconCycle()
        empty.absorb(GiftIntelligenceResult(emoji: nil, value: nil))
        #expect(empty.alternatives.isEmpty)
        empty.absorb(GiftIntelligenceResult(emoji: "🎹", value: nil))
        #expect(empty.alternatives == ["🎹"])
    }

    @Test func tapsStartAfterTheFirstShownIconThenEndWithTheGiftAndWrap() {
        let guitar = cycle(GiftIntelligenceResult(emoji: "🎸", value: nil, alternatives: ["🎤", "🎸", "🎻"]))
        #expect(taps(4, from: "🎸", in: guitar) == ["🎤", "🎻", "🎁", "🎸"])
        let step = guitar.step(after: "🎸", automatic: "🎁", hasUserPick: false)
        #expect(step == GiftIconCycle.Step(emoji: "🎤", position: 1, fromAI: true))
    }

    @Test func withoutSuggestionsTheCycleIsTheFirstShownTheAutomaticAndTheGift() {
        #expect(taps(3, from: "⭐️", in: GiftIconCycle(), automatic: "🎸") == ["🎸", "🎁", "⭐️"])
        let step = GiftIconCycle().step(after: "🎸", automatic: "🎸", hasUserPick: false)
        #expect(step == GiftIconCycle.Step(emoji: "🎁", position: 1, fromAI: false))
    }

    @Test func aCycleWithNowhereToGoStays() {
        #expect(GiftIconCycle().step(after: "🎁", automatic: "🎁", hasUserPick: false) == nil)
    }

    @Test func theFirstPickMovesToTheCompositeFromAnyIcon() {
        let composite = cycle(GiftIntelligenceResult(emoji: "🎂🎈", value: nil, alternatives: ["🎈", "🎂"]))
        #expect(composite.step(after: "🎂", automatic: "🎁", hasUserPick: false)?.emoji == "🎂🎈")
        #expect(composite.step(after: "🎂", automatic: "🎁", hasUserPick: true)?.emoji == "🎁")
        #expect(taps(5, from: "🎉", in: composite) == ["🎂🎈", "🎈", "🎂", "🎉", "🎁"])
    }

    @Test func resetStartsANewCycle() {
        var guitar = cycle(GiftIntelligenceResult(emoji: "🎸", value: nil, alternatives: ["🎸", "🎻"]))
        guitar.noteTap(showing: "🎸")
        guitar.noteTap(showing: "🎻")
        #expect(guitar.firstShown == "🎸")
        guitar.reset()
        #expect(guitar == GiftIconCycle())
    }

    private let guitar = GiftInferenceName("Guitar")

    /// The inference for the guitar: sent (`sent` true) or still waiting out the typing pause.
    private func request(sent: Bool) -> GiftIconRequest {
        GiftIconRequest(name: guitar, currency: .usd, startedAt: Date(), task: sent ? Task { nil } : nil)
    }

    @Test func aTapStepsOnWithSuggestionsOrWhenTheModelCannotBeAsked() {
        var suggested = cycle(GiftIntelligenceResult(emoji: "🎸", value: nil, alternatives: ["🎻"]))
        #expect(suggested.tap(showing: "🎸", name: guitar, canAsk: true, request: nil) == .step(after: "🎸"))
        var offline = GiftIconCycle()
        #expect(offline.tap(showing: "🎁", name: guitar, canAsk: false, request: nil) == .step(after: "🎁"))
        #expect(!offline.isWaiting)
        #expect(offline.firstShown == "🎁")
    }

    @Test func aTapBeforeAnyAnswerAsksAndWaits() {
        var cycle = GiftIconCycle()
        #expect(cycle.tap(showing: "🎁", name: guitar, canAsk: true, request: nil) == .ask)
        #expect(cycle.isWaiting)
        var sent = GiftIconCycle()
        #expect(sent.tap(showing: "🎁", name: guitar, canAsk: true, request: request(sent: true)) == .showWaiting)
        #expect(sent.isWaiting)
    }

    @Test func aLaterTapWhileWaitingForARequestChangesNothing() {
        var cycle = GiftIconCycle()
        _ = cycle.tap(showing: "🎁", name: guitar, canAsk: true, request: nil)
        #expect(cycle.tap(showing: "⭐️", name: guitar, canAsk: true, request: request(sent: false)) == .ignore)
        #expect(cycle.takeWaitingTap() == "🎁")
    }

    @Test func anAnswerForTheNameLetsTapsStepOnEvenWithoutIcons() {
        var cycle = GiftIconCycle()
        cycle.answer(GiftIntelligenceResult(emoji: nil, value: 100), for: guitar)
        #expect(cycle.alternatives.isEmpty)
        #expect(cycle.tap(showing: "🎁", name: guitar, canAsk: true, request: nil) == .step(after: "🎁"))
        #expect(cycle.tap(showing: "🎁", name: GiftInferenceName("Drum"), canAsk: true, request: nil) == .ask)
    }

    @Test func aFailedRequestIsNoAnswer() {
        var cycle = GiftIconCycle()
        cycle.answer(nil, for: guitar)
        #expect(cycle.tap(showing: "🎁", name: guitar, canAsk: true, request: nil) == .ask)
    }

    @Test func aFailedRetryKeepsTheEarlierAnswer() {
        var cycle = GiftIconCycle()
        cycle.answer(GiftIntelligenceResult(emoji: nil, value: 100), for: guitar)
        cycle.answer(nil, for: guitar)
        #expect(cycle.tap(showing: "🎁", name: guitar, canAsk: true, request: nil) == .step(after: "🎁"))
    }

    @Test func anAnswerBringsItsIconsIntoTheCycle() {
        var cycle = GiftIconCycle()
        cycle.answer(GiftIntelligenceResult(emoji: "🎸", value: nil, alternatives: ["🎻"]), for: guitar)
        #expect(cycle.alternatives == ["🎻", "🎸"])
    }

    @Test func takingTheWaitingTapEndsTheWait() {
        var cycle = GiftIconCycle()
        _ = cycle.tap(showing: "🎸", name: guitar, canAsk: true, request: nil)
        #expect(cycle.takeWaitingTap() == "🎸")
        #expect(!cycle.isWaiting)
        #expect(cycle.takeWaitingTap() == nil)
    }

    @Test func resetForgetsTheWaitingTapAndTheAnswer() {
        var cycle = GiftIconCycle()
        cycle.answer(GiftIntelligenceResult(emoji: nil, value: nil), for: guitar)
        _ = cycle.tap(showing: "🎁", name: GiftInferenceName("Drum"), canAsk: true, request: nil)
        cycle.reset()
        #expect(!cycle.isWaiting)
        #expect(cycle.tap(showing: "🎁", name: guitar, canAsk: true, request: nil) == .ask)
    }
}
