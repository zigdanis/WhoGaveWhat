import Foundation
import Testing

@testable import WhoGaveWhat

struct GiftPriceTests {
    private func estimated(_ value: Int, in currency: SupportedCurrency = .usd) -> GiftPrice {
        var price = GiftPrice(currency: currency)
        price.answered(value, in: currency)
        return price
    }

    private func entered(_ text: String, over price: GiftPrice = GiftPrice(currency: .usd)) -> GiftPrice {
        var price = price
        price.enter(text)
        return price
    }

    private func stored(_ value: Double) -> GiftPrice {
        GiftPrice(
            editing: Gift(
                id: "scarf", emoji: "🧣", name: "Scarf", giverID: "maria", recipientID: "anton",
                paidByYou: true, occasion: "Birthday", date: Date(timeIntervalSince1970: 1_700_500_000), value: value,
                currency: .rub, createdAt: Date(timeIntervalSince1970: 1_700_000_000)))
    }

    @Test func aNewGiftHasNoValue() {
        let price = GiftPrice(currency: .rub)
        #expect(!price.isEntered)
        #expect(!price.showsEstimate)
        #expect(price.shownValue == nil)
        #expect(price.text.isEmpty)
        #expect(price.savedValue == 0)
        #expect(price.currency == .rub)
        #expect(price.source == .none)
    }

    @Test func anEstimateStandsInForTheValue() {
        let price = estimated(2_500, in: .rub)
        #expect(!price.isEntered)
        #expect(price.showsEstimate)
        #expect(price.shownValue == 2_500)
        #expect(price.text == "2500")
        #expect(price.savedValue == 2_500)
        #expect(price.currency == .rub)
        #expect(price.source == .estimate)
    }

    @Test func theUsersValueWinsEvenWhenEmpty() {
        let typed = entered("70", over: estimated(2_500))
        #expect(typed.isEntered)
        #expect(!typed.showsEstimate)
        #expect(typed.shownValue == 70)
        #expect(typed.text == "70")
        #expect(typed.savedValue == 70)
        #expect(typed.source == .user)

        let emptied = entered("", over: estimated(2_500))
        #expect(emptied.isEntered)
        #expect(!emptied.showsEstimate)
        #expect(emptied.shownValue == nil)
        #expect(emptied.text.isEmpty)
        #expect(emptied.savedValue == 0)
        #expect(emptied.source == .none)
    }

    @Test func aZeroFromTheUserIsNoValueButAZeroEstimateIsStillAnEstimate() {
        #expect(entered("0").source == .none)
        #expect(entered("0").text == "0")
        #expect(estimated(0).source == .estimate)
        #expect(estimated(0).showsEstimate)
    }

    @Test func onlyTheFirst15DigitsOfTheTextCount() {
        #expect(entered("$1,2a50").shownValue == 1_250)
        #expect(entered("9223372036854775807").shownValue == 922_337_203_685_477)
    }

    @Test(arguments: ["abc", "٣٤", "½"])
    func textWithoutAUsableNumberIsAnEnteredEmptyValue(text: String) {
        let price = entered(text, over: estimated(2_500))
        #expect(price.isEntered)
        #expect(price.shownValue == nil)
        #expect(price.savedValue == 0)
    }

    @Test(arguments: ["70", ""])
    func anAnswerAfterTypingIsIgnored(text: String) {
        var price = entered(text)
        #expect(!price.accepts(answerIn: .usd))
        price.answered(2_500, in: .usd)
        #expect(price == entered(text))
    }

    @Test func anAnswerForAnotherCurrencyIsIgnored() {
        var price = estimated(30)
        #expect(price.accepts(answerIn: .usd))
        #expect(!price.accepts(answerIn: .rub))
        price.answered(2_500, in: .rub)
        price.answered(nil, in: .rub)
        #expect(price == estimated(30))
    }

    @Test func anAnswerWithoutAPriceOrClearingDropsOnlyAnEstimate() {
        var answered = estimated(30)
        answered.answered(nil, in: .usd)
        #expect(answered == GiftPrice(currency: .usd))

        var cleared = estimated(30)
        cleared.clearEstimate()
        #expect(cleared == GiftPrice(currency: .usd))

        var typed = entered("70")
        typed.clearEstimate()
        #expect(typed == entered("70"))
    }

    @Test func aCurrencySwitchKeepsTheUsersDigitsButDropsAnEstimate() {
        var typed = entered("70")
        typed.switchCurrency(to: .rub)
        #expect(typed == entered("70", over: GiftPrice(currency: .rub)))

        var price = estimated(30)
        price.switchCurrency(to: .usd)
        #expect(price == estimated(30))
        price.switchCurrency(to: .rub)
        #expect(price == GiftPrice(currency: .rub))
        #expect(price.accepts(answerIn: .rub))
    }

    @Test func aStoredValueCountsAsEntered() {
        var price = stored(12.9)
        #expect(price.isEntered)
        #expect(price.shownValue == 12)
        #expect(price.currency == .rub)
        #expect(price.source == .user)
        price.answered(2_500, in: .rub)
        #expect(price.shownValue == 12)
        #expect(stored(0).source == .none)
    }

    @Test(arguments: [9_100_000_000_000_000_000, Double(Int.max)])
    func aHugeStoredAmountIsSavedUnchanged(value: Double) {
        #expect(Double(stored(value).savedValue) == value)
    }
}
