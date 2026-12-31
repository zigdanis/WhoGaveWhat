import Foundation
import Testing

@testable import WhoGaveWhat

struct GiftIconTests {
    private func gift(_ emoji: String = "🧣", pickedByUser: Bool = false) -> Gift {
        Gift(
            id: "scarf", emoji: emoji, name: "Scarf", giverID: "maria", recipientID: "anton",
            paidByYou: true, occasion: "Birthday", date: Date(timeIntervalSince1970: 1_700_500_000), value: 12,
            currency: .usd, createdAt: Date(timeIntervalSince1970: 1_700_000_000), emojiPickedByUser: pickedByUser)
    }

    @Test func thePickWinsOverTheAnswerAndTheAnswerOverTheFallback() {
        var icon = GiftIcon()
        #expect(icon.shown(fallback: "🎁") == "🎁")
        #expect(icon.automatic(fallback: "🎁") == "🎁")
        #expect(!icon.isPicked)
        #expect(!icon.keepsStored)

        icon.answered("🎸")
        #expect(icon.shown(fallback: "🎁") == "🎸")
        #expect(icon.automatic(fallback: "🎁") == "🎸")

        icon.pick("🐶")
        #expect(icon.isPicked)
        #expect(icon.shown(fallback: "🎁") == "🐶")
        #expect(icon.automatic(fallback: "🎁") == "🎸")
    }

    @Test func anAnswerAfterAPickIsIgnored() {
        var icon = GiftIcon()
        icon.pick("🐶")
        icon.answered("🎸")
        #expect(icon.picked == "🐶")
        #expect(icon.inferred == nil)
    }

    @Test func renamingANewGiftDropsTheAnswerForTheEarlierName() {
        for hasKeywordMatch in [true, false] {
            var icon = GiftIcon()
            icon.answered("🎸")
            icon.renamed(hasKeywordMatch: hasKeywordMatch)
            #expect(icon == GiftIcon())
        }
    }

    @Test func renamingAnEditedGiftKeepsTheStoredIconUnlessAKeywordMatches() {
        var icon = GiftIcon(editing: gift())
        #expect(icon.shown(fallback: "🎁") == "🧣")
        #expect(icon.keepsStored)

        icon.renamed(hasKeywordMatch: false)
        #expect(icon.shown(fallback: "🎁") == "🧣")
        #expect(icon.keepsStored)

        icon.renamed(hasKeywordMatch: true)
        #expect(icon.shown(fallback: "🍷") == "🍷")
        #expect(!icon.keepsStored)

        icon.renamed(hasKeywordMatch: false)
        #expect(icon.shown(fallback: "🎁") == "🧣")
        #expect(icon.keepsStored)
    }

    @Test func aHandPickedIconStaysPickedAndIsNeverTheStoredOne() {
        var icon = GiftIcon(editing: gift(pickedByUser: true))
        #expect(icon.picked == "🧣")
        #expect(icon.inferred == nil)
        #expect(!icon.keepsStored)

        icon.renamed(hasKeywordMatch: false)
        #expect(icon.picked == "🧣")
        #expect(icon.inferred == nil)
    }

    @Test func anAnswerEqualToTheStoredIconStillReplacesIt() {
        var icon = GiftIcon(editing: gift())
        icon.answered("🧣")
        #expect(icon.inferred == "🧣")
        #expect(!icon.keepsStored)
    }

    @Test func aPickEndsKeepingTheStoredIcon() {
        var icon = GiftIcon(editing: gift())
        icon.pick("🐶")
        #expect(!icon.keepsStored)
        #expect(icon.automatic(fallback: "🎁") == "🧣")

        // A rename still decides the automatic icon behind the pick.
        icon.renamed(hasKeywordMatch: true)
        #expect(icon.shown(fallback: "🍷") == "🐶")
        #expect(icon.automatic(fallback: "🍷") == "🍷")
    }

    @Test func aLateStoredIconIsTakenOnlyWhileTheIconIsKept() {
        let icon = GiftIcon(editing: gift())
        let kept = icon.keepingStored(from: gift("🧤"))
        #expect(kept.shown(fallback: "🎁") == "🧤")
        #expect(!kept.isPicked)
        #expect(kept.keepsStored)
        #expect(icon.keepingStored(from: gift("🧤", pickedByUser: true)) == icon)

        var answered = icon
        answered.answered("🎸")
        #expect(answered.keepingStored(from: gift("🧤")) == answered)
        var picked = icon
        picked.pick("🐶")
        #expect(picked.keepingStored(from: gift("🧤")) == picked)
        #expect(GiftIcon().keepingStored(from: gift("🧤")) == GiftIcon())
    }
}
