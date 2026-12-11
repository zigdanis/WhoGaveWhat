import Testing

@testable import WhoGaveWhat

struct GiftPriceTests {
    private func price(
        value: Int? = nil, touched: Bool = false, estimate: Int? = nil,
        estimateCurrency: SupportedCurrency? = nil, currency: SupportedCurrency = .usd
    ) -> GiftPrice {
        GiftPrice(
            value: value, valueTouched: touched, estimatedValue: estimate,
            estimatedCurrency: estimateCurrency, currency: currency)
    }

    @Test func anUntouchedEstimateStandsInForTheValueInItsOwnCurrency() {
        let untouched = price(value: 40, estimate: 2_500, estimateCurrency: .rub)
        #expect(untouched.showsEstimate)
        #expect(untouched.shownValue == 2_500)
        #expect(untouched.savedValue == 2_500)
        #expect(untouched.savedCurrency == .rub)
        #expect(untouched.source == .estimate)
    }

    @Test func anEstimateWithoutItsOwnCurrencyIsInTheGiftsCurrency() {
        #expect(price(estimate: 30, currency: .rub).savedCurrency == .rub)
    }

    @Test func theUsersValueWinsEvenWhenEmpty() {
        let typed = price(value: 70, touched: true, estimate: 2_500, estimateCurrency: .rub)
        #expect(!typed.showsEstimate)
        #expect(typed.shownValue == 70)
        #expect(typed.savedValue == 70)
        #expect(typed.savedCurrency == .usd)
        #expect(typed.source == .user)

        let cleared = price(touched: true, estimate: 2_500, estimateCurrency: .rub)
        #expect(!cleared.showsEstimate)
        #expect(cleared.shownValue == nil)
        #expect(cleared.savedValue == 0)
        #expect(cleared.savedCurrency == .usd)
        #expect(cleared.source == .none)
    }

    @Test func aZeroFromTheUserIsNoValueButAZeroEstimateIsStillAnEstimate() {
        #expect(price(value: 0, touched: true).source == .none)
        #expect(price(estimate: 0).source == .estimate)
        #expect(price(estimate: 0).showsEstimate)
    }

    @Test func withoutAnEstimateOrAnEditThereIsNoValue() {
        let empty = price(value: 40)
        #expect(!empty.showsEstimate)
        #expect(empty.shownValue == nil)
        #expect(empty.savedValue == 0)
        #expect(empty.savedCurrency == .usd)
        #expect(empty.source == .none)
    }

    @Test func theDraftAndTheSaveInputReadTheSamePrice() {
        var draft = AddGiftDraft()
        draft.value = 12
        draft.estimatedValue = 900
        draft.estimatedCurrency = .rub
        draft.currency = .usd
        #expect(draft.price == price(value: 12, estimate: 900, estimateCurrency: .rub, currency: .usd))

        var input = makeGiftInput(name: "Book set", fromID: "igor", toID: "you")
        input.value = 5
        input.valueTouched = true
        input.estimatedValue = 900
        input.estimatedCurrency = .rub
        input.currency = .rub
        #expect(input.price == price(value: 5, touched: true, estimate: 900, estimateCurrency: .rub, currency: .rub))
    }
}
