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

    private func gift(emojiPickedByUser: Bool) -> Gift {
        Gift(
            id: "scarf", emoji: "🧣", name: "Scarf", giverID: "maria", recipientID: "anton",
            paidByYou: true, occasion: "Birthday", date: date, value: 12.9, currency: .rub,
            createdAt: createdAt, emojiPickedByUser: emojiPickedByUser)
    }

    private func start(
        _ route: GiftSheetRoute,
        gifts: [Gift] = [],
        selfPersonID: String? = "anton",
        defaultCurrency: SupportedCurrency = .usd
    ) -> AddGiftStart {
        AddGiftStart(
            route: route, gifts: gifts, people: people, selfPersonID: selfPersonID,
            defaultCurrency: defaultCurrency)
    }

    @Test func aNewGiftStartsBlankInTheDefaultCurrency() {
        let start = start(.create, defaultCurrency: .rub)
        var expected = AddGiftDraft()
        expected.currency = .rub

        #expect(start.draft == expected)
        #expect(start.storedEmoji == nil)
    }

    @Test func anEditedGiftFillsTheDraftFromTheGift() {
        let start = start(.edit(giftID: "scarf"), gifts: [gift(emojiPickedByUser: true)], defaultCurrency: .usd)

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

    @Test func aPickedEmojiStaysTheDraftsOwn() {
        let start = start(.edit(giftID: "scarf"), gifts: [gift(emojiPickedByUser: true)])

        #expect(start.draft.emoji == "🧣")
        #expect(start.draft.aiEmoji == nil)
        #expect(start.storedEmoji == nil)
    }

    @Test func anInferredEmojiIsTheStoredOne() {
        let start = start(.edit(giftID: "scarf"), gifts: [gift(emojiPickedByUser: false)])

        #expect(start.draft.emoji == nil)
        #expect(start.draft.aiEmoji == "🧣")
        #expect(start.storedEmoji == "🧣")
    }

    @Test func aMissingEditedGiftStartsBlank() {
        let start = start(.edit(giftID: "gone"), gifts: [gift(emojiPickedByUser: false)], defaultCurrency: .rub)

        #expect(start.draft.name.isEmpty)
        #expect(start.draft.currency == .rub)
        #expect(start.draft.fromID == nil)
        #expect(start.storedEmoji == nil)
    }

    @Test func thePersonGivesToTheViewpoint() {
        let start = start(.createWithPerson(personID: "maria"))

        #expect(start.draft.fromID == "maria")
        #expect(start.draft.toID == "anton")
    }

    @Test func theViewpointsOwnScreenMakesThemTheRecipient() {
        let start = start(.createWithPerson(personID: "anton"))

        #expect(start.draft.fromID == nil)
        #expect(start.draft.toID == "anton")
    }

    @Test func withoutAViewpointOnlyThePersonIsChosen() {
        #expect(start(.createWithPerson(personID: "maria"), selfPersonID: nil).draft.fromID == "maria")
        #expect(start(.createWithPerson(personID: "maria"), selfPersonID: nil).draft.toID == nil)
        #expect(start(.createWithPerson(personID: "maria"), selfPersonID: "gone").draft.toID == nil)
    }

    @Test func anUnknownPersonLeavesBothSidesEmpty() {
        let start = start(.createWithPerson(personID: "gone"))

        #expect(start.draft.fromID == nil)
        #expect(start.draft.toID == nil)
    }
}
