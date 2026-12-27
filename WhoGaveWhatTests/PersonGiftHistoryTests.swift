import Foundation
import Testing

@testable import WhoGaveWhat

struct PersonGiftHistoryTests {
    private func gift(_ id: String, from giverID: String, to recipientID: String, daysAgo: Int = 0) -> Gift {
        let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: AppDate.today)!
        return Gift(
            id: id, emoji: "🎁", name: id, giverID: giverID, recipientID: recipientID,
            paidByYou: false, occasion: "", date: date, value: 10, currency: .usd, createdAt: date)
    }

    private var gifts: [Gift] {
        [
            gift("old-in", from: "maria", to: "igor", daysAgo: 30),
            gift("other", from: "maria", to: "olga", daysAgo: 1),
            gift("new-out", from: "igor", to: "olga", daysAgo: 2),
            gift("mid-in", from: "olga", to: "igor", daysAgo: 10)
        ]
    }

    @Test func listsNewestFirst() {
        let history = PersonGiftHistory(personID: "igor", gifts: gifts)
        #expect(history.all.map(\.id) == ["new-out", "mid-in", "old-in"])
    }

    @Test func splitsReceivedFromGiven() {
        let history = PersonGiftHistory(personID: "igor", gifts: gifts)
        #expect(history.received.map(\.id) == ["mid-in", "old-in"])
        #expect(history.given.map(\.id) == ["new-out"])
    }

    @Test func aGiftToThemselvesCountsAsGiven() {
        let history = PersonGiftHistory(personID: "igor", gifts: [gift("self", from: "igor", to: "igor")])
        #expect(history.all.map(\.id) == ["self"])
        #expect(history.given.map(\.id) == ["self"])
        #expect(history.received.isEmpty)
    }

    @Test func eachFilterShowsItsPart() {
        let history = PersonGiftHistory(personID: "igor", gifts: gifts)
        #expect(history.gifts(for: .all) == history.all)
        #expect(history.gifts(for: .received) == history.received)
        #expect(history.gifts(for: .given) == history.given)
        #expect(PersonGiftFilter.allCases.map(\.rawValue) == ["all", "received", "given"])
    }

    @Test func deletionTextNamesThePersonAndTheirGifts() {
        let message = PersonDeletionText.message(name: "Igor", giftsCount: 7)
        #expect(message.contains("Igor"))
        #expect(message.contains("7"))
        #expect(PersonDeletionText.actionLabel(giftsCount: 7).contains("7"))
    }

    @Test func deletionTextWithoutGiftsMentionsNoCount() {
        #expect(PersonDeletionText.message(name: "Igor", giftsCount: 0).contains("Igor"))
        #expect(!PersonDeletionText.message(name: "Igor", giftsCount: 0).contains("0"))
        #expect(!PersonDeletionText.actionLabel(giftsCount: 0).contains("0"))
    }
}
