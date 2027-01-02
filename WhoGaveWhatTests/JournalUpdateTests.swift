import Foundation
import Testing
@testable import WhoGaveWhat

/// Storing agents' changes: what the app fills in, and the one save that writes them.
@MainActor
struct JournalUpdateTests {
    private typealias Samples = JournalSamples

    private static let photo = Data([0xFF, 0xD8, 0xFF, 0x01])
    private static let birthday = Birthday(month: 5, day: 12)

    private let store: SwiftDataStore
    private let people: SwiftDataPeopleGateway
    private let gifts: SwiftDataGiftGateway

    init() throws {
        store = try SwiftDataStore(inMemory: true)
        people = SwiftDataPeopleGateway(context: store.context)
        gifts = SwiftDataGiftGateway(context: store.context)
        for (index, name) in ["Anna", "Boris", "Clara"].enumerated() {
            try people.createPerson(id: name.lowercased(), name: name, colorHex: 0x12805C, sortIndex: index)
        }
        try people.updatePerson(id: "anna", name: "Anna", imageData: Self.photo, birthday: Self.birthday)
        try gifts.save(gift("book", from: "anna", to: "boris"))
        try gifts.save(gift("tea", from: "clara", to: "anna"))
    }

    private func gift(_ id: String, from giver: String, to recipient: String) -> Gift {
        Gift(
            id: id, emoji: "🎁", name: id, giverID: giver, recipientID: recipient, paidByYou: false, occasion: "Birthday",
            date: Date(timeIntervalSince1970: 1_780_000_000), value: 20, currency: .usd,
            createdAt: Date(timeIntervalSince1970: 1_780_000_000))
    }

    private func update(_ changes: [JournalChange]) throws -> JournalUpdate {
        JournalUpdate(
            JournalEdits(changes: changes), people: try people.loadPeople().people, gifts: try gifts.loadGifts(),
            defaultCurrency: .rub, suggestGift: SuggestGiftUseCase(intelligenceGateway: TestIntelligenceGateway()))
    }

    private func apply(_ changes: [JournalChange]) throws {
        try SwiftDataJournalUpdateGateway(context: store.context).apply(update(changes))
    }

    // MARK: - What the app fills in

    @Test func aPersonWithoutAColorGetsOneOrKeepsTheirs() throws {
        let update = try update([
            Samples.change("vera", Samples.person("Vera", colorHex: nil)),
            Samples.change("anna", Samples.person("Anna Maria", colorHex: nil))
        ])
        #expect(update.people.map(\.name) == ["Vera", "Anna Maria"])
        #expect(PersonRoster.palette.contains(update.people[0].colorHex))
        #expect(update.people[1].colorHex == 0x12805C)
    }

    @Test func aGiftWithoutAnIconGetsTheKeywordOneAndWaitsForABetterOne() throws {
        let suggested = SuggestGiftUseCase(intelligenceGateway: TestIntelligenceGateway()).instantSuggestion(for: "Book").emoji
        let update = try update([
            Samples.change("a", Samples.gift("Book", emoji: nil)), Samples.change("b", Samples.gift("Book", emoji: "🧸")),
            Samples.change("c", Samples.gift("", emoji: nil))
        ])
        #expect(update.gifts.map(\.emoji).prefix(2) == [suggested, "🧸"])
        // The third has no name to ask about.
        #expect(update.giftIDsToInferIconFor == ["a"])
    }

    @Test func onlyANewGiftWithoutAPriceGetsTheDefaultCurrency() throws {
        let update = try update([
            Samples.change("new", Samples.gift(value: 0)), Samples.change("priced", Samples.gift(value: 5)),
            Samples.change("book", Samples.gift(value: 0))
        ])
        #expect(update.gifts.map(\.currency) == [.rub, .usd, .usd])
    }

    @Test func aBulkImportAsksForAFewIconsOnly() throws {
        let update = try update((0..<50).map { Samples.change("gift-\($0)", Samples.gift("Gift \($0)", emoji: nil)) })
        #expect(update.gifts.count == 50)
        #expect(update.giftIDsToInferIconFor.count == 20)
    }

    // MARK: - Storing

    @Test func changesAreStoredWithThePhotoBirthdayAndOrderKept() throws {
        try apply([
            Samples.change("vera", Samples.person("Vera")), Samples.change("anna", Samples.person("Anna Maria", colorHex: 0x112233)),
            Samples.change("atlas", Samples.gift("Atlas", from: "vera", to: "anna")),
            Samples.change("book", Samples.gift("Books", from: "boris", to: "vera", value: 35))
        ])
        let stored = try people.loadPeople().people
        #expect(stored.map(\.name) == ["Anna Maria", "Boris", "Clara", "Vera"])
        #expect(stored[0].imageData == Self.photo)
        #expect(stored[0].birthday == Self.birthday)
        #expect(stored[0].colorHex == 0x112233)
        let books = try #require(try gifts.loadGifts().first { $0.id == "book" })
        #expect([books.name, books.giverID, books.recipientID] == ["Books", "boris", "vera"])
        #expect(books.value == 35)
        #expect(try gifts.loadGifts().contains { $0.id == "atlas" && $0.giverID == "vera" })
    }

    @Test func aDeletedPersonTakesTheirGiftsButNotTheOnesThatMoved() throws {
        try apply([
            Samples.deletion("anna", .person), Samples.change("tea", Samples.gift("Tea", from: "clara", to: "boris")),
            Samples.deletion("unknown", .gift), Samples.deletion("nobody", .person)
        ])
        #expect(try people.loadPeople().people.map(\.id) == ["boris", "clara"])
        #expect(try gifts.loadGifts().map(\.id) == ["tea"])
    }

    @Test func aFailedUpdateChangesNothing() throws {
        struct SaveFailed: Error {}
        let failing = SwiftDataJournalUpdateGateway(context: store.context, save: { _ in throw SaveFailed() })
        let changes = [Samples.change("vera", Samples.person("Vera")), Samples.deletion("anna", .person)]
        #expect(throws: SaveFailed.self) { try failing.apply(update(changes)) }

        // A gift that cannot be stored stops the people of the same update too.
        #expect(throws: (any Error).self) {
            try apply(changes + [Samples.change("stray", Samples.gift(from: "vera", to: "nobody"))])
        }
        #expect(try people.loadPeople().people.map(\.id) == ["anna", "boris", "clara"])
        #expect(try gifts.loadGifts().count == 2)
    }
}
