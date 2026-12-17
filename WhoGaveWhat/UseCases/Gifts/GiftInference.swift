import Foundation

/// The one icon and price inference a gift sheet runs at a time: a pause in typing, then a request, then its
/// answer. It owns that lifecycle; what the answer changes in the sheet is up to the caller. The caller
/// cancels it whenever the gift's name changes, so an inference that still waits is always for the current name.
@MainActor
final class GiftInference {
    private enum Stage {
        case idle
        case scheduled(GiftInferenceName, currency: @MainActor () -> SupportedCurrency)
        case sent(GiftIconRequest)
    }

    /// The running inference or the last one that finished, for tests to await; nil once it was cancelled or
    /// handed over.
    private(set) var task: Task<Void, Never>?
    private var stage = Stage.idle
    private let suggestGift: SuggestGiftUseCase

    init(suggestGift: SuggestGiftUseCase) {
        self.suggestGift = suggestGift
    }

    /// What the inference waits for, or nil when it has answered or none runs. Its `task` is nil until the
    /// request is sent; another owner can then still send it, in the currency it would have now.
    var request: GiftIconRequest? {
        switch stage {
        case .idle: nil
        case .scheduled(let name, let currency):
            GiftIconRequest(name: name, currency: currency(), startedAt: Date(), task: nil)
        case .sent(let request): request
        }
    }

    /// Asks the model about `name` after a pause, instead of whatever was running. `currency` is read when the
    /// request is sent, right after `onSend`, or earlier by whoever reads the unsent `request`. `onAnswer` gets
    /// the answer (nil when the request failed) once nothing waits any more. A cancelled or handed over
    /// inference calls neither.
    func start(
        _ name: GiftInferenceName,
        after delay: Duration,
        currency: @escaping @MainActor () -> SupportedCurrency,
        onSend: @escaping @MainActor () -> Void,
        onAnswer: @escaping @MainActor (GiftIntelligenceResult?, GiftIconRequest) -> Void
    ) {
        cancel()
        stage = .scheduled(name, currency: currency)
        task = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            onSend()
            // The callback may have cancelled or replaced this inference.
            guard !Task.isCancelled else { return }
            let startedAt = Date()
            let sentCurrency = currency()
            let suggestGift = suggestGift
            // A separate task, so that it can be handed over instead of being cut off with this one.
            let answer = Task { await suggestGift.intelligentSuggestion(for: name.text, currency: sentCurrency) }
            let request = GiftIconRequest(name: name, currency: sentCurrency, startedAt: startedAt, task: answer)
            stage = .sent(request)
            let result = await answer.value
            guard !Task.isCancelled else { return }
            stage = .idle
            onAnswer(result, request)
        }
    }

    /// Stops following the inference but leaves a request already sent running for its new owner, who took
    /// `request` before.
    func handOver() {
        task?.cancel()
        task = nil
        stage = .idle
    }

    /// Stops the inference, including a request already sent.
    func cancel() {
        if case .sent(let request) = stage { request.task?.cancel() }
        handOver()
    }
}
