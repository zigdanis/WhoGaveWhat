import Testing

@testable import WhoGaveWhat

@MainActor
struct SuggestionTests {
    private func suggest(_ name: String) -> GiftSuggestion {
        SuggestGiftUseCase(intelligenceGateway: TestIntelligenceGateway())
            .instantSuggestion(for: name)
    }

    @Test func matchesAnEnglishKeywordInsideANameInAnyCase() {
        #expect(suggest("new iPhone 15 Pro").emoji == "📱")
    }

    @Test func headphonesAreNotAPhone() {
        #expect(suggest("Headphones").emoji == "🎧")
    }

    @Test func matchesRussianKeywords() {
        #expect(suggest("Букет роз").emoji == "💐")
        #expect(suggest("Шоколадка").emoji == "🍫")
        #expect(suggest("Наушники").emoji == "🎧")
        #expect(suggest("Конверт с деньгами").emoji == "💸")
    }

    @Test func russianToyBeatsGame() {
        #expect(suggest("Мягкая игрушка").emoji == "🧸")
        #expect(suggest("Настольная игра").emoji == "🎮")
    }
}
