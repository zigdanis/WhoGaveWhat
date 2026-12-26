import Foundation

@MainActor
struct SuggestGiftUseCase {
    let intelligenceGateway: GiftIntelligenceGateway

    var isIntelligenceAvailable: Bool {
        intelligenceGateway.isAvailable
    }

    func prewarmIntelligence() {
        intelligenceGateway.prewarm()
    }

    func instantSuggestion(for name: String) -> GiftSuggestion {
        keywordSuggestion(for: name) ?? GiftSuggestion(keywords: [], emoji: "🎁")
    }

    /// The catalog entry whose keywords occur in the name, or nil when only the generic gift fits.
    func keywordSuggestion(for name: String) -> GiftSuggestion? {
        let normalizedName = name.lowercased()
        return Self.catalog.first { suggestion in
            suggestion.keywords.contains { normalizedName.contains($0) }
        }
    }

    func intelligentSuggestion(for name: String, currency: SupportedCurrency) async -> GiftIntelligenceResult? {
        await intelligenceGateway.suggestGift(named: name, currency: currency)
    }

    private static let catalog: [GiftSuggestion] = [
        GiftSuggestion(keywords: ["bouquet", "flower", "rose", "букет", "цвет", "роза", "роз"], emoji: "💐"),
        GiftSuggestion(keywords: ["watch", "часы"], emoji: "⌚"),
        GiftSuggestion(keywords: ["book", "книг", "книж"], emoji: "📚"),
        GiftSuggestion(keywords: ["teddy", "bear", "plush", "игрушк", "мишк", "медвед", "плюш"], emoji: "🧸"),
        GiftSuggestion(keywords: ["chocolate", "candy", "sweets", "шокол", "конфет", "сладост"], emoji: "🍫"),
        GiftSuggestion(keywords: ["wine", "вино", "вина"], emoji: "🍷"),
        GiftSuggestion(keywords: ["perfume", "духи", "парфюм"], emoji: "🌸"),
        GiftSuggestion(
            keywords: ["necklace", "ring", "jewel", "bracelet", "earring", "кольц", "ожерель", "колье", "брасле", "серьг", "серёж", "украшен", "цепочк"],
            emoji: "💍"),
        GiftSuggestion(keywords: ["phone", "iphone", "телефон", "айфон", "смартфон"], emoji: "📱"),
        GiftSuggestion(keywords: ["headphone", "earbud", "airpod", "наушник"], emoji: "🎧"),
        GiftSuggestion(keywords: ["money", "cash", "envelope", "деньг", "купюр", "конверт", "налич"], emoji: "💸"),
        GiftSuggestion(keywords: ["card", "voucher", "ticket", "билет", "сертификат", "ваучер"], emoji: "🎟️"),
        GiftSuggestion(keywords: ["cake", "торт"], emoji: "🎂"),
        GiftSuggestion(keywords: ["plant", "pot", "растен", "горшк"], emoji: "🪴"),
        GiftSuggestion(keywords: ["mug", "cup", "coffee", "кружк", "чашк", "кофе"], emoji: "☕"),
        GiftSuggestion(keywords: ["doll", "matryoshka", "кукл", "матрёшк", "матрешк"], emoji: "🪆"),
        GiftSuggestion(keywords: ["lego", "blocks", "лего", "конструктор"], emoji: "🧱"),
        GiftSuggestion(keywords: ["scarf", "шарф", "платок"], emoji: "🧣"),
        GiftSuggestion(keywords: ["candle", "свеч"], emoji: "🕯️"),
        GiftSuggestion(keywords: ["game", "console", "игра", "игров", "пристав", "консол"], emoji: "🎮"),
        GiftSuggestion(keywords: ["pizza", "пицц"], emoji: "🍕"),
        GiftSuggestion(keywords: ["coffee beans", "tea", "чай"], emoji: "🍵")
    ]
}
