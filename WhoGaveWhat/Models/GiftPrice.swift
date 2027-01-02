import Foundation

/// A gift's price as the gift sheet holds it: the value the user entered, or else the estimate inferred from
/// the name. It owns the rules for which of them is shown and saved, and for which answers still count.
struct GiftPrice: Equatable {
    private enum Amount: Equatable {
        case nothing
        /// Inferred from the name, always in `currency`.
        case estimate(Int)
        /// The user's own value, even an empty one. It never goes back to an estimate.
        case entered(Int?)
    }

    private var amount: Amount
    /// The currency of the gift's value.
    private(set) var currency: SupportedCurrency

    /// A new gift: nothing is entered or estimated yet.
    init(currency: SupportedCurrency) {
        amount = .nothing
        self.currency = currency
    }

    /// An edited gift: its stored value counts as entered, so no estimate replaces it.
    init(editing gift: Gift) {
        // Earlier versions stored `Int.max` as 2^63, which does not fit `Int`; `Int.max` saves as 2^63 again.
        amount = .entered(Int(exactly: gift.value.rounded(.towardZero)) ?? .max)
        currency = gift.currency
    }

    /// True once the value is the user's: edited in this sheet, or stored with the gift the sheet opened.
    var isEntered: Bool {
        if case .entered = amount { true } else { false }
    }

    /// True while the shown value is the inferred estimate rather than something the user entered.
    var showsEstimate: Bool {
        if case .estimate = amount { true } else { false }
    }

    /// The value the sheet shows, if any: the user's, or else the estimate.
    var shownValue: Int? {
        switch amount {
        case .nothing: nil
        case .estimate(let value): value
        case .entered(let value): value
        }
    }

    /// The shown value as the text of the price field.
    var text: String { shownValue.map(String.init) ?? "" }

    /// The value the gift is saved with. By design an untouched estimate is saved, so gifts get
    /// approximate amounts instead of 0; once the user edits the field, their value (even empty = 0) wins.
    var savedValue: Int { shownValue ?? 0 }

    /// Where the saved value came from, for analytics: an empty or zero value of the user's counts as none,
    /// while any untouched estimate counts as one.
    var source: GiftValueSource {
        switch amount {
        case .nothing: .none
        case .estimate: .estimate
        case .entered(let value): (value ?? 0) > 0 ? .user : .none
        }
    }

    /// Makes what the user typed the value. Text without a number in it is an empty value.
    mutating func enter(_ text: String) {
        // 15 digits always fit `Int`, a `Double` without rounding, and `DataBackup.maximumValue`.
        amount = .entered(Int(text.filter(\.isNumber).prefix(15)))
    }

    /// True while an answer asked for in `currency` would be used: the user has neither entered a value nor
    /// switched to another currency.
    func accepts(answerIn currency: SupportedCurrency) -> Bool { !isEntered && currency == self.currency }

    /// The model answered for the current name with `value` in `currency`, or without a price, which clears an
    /// earlier estimate. Changes nothing when the answer is not accepted.
    mutating func answered(_ value: Int?, in currency: SupportedCurrency) {
        guard accepts(answerIn: currency) else { return }
        amount = value.map(Amount.estimate) ?? .nothing
    }

    /// Drops an estimate that no longer fits the name; an entered value stays.
    mutating func clearEstimate() {
        if showsEstimate { amount = .nothing }
    }

    /// An entered number keeps its digits and now means the new currency; an estimate was for the old one,
    /// so it is dropped. Switching to the same currency changes nothing.
    mutating func switchCurrency(to currency: SupportedCurrency) {
        guard currency != self.currency else { return }
        clearEstimate()
        self.currency = currency
    }
}
