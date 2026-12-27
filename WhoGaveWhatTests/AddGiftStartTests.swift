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

    private func prefilled(_ personID: String, selfPersonID: String? = "anton") -> AddGiftStart {
        .prefilled(personID: personID, people: people, selfPersonID: selfPersonID, defaultCurrency: .rub)
    }

    @Test func aNewGiftStartsBlankInTheDefaultCurrency() {
        let start = AddGiftStart.blank(defaultCurrency: .rub)
        var expected = AddGiftDraft()
        expected.currency = .rub
        expected.date = start.draft.date

        #expect(start.draft == expected)
        #expect(start.storedEmoji == nil)
    }

    @Test func anEditedGiftFillsTheDraftFromTheGift() {
        let start = AddGiftStart.editing(gift(emojiPickedByUser: true))

        #expect(start.draft.name == "Scarf")
        #expect(start.draft.value == 12)
        #expect(start.draft.valueTouched)
        #expect(start.draft.currency == .rub)
        #expect(start.draft.fromID == "maria")
        #expect(start.draft.toID == "anton")
        #expect(start.draft.paidByYou)
        #expect(start.draft.occasion == "Birthday")
        #expect(start.draft.date == date)
        #expect(start.draft.createdAt == createdAt)
    }

    @Test(arguments: [9_100_000_000_000_000_000, Double(Int.max)])
    func aHugeStoredAmountOpensAndIsSavedUnchanged(value: Double) throws {
        let start = AddGiftStart.editing(gift(emojiPickedByUser: true, value: value))
        #expect(Double(try #require(start.draft.value)) == value)
    }

    @Test func aPickedEmojiStaysTheDraftsOwn() {
        let start = AddGiftStart.editing(gift(emojiPickedByUser: true))

        #expect(start.draft.emoji == "🧣")
        #expect(start.draft.aiEmoji == nil)
        #expect(start.storedEmoji == nil)
    }

    @Test func anInferredEmojiIsTheStoredOne() {
        let start = AddGiftStart.editing(gift(emojiPickedByUser: false))

        #expect(start.draft.emoji == nil)
        #expect(start.draft.aiEmoji == "🧣")
        #expect(start.storedEmoji == "🧣")
    }

    @Test func thePersonGivesToTheViewpoint() {
        let start = prefilled("maria")

        #expect(start.draft.fromID == "maria")
        #expect(start.draft.toID == "anton")
        #expect(start.draft.currency == .rub)
    }

    @Test func theViewpointsOwnScreenMakesThemTheRecipient() {
        let start = prefilled("anton")

        #expect(start.draft.fromID == nil)
        #expect(start.draft.toID == "anton")
    }

    @Test func withoutAViewpointOnlyThePersonIsChosen() {
        #expect(prefilled("maria", selfPersonID: nil).draft.fromID == "maria")
        #expect(prefilled("maria", selfPersonID: nil).draft.toID == nil)
        #expect(prefilled("maria", selfPersonID: "gone").draft.toID == nil)
    }

    @Test func anUnknownPersonLeavesTheGiftBlank() {
        let start = prefilled("gone")

        #expect(start.draft.fromID == nil)
        #expect(start.draft.toID == nil)
        #expect(start.draft.currency == .rub)
    }
}
