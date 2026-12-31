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
        #expect(state.draft.icon.picked == "🎻")
        #expect(state.input.icon.picked == "🎻")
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

    @Test func aCompositeIsShownFirstThenItsPartsThenTheGift() async throws {
        let gateway = ScriptedIntelligenceGateway()
        gateway.results["snowboard jacket"] = GiftIntelligenceResult(
            emoji: "🏂🧥", value: nil, alternatives: ["🧥", "🏂"])
        let state = try makeState(gateway)
        state.setName("snowboard jacket")
        await state.suggestionTask?.value
        #expect(state.effectiveEmoji == "🏂🧥")

        var shown: [String] = []
        for _ in 0..<4 {
            state.cycleIcon()
            shown.append(state.effectiveEmoji)
        }

        #expect(shown == ["🧥", "🏂", "🎁", "🏂🧥"])
        #expect(state.draft.icon.picked == "🏂🧥")
    }

    @Test func anIconOutsideTheSuggestionsMovesToTheFirstOne() async throws {
        let gateway = ScriptedIntelligenceGateway()
        // Below the confidence threshold: no icon is shown, but candidates are listed.
        gateway.results["guitar"] = GiftIntelligenceResult(emoji: nil, value: nil, alternatives: ["🎻", "🎹"])
        let state = try makeState(gateway)
        state.setName("guitar")
        await state.suggestionTask?.value
        #expect(state.draft.icon.inferred == nil)

        state.selectEmoji("🐶")
        state.cycleIcon()

        #expect(state.effectiveEmoji == "🎻")
    }

    @Test func aTapBeforeTheAnswerAsksRightAwayAndMovesOnFromTheTappedIcon() async throws {
        let gateway = ScriptedIntelligenceGateway()
        gateway.holdsRequests = true
        gateway.results["earbuds"] = GiftIntelligenceResult(emoji: "🎧", value: nil, alternatives: ["🎧", "🎤", "📻"])
        // A debounce longer than the test: only the tap can send the request.
        let state = try makeState(gateway, debounce: .seconds(60))
        state.setName("earbuds")
        #expect(state.effectiveEmoji == "🎧")

        state.cycleIcon()
        await gateway.waitForRequests(1)
        // Another tap while waiting neither asks again nor skips ahead.
        state.cycleIcon()
        #expect(state.aiLoading)
        #expect(state.effectiveEmoji == "🎧")
        gateway.releaseRequests()
        await state.suggestionTask?.value

        #expect(gateway.requests == ["earbuds"])
        #expect(state.effectiveEmoji == "🎤")
        #expect(state.draft.icon.picked == "🎤")
        #expect(state.aiLoading == false)
    }

    @Test func aTapBeforeACompositeAnswerMovesToTheComposite() async throws {
        let gateway = ScriptedIntelligenceGateway()
        gateway.holdsRequests = true
        gateway.results["snowboard jacket"] = GiftIntelligenceResult(
            emoji: "🏂🧥", value: nil, alternatives: ["🧥", "🏂"])
        let state = try makeState(gateway, debounce: .seconds(60))
        state.setName("snowboard jacket")
        let before = state.effectiveEmoji

        state.cycleIcon()
        await gateway.waitForRequests(1)
        gateway.releaseRequests()
        await state.suggestionTask?.value

        #expect(before != "🏂🧥")
        #expect(state.effectiveEmoji == "🏂🧥")
    }

    @Test func aCompositeKeepsItsOrderWhenTheShownIconIsOneOfItsParts() async throws {
        let gateway = ScriptedIntelligenceGateway()
        gateway.holdsRequests = true
        gateway.results["theatre tickets"] = GiftIntelligenceResult(
            emoji: "🎭🎟️", value: nil, alternatives: ["🎟️", "🎭"])
        let state = try makeState(gateway, debounce: .seconds(60))
        state.setName("theatre tickets")
        // The icon shown before the answer is the composite's own ticket.
        state.draft.icon.answered("🎟️")

        state.cycleIcon()
        await gateway.waitForRequests(1)
        gateway.releaseRequests()
        await state.suggestionTask?.value
        var shown = [state.effectiveEmoji]
        for _ in 0..<4 {
            state.cycleIcon()
            shown.append(state.effectiveEmoji)
        }

        #expect(shown == ["🎭🎟️", "🎟️", "🎭", "🎁", "🎭🎟️"])
    }

    @Test func aTapBeforeAnAnswerWithAnotherIconMovesToTheBestRankedOne() async throws {
        let gateway = ScriptedIntelligenceGateway()
        gateway.holdsRequests = true
        gateway.results["earbuds"] = GiftIntelligenceResult(emoji: "📻", value: nil, alternatives: ["🎤", "📻", "🎧"])
        let state = try makeState(gateway, debounce: .seconds(60))
        state.setName("earbuds")
        #expect(state.effectiveEmoji == "🎧")

        state.cycleIcon()
        await gateway.waitForRequests(1)
        gateway.releaseRequests()
        await state.suggestionTask?.value

        // From the tapped 🎧 the next icon is the best-ranked 🎤, not the answer's own 📻.
        #expect(state.effectiveEmoji == "🎤")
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
        #expect(state.draft.icon.picked == "🎸")
    }

    @Test func anAnswerWithoutIconsSwitchesBetweenTheShownIconAndTheGift() async throws {
        let gateway = ScriptedIntelligenceGateway()
        gateway.results["earbuds"] = GiftIntelligenceResult(emoji: nil, value: 100)
        let state = try makeState(gateway, debounce: .seconds(60))
        state.setName("earbuds")

        state.cycleIcon()
        await state.suggestionTask?.value
        #expect(state.effectiveEmoji == "🎁")
        // The model already answered for this name, so later taps don't ask again.
        state.cycleIcon()
        #expect(state.effectiveEmoji == "🎧")
        state.cycleIcon()
        #expect(state.effectiveEmoji == "🎁")
        #expect(gateway.requests == ["earbuds"])
        #expect(state.iconAlternatives.isEmpty)
    }

    @Test func aFailedRequestLetsTheNextTapAskAgain() async throws {
        let gateway = ScriptedIntelligenceGateway()
        let state = try makeState(gateway, debounce: .seconds(60))
        state.setName("earbuds")

        // Offline, rate limited or timed out: no answer, so the tap moves on to the gift without one.
        state.cycleIcon()
        await state.suggestionTask?.value
        #expect(state.effectiveEmoji == "🎁")

        gateway.results["earbuds"] = GiftIntelligenceResult(emoji: "🎧", value: nil, alternatives: ["🎧", "🎤"])
        state.cycleIcon()
        await state.suggestionTask?.value

        #expect(gateway.requests == ["earbuds", "earbuds"])
        #expect(state.iconAlternatives == ["🎧", "🎤"])
        // The tap saw the gift, the last icon of the cycle, so the answer wraps around to its first icon.
        #expect(state.effectiveEmoji == "🎧")
    }

    @Test func aFollowUpAnswerWithoutIconsKeepsTheKnownOnes() async throws {
        let gateway = ScriptedIntelligenceGateway()
        gateway.results["гитара"] = guitar()
        let state = try makeState(gateway)
        state.setName("гитара")
        await state.suggestionTask?.value
        #expect(state.iconAlternatives == ["🎸", "🎻", "🎹"])

        // Switching the currency asks again; neither a failure nor an answer without icons wipes the list.
        gateway.results["гитара"] = nil
        state.selectCurrency(.rub)
        await state.suggestionTask?.value
        #expect(state.iconAlternatives == ["🎸", "🎻", "🎹"])
        gateway.results["гитара"] = GiftIntelligenceResult(emoji: nil, value: 9_000)
        state.selectCurrency(.usd)
        await state.suggestionTask?.value

        #expect(gateway.requests.count == 3)
        #expect(state.iconAlternatives == ["🎸", "🎻", "🎹"])
        #expect(state.effectiveEmoji == "🎸")
        state.cycleIcon()
        #expect(state.effectiveEmoji == "🎻")
    }

    @Test func aFollowUpAnswerWithOnlyAnIconKeepsTheRankedList() async throws {
        let gateway = ScriptedIntelligenceGateway()
        gateway.results["гитара"] = guitar()
        let state = try makeState(gateway)
        state.setName("гитара")
        await state.suggestionTask?.value

        // After a currency switch the on-device model may answer with an icon and a price but no ranking.
        gateway.results["гитара"] = GiftIntelligenceResult(emoji: "🎸", value: 9_000)
        state.selectCurrency(.rub)
        await state.suggestionTask?.value
        #expect(state.iconAlternatives == ["🎸", "🎻", "🎹"])
        #expect(state.draft.estimatedValue == 9_000)

        // A new ranking replaces the old one.
        gateway.results["гитара"] = GiftIntelligenceResult(emoji: "🎸", value: 150, alternatives: ["🎸", "🪕"])
        state.selectCurrency(.usd)
        await state.suggestionTask?.value
        #expect(state.iconAlternatives == ["🎸", "🪕"])
    }

    @Test func anEmptyAnswerIsAnAnswerSoTapsCycleWithoutAskingAgain() async throws {
        let gateway = ScriptedIntelligenceGateway()
        // The service answered but found no icon, price or candidates.
        gateway.results["earbuds"] = GiftIntelligenceResult(emoji: nil, value: nil)
        let analytics = RecordingAnalyticsGateway()
        let state = try makeState(gateway, debounce: .seconds(60), analytics: analytics)
        state.setName("earbuds")

        state.cycleIcon()
        await state.suggestionTask?.value
        #expect(state.effectiveEmoji == "🎁")
        state.cycleIcon()
        #expect(state.effectiveEmoji == "🎧")
        #expect(state.aiLoading == false)
        state.cycleIcon()
        #expect(state.effectiveEmoji == "🎁")

        #expect(gateway.requests == ["earbuds"])
        let completed = analytics.events.filter {
            if case .giftSuggestionCompleted = $0 { true } else { false }
        }
        #expect(completed.count == 1)
    }

    @Test func theGiftAlwaysEndsTheCycleEvenWhenTheAnswerListsIt() async throws {
        let gateway = ScriptedIntelligenceGateway()
        gateway.results["праздник"] = GiftIntelligenceResult(emoji: "🎂", value: nil, alternatives: ["🎂", "🎁", "🎈"])
        let state = try makeState(gateway)
        state.setName("праздник")
        await state.suggestionTask?.value
        #expect(state.iconAlternatives == ["🎂", "🎈"])

        var shown: [String] = []
        for _ in 0..<3 {
            state.cycleIcon()
            shown.append(state.effectiveEmoji)
        }

        #expect(shown == ["🎈", "🎁", "🎂"])
    }

    @Test func theCycleStartsWithTheShownIconThenFollowsTheScoreOrder() async throws {
        let gateway = ScriptedIntelligenceGateway()
        // A runner-up subgroup's icon outscored the shown one, so the shown icon is second in the ranking.
        gateway.results["гитара"] = GiftIntelligenceResult(emoji: "🎸", value: nil, alternatives: ["🎤", "🎸", "🎻"])
        // A shown icon the ranking left out still leads.
        gateway.results["скрипка"] = GiftIntelligenceResult(emoji: "🎻", value: nil, alternatives: ["🎤", "🎸"])
        let state = try makeState(gateway)
        state.setName("гитара")
        await state.suggestionTask?.value
        #expect(state.iconAlternatives == ["🎤", "🎸", "🎻"])
        #expect(state.effectiveEmoji == "🎸")

        var shown: [String] = []
        for _ in 0..<4 {
            state.cycleIcon()
            shown.append(state.effectiveEmoji)
        }
        // Every candidate comes before the gift, the better one first.
        #expect(shown == ["🎤", "🎻", "🎁", "🎸"])

        state.setName("скрипка")
        await state.suggestionTask?.value
        #expect(state.iconAlternatives == ["🎤", "🎸", "🎻"])
    }

    @Test func theShownIconLeadsTheCycleEvenWhenTheAnswerHasNoIconOfItsOwn() async throws {
        let gateway = ScriptedIntelligenceGateway()
        // Below the confidence threshold the cloud shows nothing and only ranks candidates.
        gateway.results["earbuds"] = GiftIntelligenceResult(emoji: nil, value: nil, alternatives: ["🎤", "🎧", "📻"])
        let state = try makeState(gateway)
        state.setName("earbuds")
        await state.suggestionTask?.value
        // The keyword guess stays on screen.
        #expect(state.effectiveEmoji == "🎧")

        var shown: [String] = []
        for _ in 0..<4 {
            state.cycleIcon()
            shown.append(state.effectiveEmoji)
        }

        // The best-ranked 🎤 comes right after the shown icon, not after the gift.
        #expect(shown == ["🎤", "📻", "🎁", "🎧"])
    }

    @Test func anOnlyIconFollowUpStaysReachableInTheKeptCycle() async throws {
        let gateway = ScriptedIntelligenceGateway()
        gateway.results["гитара"] = guitar()
        let state = try makeState(gateway)
        state.setName("гитара")
        await state.suggestionTask?.value
        // A currency switch brings back only an on-device icon: the ranked list stays, and the new icon too.
        gateway.results["гитара"] = GiftIntelligenceResult(emoji: "🪕", value: nil)
        state.selectCurrency(state.currency == .usd ? .rub : .usd)
        await state.suggestionTask?.value
        #expect(state.effectiveEmoji == "🪕")

        var shown: [String] = []
        for _ in 0..<5 {
            state.cycleIcon()
            shown.append(state.effectiveEmoji)
        }

        #expect(shown == ["🎸", "🎻", "🎹", "🎁", "🪕"])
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
        #expect(state.draft.icon.picked == "🎻")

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
        #expect(state.input.icon.picked == "🧩")
        #expect(state.input.icon.keepsStored == false)
    }
}
