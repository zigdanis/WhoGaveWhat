import Foundation
import Observation

/// An icon inference that can outlive the gift sheet: the gift name it was asked for, its currency
/// and, once it was sent, the request itself.
struct GiftIconRequest {
    let name: GiftInferenceName
    let currency: SupportedCurrency
    let startedAt: Date
    /// The request already on its way, or nil when the gift was saved before it was sent.
    let task: Task<GiftIntelligenceResult?, Never>?
}

/// The **Late icon** of every saved gift. Icon inferences for gifts saved before the model answered are
/// owned by the app rather than the gift sheet, so a quick Save no longer cuts them off: each one keeps
/// running after the sheet closes and its answer is handed back once it arrives. A newer request for the
/// same gift replaces the older one. This module also decides, after each save, whether a gift still waits
/// for its icon, and stores the icon on the gift when it still fits.
@MainActor
@Observable
final class PendingGiftIcons {
    /// Gifts whose icon is still being inferred.
    private(set) var giftIDs: Set<String> = []
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    /// The name each pending icon is for.
    @ObservationIgnored private var names: [String: GiftInferenceName] = [:]
    @ObservationIgnored private let suggestGift: SuggestGiftUseCase
    @ObservationIgnored private let giftGateway: GiftGateway

    init(suggestGift: SuggestGiftUseCase, giftGateway: GiftGateway) {
        self.suggestGift = suggestGift
        self.giftGateway = giftGateway
    }

    func contains(_ giftID: String) -> Bool {
        giftIDs.contains(giftID)
    }

    /// The wait for a gift's answer while it runs; tests await it.
    func task(for giftID: String) -> Task<Void, Never>? {
        tasks[giftID]
    }

    /// Decides what the stored gift still waits for after a save. `iconRequest` is an inference that had
    /// not answered yet: the gift follows it, and `onAnswer` gets whatever comes back with that request.
    /// Without one, a gift that left its icon to the stored one (`keepsStoredEmoji`) keeps waiting while
    /// the pending icon still fits it; any other save decided the icon itself, so an older request must not
    /// overwrite it.
    func giftSaved(
        _ gift: Gift,
        keepsStoredEmoji: Bool,
        iconRequest: GiftIconRequest?,
        onAnswer: @escaping @MainActor (GiftIntelligenceResult?, GiftIconRequest) -> Void
    ) {
        if let iconRequest {
            follow(iconRequest, giftID: gift.id) { result in onAnswer(result, iconRequest) }
        } else if keepsStoredEmoji {
            stopIfOutdated(giftID: gift.id, current: gift)
        } else {
            stop(giftID: gift.id)
        }
    }

    /// The gifts were deleted, so nothing waits for their icons any more.
    func giftsRemoved(_ giftIDs: some Sequence<String>) {
        giftIDs.forEach { stop(giftID: $0) }
    }

    /// Gives a saved gift the icon `request` returned and says whether the gift was changed. The answer is
    /// dropped when it no longer fits: the gift was deleted or renamed since, or the user picked its icon
    /// by hand. `gifts` are the records as stored now.
    @discardableResult
    func applyLateIcon(_ emoji: String, for request: GiftIconRequest, giftID: String, gifts: [Gift]) throws -> Bool {
        guard var gift = gifts.first(where: { $0.id == giftID }),
            request.name.iconStillFits(gift),
            gift.emoji != emoji
        else { return false }
        gift.emoji = emoji
        // The user did not touch the gift, so `lastSavedAt` (its last use) stays as it was.
        try giftGateway.save(gift)
        return true
    }

    /// Follows the request for the saved gift: reuses the one already sent, or sends it now, and calls
    /// `onAnswer` with whatever comes back. A replaced request is cancelled and never answers.
    private func follow(
        _ request: GiftIconRequest,
        giftID: String,
        onAnswer: @escaping @MainActor (GiftIntelligenceResult?) -> Void
    ) {
        tasks[giftID]?.cancel()
        giftIDs.insert(giftID)
        names[giftID] = request.name
        let suggestGift = suggestGift
        let inference =
            request.task
            ?? Task { await suggestGift.intelligentSuggestion(for: request.name.text, currency: request.currency) }
        tasks[giftID] = Task {
            let result = await withTaskCancellationHandler {
                await inference.value
            } onCancel: {
                inference.cancel()
            }
            // A replaced request leaves the gift to the newer one.
            guard !Task.isCancelled else { return }
            tasks[giftID] = nil
            names[giftID] = nil
            giftIDs.remove(giftID)
            onAnswer(result)
        }
    }

    /// Stops waiting when the saved gift no longer wants the answer: it was renamed or has a hand-picked
    /// icon. Its row then drops the spinner at once instead of when the request ends.
    private func stopIfOutdated(giftID: String, current gift: Gift) {
        guard let name = names[giftID], !name.iconStillFits(gift) else { return }
        stop(giftID: giftID)
    }

    /// Stops waiting for a gift's icon; its answer, if any comes, is dropped.
    private func stop(giftID: String) {
        tasks[giftID]?.cancel()
        tasks[giftID] = nil
        names[giftID] = nil
        giftIDs.remove(giftID)
    }
}
