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

    @Test func anAnswerWithOnlyAnIconStartsTheList() {
        #expect(cycle(GiftIntelligenceResult(emoji: "🎹", value: nil)).alternatives == ["🎹"])
    }

    @Test func withoutSuggestionsTheCycleIsTheFirstShownTheAutomaticAndTheGift() {
        #expect(taps(3, from: "⭐️", in: GiftIconCycle(), automatic: "🎸") == ["🎸", "🎁", "⭐️"])
    }

    @Test func aCycleWithNowhereToGoStays() {
        #expect(GiftIconCycle().step(after: "🎁", automatic: "🎁", hasUserPick: false) == nil)
    }

    @Test func theIconShownFirstFollowsACompositeAnswer() {
        let composite = cycle(GiftIntelligenceResult(emoji: "🎂🎈", value: nil, alternatives: ["🎈", "🎂"]))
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

    @Test func aTapStepsOnWithSuggestions() {
        var suggested = cycle(GiftIntelligenceResult(emoji: "🎸", value: nil, alternatives: ["🎻"]))
        #expect(suggested.tap(showing: "🎸", name: guitar, canAsk: true, request: nil) == .step(after: "🎸"))
    }

    @Test func aLaterTapWhileWaitingForARequestChangesNothing() {
        var cycle = GiftIconCycle()
        _ = cycle.tap(showing: "🎁", name: guitar, canAsk: true, request: nil)
        let unsent = GiftIconRequest(name: guitar, currency: .usd, startedAt: Date(), task: nil)
        #expect(cycle.tap(showing: "⭐️", name: guitar, canAsk: true, request: unsent) == .ignore)
        #expect(cycle.takeWaitingTap() == "🎁")
    }

    @Test func anAnswerForAnotherNameIsNoAnswer() {
        var cycle = GiftIconCycle()
        cycle.answer(GiftIntelligenceResult(emoji: nil, value: 100), for: guitar)
        #expect(cycle.tap(showing: "🎁", name: GiftInferenceName("Drum"), canAsk: true, request: nil) == .ask)
    }

    @Test func aFailedRetryKeepsTheEarlierAnswer() {
        var cycle = GiftIconCycle()
        cycle.answer(GiftIntelligenceResult(emoji: nil, value: 100), for: guitar)
        cycle.answer(nil, for: guitar)
        #expect(cycle.tap(showing: "🎁", name: guitar, canAsk: true, request: nil) == .step(after: "🎁"))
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
