import Foundation
import Testing

@testable import WhoGaveWhat

struct GiftInferenceNameTests {
    private func gift(named name: String, emojiPickedByUser: Bool = false) -> Gift {
        Gift(
            id: "g1", emoji: "🎁", name: name, giverID: "a", recipientID: "b", paidByYou: false,
            occasion: "Birthday", date: Date(timeIntervalSince1970: 0), value: 0, currency: .usd,
            createdAt: Date(timeIntervalSince1970: 0), emojiPickedByUser: emojiPickedByUser)
    }

    @Test func whitespaceAndNewlinesAroundTheNameAreIgnored() {
        #expect(GiftInferenceName(" \n\tToy car \n").text == "Toy car")
        #expect(GiftInferenceName(" \n\tToy car \n") == GiftInferenceName("Toy car"))
    }

    @Test func whitespaceInsideTheNameCounts() {
        #expect(GiftInferenceName("Toy  car").text == "Toy  car")
        #expect(GiftInferenceName("Toy  car") != GiftInferenceName("Toy car"))
        #expect(GiftInferenceName("Toy\ncar") != GiftInferenceName("Toy car"))
    }

    @Test func aNameNeedsTwoCharactersWithoutThePadding() {
        #expect(!GiftInferenceName("").isLongEnough)
        #expect(!GiftInferenceName("a").isLongEnough)
        #expect(!GiftInferenceName("  a\n").isLongEnough)
        // An emoji is one character, however many code units it takes.
        #expect(!GiftInferenceName("🛹").isLongEnough)
        #expect(GiftInferenceName("ab").isLongEnough)
    }

    @Test func anIconFitsTheGiftWhileItsNameIsTheSame() {
        let name = GiftInferenceName("Skateboard")
        #expect(name.iconStillFits(gift(named: "Skateboard")))
        // Saving trims only spaces, so a stored name can end with a newline.
        #expect(name.iconStillFits(gift(named: "Skateboard\n")))
        #expect(!name.iconStillFits(gift(named: "Longboard")))
    }

    @Test func anIconNeverFitsAGiftWithAHandPickedOne() {
        let name = GiftInferenceName("Skateboard")
        #expect(!name.iconStillFits(gift(named: "Skateboard", emojiPickedByUser: true)))
    }
}
