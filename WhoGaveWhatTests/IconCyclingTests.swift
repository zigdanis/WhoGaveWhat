import Testing

@testable import WhoGaveWhat

@MainActor
struct IconCyclingTests {
    private func makeState(
        _ gateway: GiftIntelligenceGateway,
        route: GiftSheetRoute = .create,
        debounce: Duration = .milliseconds(5),
        analytics: AnalyticsGateway? = nil
    ) throws -> AddGiftState {
        let composition = try makeTestComposition()
        return AddGiftState(
            route: route,
            data: composition.data,
            suggestGift: SuggestGiftUseCase(intelligenceGateway: gateway),
            debounce: debounce,
            analytics: analytics ?? NoopAnalyticsGateway()
        )
    }

    private func guitar() -> GiftIntelligenceResult {
        GiftIntelligenceResult(emoji: "🎸", value: nil, alternatives: ["🎸", "🎻", "🎹"])
    }

    @Test func tapsCycleThroughTheSuggestionsThenTheGiftAndWrapAround() async throws {
        let gateway = ScriptedIntelligenceGateway()
        gateway.results["гитара"] = guitar()
        let analytics = RecordingAnalyticsGateway()
        let state = try makeState(gateway, analytics: analytics)
        state.setName("гитара")
        await state.suggestionTask?.value
        #expect(state.iconAlternatives == ["🎸", "🎻", "🎹"])
        #expect(state.effectiveEmoji == "🎸")

        var shown: [String] = []
        for _ in 0..<5 {
            state.cycleIcon()
            shown.append(state.effectiveEmoji)
        }

        #expect(shown == ["🎻", "🎹", "🎁", "🎸", "🎻"])
        // The chosen icon is the user's own pick, saved as such.
        #expect(state.draft.emoji == "🎻")
        #expect(state.input.emoji == "🎻")
        #expect(gateway.requests == ["гитара"])
        let cycled = analytics.events.filter {
            if case .giftIconCycled = $0 { true } else { false }
        }
        #expect(
            cycled == [
                .giftIconCycled(position: 1, fromAI: true),
                .giftIconCycled(position: 2, fromAI: true),
                .giftIconCycled(position: 3, fromAI: true),
                .giftIconCycled(position: 0, fromAI: true),
                .giftIconCycled(position: 1, fromAI: true)
            ])
    }

    @Test func anIconOutsideTheSuggestionsMovesToTheFirstOne() async throws {
        let gateway = ScriptedIntelligenceGateway()
        // Below the confidence threshold: no icon is shown, but candidates are listed.
        gateway.results["guitar"] = GiftIntelligenceResult(emoji: nil, value: nil, alternatives: ["🎻", "🎹"])
        let state = try makeState(gateway)
        state.setName("guitar")
        await state.suggestionTask?.value
        #expect(state.draft.aiEmoji == nil)

        state.selectEmoji("🐶")
        state.cycleIcon()

        #expect(state.effectiveEmoji == "🎻")
    }

    @Test func aTapBeforeTheAnswerAsksRightAwayAndMovesOnFromTheTappedIcon() async throws {
        let gateway = ScriptedIntelligenceGateway()
        gateway.holdsRequests = true
        gateway.results["headphones"] = GiftIntelligenceResult(emoji: "🎧", value: nil, alternatives: ["🎧", "🎤", "📻"])
        // A debounce longer than the test: only the tap can send the request.
        let state = try makeState(gateway, debounce: .seconds(60))
        state.setName("headphones")
        #expect(state.effectiveEmoji == "🎧")

        state.cycleIcon()
        await gateway.waitForRequests(1)
        // Another tap while waiting neither asks again nor skips ahead.
        state.cycleIcon()
        #expect(state.aiLoading)
        #expect(state.effectiveEmoji == "🎧")
        gateway.releaseRequests()
        await state.suggestionTask?.value

        #expect(gateway.requests == ["headphones"])
        #expect(state.effectiveEmoji == "🎤")
        #expect(state.draft.emoji == "🎤")
        #expect(state.aiLoading == false)
    }

    @Test func aTapReusesTheRequestAlreadySentForTheName() async throws {
        let gateway = ScriptedIntelligenceGateway()
        gateway.holdsRequests = true
        gateway.results["гитара"] = guitar()
        let state = try makeState(gateway)
        state.setName("гитара")
        await gateway.waitForRequests(1)
        let task = state.suggestionTask

        state.cycleIcon()
        #expect(state.aiLoading)
        gateway.releaseRequests()
        await task?.value

        #expect(gateway.requests == ["гитара"])
        // The tap saw the generic gift, so the answer moves on from it to the first suggestion.
        #expect(state.draft.emoji == "🎸")
    }

    @Test func withoutAnyAnswerTapsSwitchBetweenTheShownIconAndTheGift() async throws {
        let gateway = ScriptedIntelligenceGateway()
        let state = try makeState(gateway, debounce: .seconds(60))
        state.setName("headphones")

        state.cycleIcon()
        await state.suggestionTask?.value
        #expect(state.effectiveEmoji == "🎁")
        // The model already answered for this name, so later taps don't ask again.
        state.cycleIcon()
        #expect(state.effectiveEmoji == "🎧")
        state.cycleIcon()
        #expect(state.effectiveEmoji == "🎁")
        #expect(gateway.requests == ["headphones"])
        #expect(state.iconAlternatives.isEmpty)
    }

    @Test func withoutAModelTapsSwitchAtOnce() throws {
        let state = try makeState(TestIntelligenceGateway())
        state.setName("bouquet")

        state.cycleIcon()
        #expect(state.effectiveEmoji == "🎁")
        #expect(state.suggestionTask == nil)
        state.cycleIcon()
        #expect(state.effectiveEmoji == "💐")
    }

    @Test func aRenameClearsTheSuggestionsButKeepsThePickedIcon() async throws {
        let gateway = ScriptedIntelligenceGateway()
        gateway.results["гитара"] = guitar()
        let state = try makeState(gateway)
        state.setName("гитара")
        await state.suggestionTask?.value
        state.cycleIcon()
        #expect(state.draft.emoji == "🎻")

        state.setName("гитара ")
        #expect(state.iconAlternatives == ["🎸", "🎻", "🎹"])
        state.setName("скрипка")

        #expect(state.iconAlternatives.isEmpty)
        #expect(state.effectiveEmoji == "🎻")
        await state.suggestionTask?.value
        #expect(state.effectiveEmoji == "🎻")
    }

    @Test func tappingAnEditedGiftAsksForTheStoredName() async throws {
        let composition = try makeTestComposition()
        let gift = try #require(composition.data.gifts.first { !$0.emojiPickedByUser && $0.emoji != "🎁" })
        let gateway = ScriptedIntelligenceGateway()
        gateway.results[gift.name] = GiftIntelligenceResult(emoji: gift.emoji, value: nil, alternatives: [gift.emoji, "🧩"])
        let state = AddGiftState(
            route: .edit(giftID: gift.id),
            data: composition.data,
            suggestGift: SuggestGiftUseCase(intelligenceGateway: gateway),
            debounce: .milliseconds(5)
        )
        #expect(state.suggestionTask == nil)

        state.cycleIcon()
        await state.suggestionTask?.value

        #expect(gateway.requests == [gift.name])
        #expect(state.effectiveEmoji == "🧩")
        #expect(state.input.emoji == "🧩")
        #expect(state.input.keepsStoredEmoji == false)
    }
}
