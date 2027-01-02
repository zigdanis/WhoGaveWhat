import Foundation
import Testing

@testable import WhoGaveWhat

struct AddGiftStartTests {
    private let people = [
        Person(id: "anton", name: "Anton", colorHex: 0x7A5CCB),
        Person(id: "maria", name: "Maria", colorHex: 0x0E7C8C)
    ]
    private let createdAt = Date(timeIntervalSince1970: 1_700_000_000)
    private let date = Date(timeIntervalSince1970: 1_700_500_000)

    private func gift(emojiPickedByUser: Bool, value: Double = 12.9) -> Gift {
        Gift(
            id: "scarf", emoji: "🧣", name: "Scarf", giverID: "maria", recipientID: "anton",
            paidByYou: true, occasion: "Birthday", date: date, value: value, currency: .rub,
            createdAt: createdAt, emojiPickedByUser: emojiPickedByUser)
    }

    private func prefilled(_ personID: String, selfPersonID: String? = "anton") -> AddGiftDraft {
        AddGiftStart.prefilled(personID: personID, people: people, selfPersonID: selfPersonID, defaultCurrency: .rub)
    }

    @Test func aNewGiftStartsBlankInTheDefaultCurrency() {
        let draft = AddGiftStart.blank(defaultCurrency: .rub)
        var expected = AddGiftDraft()
        expected.price = GiftPrice(currency: .rub)
        expected.date = draft.date

        #expect(draft == expected)
    }

    @Test func anEditedGiftFillsTheDraftFromTheGift() {
        let draft = AddGiftStart.editing(gift(emojiPickedByUser: true))

        #expect(draft.name == "Scarf")
        #expect(draft.price.shownValue == 12)
        #expect(draft.price.isEntered)
        #expect(draft.price.currency == .rub)
        #expect(draft.fromID == "maria")
        #expect(draft.toID == "anton")
        #expect(draft.paidByYou)
        #expect(draft.occasion == "Birthday")
        #expect(draft.date == date)
        #expect(draft.createdAt == createdAt)
    }

    @Test(arguments: [9_100_000_000_000_000_000, Double(Int.max)])
    func aHugeStoredAmountOpensAndIsSavedUnchanged(value: Double) throws {
        let draft = AddGiftStart.editing(gift(emojiPickedByUser: true, value: value))
        #expect(Double(try #require(draft.price.shownValue)) == value)
    }

    @Test func aPickedEmojiStaysTheDraftsOwn() {
        let draft = AddGiftStart.editing(gift(emojiPickedByUser: true))

        #expect(draft.icon.picked == "🧣")
        #expect(draft.icon.inferred == nil)
        #expect(!draft.icon.keepsStored)
    }

    @Test func anInferredEmojiIsTheStoredOne() {
        let draft = AddGiftStart.editing(gift(emojiPickedByUser: false))

        #expect(draft.icon.picked == nil)
        #expect(draft.icon.inferred == "🧣")
        #expect(draft.icon.keepsStored)
    }

    @Test func thePersonGivesToTheViewpoint() {
        let draft = prefilled("maria")

        #expect(draft.fromID == "maria")
        #expect(draft.toID == "anton")
        #expect(draft.price.currency == .rub)
    }

    @Test func theViewpointsOwnScreenMakesThemTheRecipient() {
        let draft = prefilled("anton")

        #expect(draft.fromID == nil)
        #expect(draft.toID == "anton")
    }

    @Test func withoutAViewpointOnlyThePersonIsChosen() {
        #expect(prefilled("maria", selfPersonID: nil).fromID == "maria")
        #expect(prefilled("maria", selfPersonID: nil).toID == nil)
        #expect(prefilled("maria", selfPersonID: "gone").toID == nil)
    }

    @Test func anUnknownPersonLeavesTheGiftBlank() {
        let draft = prefilled("gone")

        #expect(draft.fromID == nil)
        #expect(draft.toID == nil)
        #expect(draft.price.currency == .rub)
    }
}
