import Testing

@testable import WhoGaveWhat

@MainActor
struct CloudIconSuggestionStateTests {
    private func makeState(
        cloud: ScriptedIntelligenceGateway,
        // Main-actor defaults cannot be default argument values, so nil stands for them.
        onDevice: GiftIntelligenceGateway? = nil,
        analytics: AnalyticsGateway? = nil,
        data: AppData
    ) -> AddGiftState {
        let intelligence = PreferredGiftIntelligenceGateway(
            cloud: cloud, onDevice: onDevice ?? TestIntelligenceGateway())
        return AddGiftState(
            route: .create,
            data: data,
            suggestGift: SuggestGiftUseCase(intelligenceGateway: intelligence),
            debounce: .milliseconds(5),
            analytics: analytics ?? NoopAnalyticsGateway()
        )
    }

    @Test func tooShortNamesAreNotSent() throws {
        let composition = try makeTestComposition()
        let cloud = ScriptedIntelligenceGateway()
        let state = makeState(cloud: cloud, data: composition.data)

        state.setName("  я \n")

        #expect(state.suggestionTask == nil)
        #expect(cloud.requests.isEmpty)
    }

    @Test func suggestionAnalyticsNameTheServiceThatAnswered() async throws {
        let composition = try makeTestComposition()
        let analytics = RecordingAnalyticsGateway()
        let cloud = ScriptedIntelligenceGateway()
        cloud.results["гитара"] = GiftIntelligenceResult(emoji: "🎸", value: nil)
        let onDevice = ScriptedIntelligenceGateway()
        onDevice.results["кроссовки"] = GiftIntelligenceResult(emoji: "👟", value: 5_000)
        let state = makeState(cloud: cloud, onDevice: onDevice, analytics: analytics, data: composition.data)

        state.setName("гитара")
        await state.suggestionTask?.value
        state.setName("кроссовки")
        await state.suggestionTask?.value

        let providers = analytics.events.compactMap { event -> SuggestionProvider? in
            if case .giftSuggestionCompleted(let provider, _, _, _, _) = event { provider } else { nil }
        }
        #expect(providers == [.cloud, .onDevice])
        #expect(state.draft.icon.inferred == "👟")
        #expect(state.draft.estimatedValue == 5_000)
    }
}
