/// Asks the cloud service first; when it has no icon or price (offline, rate limited, low confidence) and the
/// on-device model is available, that model gets the same question. Results are stamped with who answered.
/// Icons the cloud still listed follow the on-device pick, so tapping the icon can show them. When the on-device
/// model has nothing either, the cloud's answer, however empty, still tells the caller the name was answered.
@MainActor
final class PreferredGiftIntelligenceGateway: GiftIntelligenceGateway {
    private let cloud: GiftIntelligenceGateway
    private let onDevice: GiftIntelligenceGateway

    init(cloud: GiftIntelligenceGateway, onDevice: GiftIntelligenceGateway) {
        self.cloud = cloud
        self.onDevice = onDevice
    }

    var isAvailable: Bool { cloud.isAvailable || onDevice.isAvailable }

    /// Only the cloud route is warmed: it is the one every request tries first.
    func prewarm() { cloud.prewarm() }

    func suggestGift(named name: String, currency: SupportedCurrency) async -> GiftIntelligenceResult? {
        var cloudResult: GiftIntelligenceResult?
        if cloud.isAvailable, var result = await cloud.suggestGift(named: name, currency: currency) {
            result.provider = .cloud
            // Only candidates below the confidence threshold: the on-device model may still find an icon.
            guard result.emoji == nil, result.value == nil else { return result }
            cloudResult = result
        }
        guard !Task.isCancelled, onDevice.isAvailable,
            let result = await onDevice.suggestGift(named: name, currency: currency)
        else { return cloudResult }
        // The cloud lists its candidates by score; the on-device pick leads them, as it is the icon shown.
        let cloudIcons = cloudResult?.alternatives ?? []
        return GiftIntelligenceResult(
            emoji: result.emoji,
            value: result.value,
            alternatives: cloudIcons.isEmpty
                ? result.alternatives : (result.emoji.map { [$0] } ?? []) + result.alternatives + cloudIcons,
            provider: .onDevice
        )
    }
}

/// Deterministic verification launches never contact the cloud provider.
@MainActor
final class StubCloudGiftIconGateway: GiftIntelligenceGateway {
    var isAvailable: Bool { true }
    func prewarm() {}

    func suggestGift(named name: String, currency: SupportedCurrency) async -> GiftIntelligenceResult? {
        let guess: (emoji: String, rub: Int, usd: Int, alternatives: [String])? =
            switch CloudGiftIconGateway.normalizedName(name).lowercased() {
            case "гитара", "guitar": ("🎸", 10_000, 150, ["🎸", "🎻", "🎹", "🥁", "🎤"])
            case "кроссовки", "running shoes": ("👟", 5_000, 100, ["👟", "🏃", "🥾", "🧦"])
            default: nil
            }
        return guess.map {
            GiftIntelligenceResult(
                emoji: $0.emoji, value: currency == .rub ? $0.rub : $0.usd, alternatives: $0.alternatives)
        }
    }
}
