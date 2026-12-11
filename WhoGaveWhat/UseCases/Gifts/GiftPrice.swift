import Foundation

/// A gift's price as the gift sheet holds it: the value the user typed, or else the estimate inferred
/// from the name. It owns the rule that an untouched estimate stands in for the value, so the sheet,
/// the save and the saved-gift analytics all read the same answer.
struct GiftPrice: Equatable {
    var value: Int?
    /// The user edited the value in this sheet; from then on their value wins, even an empty one.
    var valueTouched: Bool
    var estimatedValue: Int?
    /// The currency `estimatedValue` was asked for; nil means `currency`.
    var estimatedCurrency: SupportedCurrency?
    /// The currency of the gift's value.
    var currency: SupportedCurrency

    /// True while the shown value is the inferred estimate rather than something the user entered.
    var showsEstimate: Bool { !valueTouched && estimatedValue != nil }

    /// The value the gift would be saved with, if any: the user's, or else the estimate.
    var shownValue: Int? { valueTouched ? value : estimatedValue }

    /// The value the gift is saved with. By design an untouched estimate is saved, so gifts get
    /// approximate amounts instead of 0; once the user edits the field, their value (even empty = 0) wins.
    var savedValue: Int { shownValue ?? 0 }

    /// The currency the gift is saved in: an estimate keeps the currency it was asked for.
    var savedCurrency: SupportedCurrency { showsEstimate ? (estimatedCurrency ?? currency) : currency }

    /// Where the saved value came from, for analytics: an empty or zero value of the user's counts as none,
    /// while any untouched estimate counts as one.
    var source: GiftValueSource {
        if valueTouched { return (value ?? 0) > 0 ? .user : .none }
        return estimatedValue == nil ? .none : .estimate
    }
}

extension AddGiftDraft {
    var price: GiftPrice {
        GiftPrice(
            value: value, valueTouched: valueTouched, estimatedValue: estimatedValue,
            estimatedCurrency: estimatedCurrency, currency: currency)
    }
}

extension SaveGiftInput {
    var price: GiftPrice {
        GiftPrice(
            value: value, valueTouched: valueTouched, estimatedValue: estimatedValue,
            estimatedCurrency: estimatedCurrency, currency: currency)
    }
}
