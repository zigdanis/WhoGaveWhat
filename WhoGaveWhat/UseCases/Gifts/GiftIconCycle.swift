import Foundation

/// The icons a tap on the gift's icon cycles through for the current name, and where each tap lands.
/// It holds the suggested icons and the icon shown at the first tap, and decides what a tap does before the
/// model answered for the name. Sending the request, showing the chosen icon and analytics stay with the gift sheet.
struct GiftIconCycle: Equatable {
    /// The default gift icon; every cycle ends with it.
    static let defaultEmoji = "🎁"

    /// One tap's result: the icon to show, its position in the cycle and whether the cycle came from suggestions.
    struct Step: Equatable {
        let emoji: String
        let position: Int
        let fromAI: Bool
    }

    /// What a tap on the icon does (see `tap(showing:name:canAsk:request:)`).
    enum TapAction: Equatable {
        /// Show the icon after this one in the cycle.
        case step(after: String)
        /// Nothing: an earlier tap already waits for the request's answer.
        case ignore
        /// The request already sent brings the icons; show that it is on its way.
        case showWaiting
        /// Ask the model right away.
        case ask
    }

    /// The icons a tap on the gift's icon cycles through, from the answer for the current name: its shown icon
    /// first, then the other candidates in score order, never the default gift. Empty until an answer with icons
    /// arrives; a later answer without ranked candidates (after a currency switch, say) keeps them, and a rename
    /// clears them.
    private(set) var alternatives: [String] = []
    /// The icon shown at the first tap for this name, so cycling without alternatives can return to it.
    private(set) var firstShown: String?
    /// The name the model has answered for, with or without icons or a price. A failed request (offline,
    /// rate limited, timed out) is no answer, so the next tap asks again.
    private var answeredName: GiftInferenceName?
    /// The icon shown when the icon was tapped before any answer had arrived; the answer moves on from it.
    private var waitingTap: String?

    /// True while a tap waits for the model's answer.
    var isWaiting: Bool { waitingTap != nil }

    /// Remembers the icon shown at the first tap for this name; later taps keep it.
    mutating func noteTap(showing shown: String) {
        if firstShown == nil { firstShown = shown }
    }

    /// What a tap on `shown` does. With suggestions, with an answer for `name` already in, or when the model
    /// can't be asked, the tap steps on right away. Otherwise it waits for the answer and remembers `shown`, so
    /// the answer moves one step from it; `request` is the inference for this name, if any. A later tap while
    /// waiting for that request changes nothing: the answer moves one step from the icon first tapped.
    mutating func tap(
        showing shown: String, name: GiftInferenceName, canAsk: Bool, request: GiftIconRequest?
    ) -> TapAction {
        noteTap(showing: shown)
        guard alternatives.isEmpty, answeredName != name, canAsk else { return .step(after: shown) }
        if waitingTap != nil, request != nil { return .ignore }
        waitingTap = shown
        return request?.task != nil ? .showWaiting : .ask
    }

    /// Takes the model's answer for `name`. A nil result (a failed request) is no answer.
    mutating func answer(_ result: GiftIntelligenceResult?, for name: GiftInferenceName) {
        guard let result else { return }
        answeredName = name
        absorb(result)
    }

    /// The icon a waiting tap was made on, if any; the tap no longer waits.
    mutating func takeWaitingTap() -> String? {
        defer { waitingTap = nil }
        return waitingTap
    }

    /// Takes the answer's icons. A known ranked list stays unless the new answer ranks candidates too: an answer
    /// with only an icon (the on-device model's, after a currency switch) would shorten the cycle to that icon.
    mutating func absorb(_ result: GiftIntelligenceResult) {
        guard !result.alternatives.isEmpty || alternatives.isEmpty else { return }
        let choices = Self.choices(for: result)
        if !choices.isEmpty { alternatives = choices }
    }

    /// Forgets the suggestions, the first tapped icon, the answered name and a waiting tap; a renamed gift starts
    /// a new cycle.
    mutating func reset() {
        self = GiftIconCycle()
    }

    /// The icon after `current` in the cycle, or nil when the cycle has nowhere to go. The cycle starts with the
    /// icon shown before the first tap, then the suggested icons in their order, then the default gift; without
    /// suggestions, the icon shown before cycling, the `automatic` one and the gift. Leading with the icon first
    /// shown keeps the best-ranked suggestion right after it, wherever the answer listed that icon (or when it
    /// listed it not at all). A composite answer keeps its own order instead (the composite, then its parts, then
    /// the others) with the icon first shown after them, and the first pick (`hasUserPick` false) moves to the
    /// composite from whatever icon was shown.
    func step(after current: String, automatic: String, hasUserPick: Bool) -> Step? {
        let fromAI = !alternatives.isEmpty
        let first = firstShown ?? current
        let composite = alternatives.first.flatMap { GiftEmoji.parts(of: $0).count > 1 ? $0 : nil }
        let shownFirst = [first].filter { $0 != Self.defaultEmoji }
        let candidates =
            !fromAI
            ? [first, automatic, Self.defaultEmoji]
            : composite == nil
                ? shownFirst + alternatives + [Self.defaultEmoji]
                : alternatives + shownFirst + [Self.defaultEmoji]
        var seen = Set<String>()
        let cycle = candidates.filter { seen.insert($0).inserted }
        guard cycle.count > 1 || cycle.first != current else { return nil }
        let picksComposite = composite != nil && current != composite && !hasUserPick
        let position = picksComposite ? 0 : cycle.firstIndex(of: current).map { ($0 + 1) % cycle.count } ?? 0
        return Step(emoji: cycle[position], position: position, fromAI: fromAI)
    }

    /// The answer's icons to cycle through, in the answer's own score order, with its icon added last when the
    /// list left it out. A composite icon leads instead: it is the answer's best, and a tap from any other icon
    /// should reach it first. `step(after:automatic:hasUserPick:)` puts the icon shown before the first tap in front, so the best-ranked
    /// other candidate always comes next. The gift is left out: the cycle always ends with it.
    private static func choices(for result: GiftIntelligenceResult) -> [String] {
        var seen: Set<String> = [defaultEmoji]
        let icon = result.emoji.map { [$0] } ?? []
        let isComposite = result.emoji.map { GiftEmoji.parts(of: $0).count > 1 } ?? false
        let ordered = isComposite ? icon + result.alternatives : result.alternatives + icon
        return ordered.filter { seen.insert($0).inserted }
    }
}
