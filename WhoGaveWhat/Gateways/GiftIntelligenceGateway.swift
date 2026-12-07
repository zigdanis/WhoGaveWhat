struct GiftIntelligenceResult: Equatable {
    /// One emoji, or from the cloud service a composite of two or three (`GiftEmoji.validatedComposite`).
    let emoji: String?
    /// Approximate price in the requested currency; nil when there is no estimate.
    let value: Int?
    /// Icons to cycle through when the gift's icon is tapped, best first: valid single emoji without repeats.
    /// The cloud service lists them by score, so its shown emoji need not be first; the on-device model suggests none.
    let alternatives: [String]
    /// Which service answered; set by the gateway that routes between them, nil for a single service.
    var provider: SuggestionProvider?

    init(emoji: String?, value: Int?, alternatives: [String] = [], provider: SuggestionProvider? = nil) {
        self.emoji = emoji
        self.value = value
        var seen = Set<String>()
        self.alternatives = alternatives.compactMap(GiftEmoji.validated).filter { seen.insert($0).inserted }
        self.provider = provider
    }
}

@MainActor
protocol GiftIntelligenceGateway: AnyObject {
    var isAvailable: Bool { get }
    /// Loads the model ahead of the first request. Safe to call repeatedly.
    func prewarm()
    func suggestGift(named name: String, currency: SupportedCurrency) async -> GiftIntelligenceResult?
}
