import Foundation
import Testing

@testable import WhoGaveWhat

/// The **Late icon** rules through `PendingGiftIcons` alone: what a gift still waits for after a save,
/// what deleting gifts stops, and when an arriving icon is stored.
@MainActor
struct PendingGiftIconsTests {
    private func makeIcons(gateway: TestGiftGateway? = nil) -> PendingGiftIcons {
        PendingGiftIcons(
            suggestGift: SuggestGiftUseCase(intelligenceGateway: TestIntelligenceGateway()),
            giftGateway: gateway ?? TestGiftGateway())
    }

    private func makeGift(id: String = "g1", name: String = "Skateboard", pickedByUser: Bool = false) -> Gift {
        var gift = Gift(
            id: id, emoji: "🎁", name: name, giverID: "a", recipientID: "b", paidByYou: false,
            occasion: "Birthday", date: AppDate.today, value: 0, currency: .usd,
            createdAt: Date(timeIntervalSince1970: 0), lastSavedAt: Date(timeIntervalSince1970: 10))
        gift.emojiPickedByUser = pickedByUser
        return gift
    }

    /// A request already sent that answers `result` at once.
    private func answeringRequest(_ name: String, result: GiftIntelligenceResult?) -> GiftIconRequest {
        GiftIconRequest(
            name: GiftInferenceName(name), currency: .usd, startedAt: Date(), task: Task { result })
    }

    /// A request already sent that answers only when cancelled.
    private func waitingRequest(_ name: String) -> GiftIconRequest {
        GiftIconRequest(
            name: GiftInferenceName(name), currency: .usd, startedAt: Date(),
            task: Task {
                try? await Task.sleep(for: .seconds(60))
                return nil
            })
    }

    private func ignoreAnswer(_: GiftIntelligenceResult?, _: GiftIconRequest) {}

    @Test func aSaveWithARequestFollowsItAndHandsBackTheAnswer() async {
        let icons = makeIcons()
        let gift = makeGift()
        let result = GiftIntelligenceResult(emoji: "🛹", value: 120)
        var answers: [(GiftIntelligenceResult?, GiftInferenceName)] = []

        icons.giftSaved(gift, keepsStoredEmoji: false, iconRequest: answeringRequest("Skateboard", result: result)) {
            answers.append(($0, $1.name))
        }
        #expect(icons.contains(gift.id))

        await icons.task(for: gift.id)?.value
        #expect(!icons.contains(gift.id))
        #expect(answers.count == 1)
        #expect(answers.first?.0 == result)
        #expect(answers.first?.1 == GiftInferenceName("Skateboard"))
    }

    @Test func aNewerSaveReplacesTheOlderRequest() async {
        let icons = makeIcons()
        let gift = makeGift()
        var answered: [GiftInferenceName] = []

        let older = waitingRequest("Skate")
        icons.giftSaved(gift, keepsStoredEmoji: false, iconRequest: older) { answered.append($1.name) }
        let olderWait = icons.task(for: gift.id)
        icons.giftSaved(
            gift, keepsStoredEmoji: false,
            iconRequest: answeringRequest("Skateboard", result: GiftIntelligenceResult(emoji: "🛹", value: nil))
        ) { answered.append($1.name) }
        await icons.task(for: gift.id)?.value
        await olderWait?.value

        // The older request was cancelled and never answered.
        #expect(older.task?.isCancelled == true)
        #expect(answered == [GiftInferenceName("Skateboard")])
        #expect(icons.giftIDs.isEmpty)
    }

    @Test func aSaveThatKeepsTheStoredIconWaitsOnlyWhileTheIconStillFits() {
        let icons = makeIcons()
        let gift = makeGift()
        icons.giftSaved(gift, keepsStoredEmoji: false, iconRequest: waitingRequest("Skateboard"), onAnswer: ignoreAnswer)

        // Saved again unchanged: the pending icon still fits.
        icons.giftSaved(gift, keepsStoredEmoji: true, iconRequest: nil, onAnswer: ignoreAnswer)
        #expect(icons.contains(gift.id))

        // Renamed: the icon was asked for another name.
        icons.giftSaved(makeGift(name: "Bike"), keepsStoredEmoji: true, iconRequest: nil, onAnswer: ignoreAnswer)
        #expect(!icons.contains(gift.id))

        // A hand-picked icon is never replaced.
        icons.giftSaved(gift, keepsStoredEmoji: false, iconRequest: waitingRequest("Skateboard"), onAnswer: ignoreAnswer)
        icons.giftSaved(
            makeGift(pickedByUser: true), keepsStoredEmoji: true, iconRequest: nil, onAnswer: ignoreAnswer)
        #expect(!icons.contains(gift.id))
    }

    @Test func aSaveThatDecidedTheIconItselfStopsWaiting() {
        let icons = makeIcons()
        let gift = makeGift()
        icons.giftSaved(gift, keepsStoredEmoji: false, iconRequest: waitingRequest("Skateboard"), onAnswer: ignoreAnswer)

        icons.giftSaved(gift, keepsStoredEmoji: false, iconRequest: nil, onAnswer: ignoreAnswer)

        #expect(!icons.contains(gift.id))
    }

    @Test func removedGiftsStopWaiting() {
        let icons = makeIcons()
        for id in ["g1", "g2", "g3"] {
            icons.giftSaved(
                makeGift(id: id), keepsStoredEmoji: false, iconRequest: waitingRequest("Skateboard"),
                onAnswer: ignoreAnswer)
        }

        icons.giftsRemoved(["g1", "g3"])
        #expect(icons.giftIDs == ["g2"])

        icons.giftsRemoved(["g2"])
        #expect(icons.giftIDs.isEmpty)
    }

    @Test func applyingALateIconKeepsTheRestOfTheGift() throws {
        let gateway = TestGiftGateway()
        let icons = makeIcons(gateway: gateway)
        let gift = makeGift()
        let request = answeringRequest("Skateboard", result: nil)

        #expect(try icons.applyLateIcon("🛹", for: request, giftID: "g1", gifts: [gift]))
        var expected = gift
        expected.emoji = "🛹"
        #expect(gateway.gifts == [expected])

        // The same icon, another name or a picked icon change nothing.
        #expect(!(try icons.applyLateIcon("🛹", for: request, giftID: "g1", gifts: [expected])))
        #expect(!(try icons.applyLateIcon("🛹", for: answeringRequest("Bike", result: nil), giftID: "g1", gifts: [gift])))
        #expect(!(try icons.applyLateIcon("🛹", for: request, giftID: "g1", gifts: [makeGift(pickedByUser: true)])))
        #expect(!(try icons.applyLateIcon("🛹", for: request, giftID: "g2", gifts: [gift])))
    }

    @Test func anEditThatKeepsItsIconTakesTheStoredOne() {
        var stored = makeGift()
        stored.emoji = "🛹"
        var input = makeGiftInput(name: "Skateboard", fromID: "a", toID: "b")
        input.editingGiftID = "g1"
        input.aiEmoji = "🎁"
        input.keepsStoredEmoji = true

        #expect(input.keepingStoredIcon(of: [stored]).aiEmoji == "🛹")

        // A new gift, a picked icon, an icon chosen in the sheet or a gift no longer stored keep the input.
        var created = input
        created.editingGiftID = nil
        #expect(created.keepingStoredIcon(of: [stored]) == created)
        #expect(input.keepingStoredIcon(of: [makeGift(pickedByUser: true)]) == input)
        var chosen = input
        chosen.emoji = "🚲"
        #expect(chosen.keepingStoredIcon(of: [stored]) == chosen)
        #expect(input.keepingStoredIcon(of: []) == input)
        var replaced = input
        replaced.keepsStoredEmoji = false
        #expect(replaced.keepingStoredIcon(of: [stored]) == replaced)
    }
}
