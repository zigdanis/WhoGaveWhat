import Foundation
import Testing

@testable import WhoGaveWhat

@MainActor
struct SaveGiftInputTests {
    @Test func requiresNameAndTwoDistinctSides() {
        #expect(!makeGiftInput().canSave)
        #expect(!makeGiftInput(name: "Book set").canSave)
        #expect(!makeGiftInput(name: "Book set", fromID: "igor").canSave)
        #expect(makeGiftInput(name: "Book set", fromID: "igor", toID: "you").canSave)
        #expect(!makeGiftInput(name: "Book set", fromID: "igor", toID: "igor").canSave)
        #expect(!makeGiftInput(name: "   ", fromID: "igor", toID: "you").canSave)
    }

    @Test func draftDirectionIsRelativeToTheViewpoint() throws {
        let composition = try makeTestComposition()
        let state = AddGiftState(
            route: .create,
            data: composition.data,
            suggestGift: composition.suggestGift
        )
        #expect(state.direction(relativeTo: "anton") == nil)

        state.selectFrom("maria")
        state.selectTo("anton")
        #expect(state.direction(relativeTo: "anton") == .received)
        #expect(state.direction(relativeTo: "maria") == .given)
        #expect(state.direction(relativeTo: "igor") == nil)
        #expect(state.direction(relativeTo: nil) == nil)
    }
}

struct GiftViewpointTests {
    @Test func directionIsRelativeToTheViewpointPerson() {
        let gift = makeGift(giverID: "maria", recipientID: "igor")
        #expect(gift.direction(relativeTo: "maria") == .given)
        #expect(gift.direction(relativeTo: "igor") == .received)
        #expect(gift.direction(relativeTo: "olga") == nil)
        #expect(gift.direction(relativeTo: nil) == nil)
    }

    @Test func timelineSectionsCarryTheirMonthTotal() {
        let calendar = Calendar.current
        let year = calendar.component(.year, from: Date()) - 3
        func gift(_ id: String, month: Int, value: Double) -> Gift {
            var result = makeGift(id: id, giverID: "maria", recipientID: "igor")
            result.date = calendar.date(from: DateComponents(year: year, month: month, day: 10, hour: 12))!
            result.value = value
            return result
        }
        let sections = BuildGiftTimelineUseCase().execute(
            gifts: [gift("a", month: 3, value: 10), gift("b", month: 3, value: 5), gift("c", month: 4, value: 7)],
            filter: "all",
            relativeTo: nil,
            displayYear: year,
            locale: Locale(identifier: "en_US")
        )
        #expect(sections.map(\.label) == ["April", "March"])
        #expect(sections.map(\.total) == [CurrencyAmounts([.usd: 7]), CurrencyAmounts([.usd: 15])])
    }

    private func makeGift(id: String = "g", giverID: String, recipientID: String) -> Gift {
        Gift(
            id: id, emoji: "🎁", name: id, giverID: giverID, recipientID: recipientID,
            paidByYou: false, occasion: "", date: AppDate.today, value: 0, currency: .usd,
            createdAt: AppDate.today)
    }
}

@MainActor
struct SelfPersonTests {
    @Test func settingTheViewpointPersistsAndKeepsExactlyOne() throws {
        let preferences = TestPreferencesGateway()
        let composition = AppComposition(
            store: try SwiftDataStore(inMemory: true, seed: true),
            preferences: preferences,
            intelligence: TestIntelligenceGateway(),
            launchEnvironment: [:]
        )
        #expect(composition.data.selfPersonID == nil)

        composition.markSelf(true, personID: "marina")
        composition.markSelf(true, personID: "igor")
        #expect(composition.data.selfPersonID == "igor")
        #expect(composition.data.selfPerson?.id == "igor")
        #expect(preferences.selfPersonID == "igor")
        #expect(!composition.data.isSelf("marina"))

        composition.markSelf(false, personID: "marina")
        #expect(composition.data.selfPersonID == "igor")
        composition.markSelf(false, personID: "igor")
        #expect(composition.data.selfPersonID == nil)
        #expect(preferences.selfPersonID == nil)
    }

    @Test func resetSelfLaunchFlagClearsOnlyWhenSet() throws {
        let preferences = TestPreferencesGateway()
        preferences.selfPersonID = "anton"
        let kept = AppComposition(
            store: try SwiftDataStore(inMemory: true, seed: true),
            preferences: preferences,
            intelligence: TestIntelligenceGateway(),
            launchEnvironment: [:]
        )
        #expect(kept.data.selfPersonID == "anton")
        #expect(preferences.selfPersonID == "anton")

        let reset = AppComposition(
            store: try SwiftDataStore(inMemory: true, seed: true),
            preferences: preferences,
            intelligence: TestIntelligenceGateway(),
            launchEnvironment: ["KS_RESET_SELF": "1"]
        )
        #expect(reset.data.selfPersonID == nil)
        #expect(preferences.selfPersonID == nil)
    }

    @Test func deletingTheViewpointPersonClearsIt() throws {
        let composition = try makeTestComposition()
        composition.deletePerson(id: "marina", source: .peopleList)
        #expect(composition.data.selfPersonID == "anton")

        composition.deletePerson(id: "anton", source: .peopleList)
        #expect(composition.data.selfPersonID == nil)
        #expect(composition.data.people.contains { $0.id == "anton" } == false)
    }

    @Test func userDefaultsGatewayPersistsAndClearsTheViewpoint() {
        let suiteName = "SelfPersonTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let gateway = UserDefaultsPreferencesGateway(defaults: defaults)
        #expect(gateway.selfPersonID == nil)

        gateway.setSelfPersonID("anton")
        #expect(UserDefaultsPreferencesGateway(defaults: defaults).selfPersonID == "anton")

        gateway.setSelfPersonID(nil)
        #expect(UserDefaultsPreferencesGateway(defaults: defaults).selfPersonID == nil)
    }
}

@MainActor
struct AddGiftDraftTests {
    @Test func newGiftStartsWithSimpleDefaults() {
        let dayBefore = AppDate.today
        let draft = AddGiftDraft()
        #expect(draft.fromID == nil)
        #expect(draft.toID == nil)
        #expect(draft.occasion == "Just because")
        // Two days are possible only when midnight passes during the test.
        #expect([dayBefore, AppDate.today].contains(draft.date))
        #expect(!draft.valueTouched)
    }
}

@MainActor
struct PersonPickerStateTests {
    private let people = [
        Person(id: "alex", name: "Alex", colorHex: 0x123456),
        Person(id: "alice", name: "Alice", colorHex: 0x654321),
        Person(id: "bob", name: "Bob", colorHex: 0xABCDEF)
    ]

    @Test func initialMissingOrInvalidSelectionDefaultsToFirstPerson() {
        let missingState = PersonPickerState(people: people, selectedID: nil)
        let invalidState = PersonPickerState(people: people, selectedID: "missing")

        #expect(missingState.selectedID == "alex")
        #expect(invalidState.selectedID == "alex")
    }

    @Test func clearsSelectionWhenAQueryHasNoMatches() {
        let state = PersonPickerState(people: people, selectedID: "bob")

        let selection = state.updateQuery("New person")

        #expect(state.visiblePeople.isEmpty)
        #expect(selection == nil)
        #expect(state.selectedID == nil)
    }

    @Test func clearingQueryRestoresAllPeopleAndSelectsTheFirst() {
        let state = PersonPickerState(people: people, selectedID: nil)
        _ = state.updateQuery("Ali")

        let selection = state.updateQuery("")

        #expect(state.visiblePeople.map(\.id) == people.map(\.id))
        #expect(selection == "alex")
        #expect(state.selectedID == "alex")
    }

    @Test func repeatedFinalQueryDoesNotClearNewlyCreatedSelection() throws {
        let composition = try makeTestComposition()
        let giftState = AddGiftState(
            route: .create,
            data: composition.data,
            suggestGift: composition.suggestGift
        )
        let pickerState = PersonPickerState(
            people: composition.data.people,
            selectedID: giftState.draft.fromID
        )
        _ = pickerState.updateQuery("Dana")

        let id = try #require(
            pickerState.createAndSelectPerson(
                named: "Dana",
                create: { composition.createPerson(name: $0, source: .giftPicker) },
                select: giftState.selectFrom
            ))

        #expect(pickerState.updateQuery("Dana") == id)
        #expect(giftState.draft.fromID == id)
        #expect(composition.data.entityName(id) == "Dana")
    }
}

@MainActor
struct CurrencyPreferenceTests {
    @Test func compositionTreatsAnUnsupportedStoredCurrencyAsDollars() throws {
        let preferences = TestPreferencesGateway()
        preferences.currencyCode = "EUR"
        let composition = AppComposition(
            store: try SwiftDataStore(inMemory: true),
            preferences: preferences,
            intelligence: TestIntelligenceGateway(),
            launchEnvironment: [:]
        )

        #expect(composition.defaultCurrency == .usd)
    }

    @Test func userDefaultsGatewayIgnoresUnsupportedCurrencies() {
        let suiteName = "CurrencyPreferenceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let gateway = UserDefaultsPreferencesGateway(defaults: defaults)
        gateway.setCurrencyCode("RUB")

        gateway.setCurrencyCode("JPY")

        #expect(gateway.currencyCode == "RUB")
        #expect(defaults.string(forKey: "preferredCurrencyCode") == "RUB")
    }

    @Test func storedUnsupportedCurrencyBecomesDollarsAndStaysThere() {
        let suiteName = "CurrencyPreferenceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("EUR", forKey: "preferredCurrencyCode")
        let gateway = UserDefaultsPreferencesGateway(defaults: defaults)

        #expect(gateway.currencyCode == "USD")
        #expect(defaults.string(forKey: "preferredCurrencyCode") == "USD")
    }

    @Test func missingStoredCurrencyFollowsTheLocaleAndIsPersisted() {
        let suiteName = "CurrencyPreferenceTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let gateway = UserDefaultsPreferencesGateway(defaults: defaults)
        let expected = SupportedCurrency.resolve(stored: nil, localeCurrency: Locale.current.currency?.identifier).code

        #expect(gateway.currencyCode == expected)
        #expect(defaults.string(forKey: "preferredCurrencyCode") == expected)
    }
}

@MainActor
struct SaveGiftTests {
    @Test func savingUsesSuggestedEmojiButLeavesUntouchedValueAtZero() {
        let (useCase, gateway) = makeSaveGiftUseCase()
        _ = try? useCase.execute(
            makeGiftInput(name: "Bottle of wine", fromID: "you", toID: "igor")
        )
        let saved = gateway.gifts.first { $0.name == "Bottle of wine" }
        #expect(saved?.value == 0)
        #expect(saved?.emoji == "🍷")
        #expect(saved?.direction(relativeTo: "you") == .given)
        #expect(saved?.giverID == "you")
        #expect(saved?.recipientID == "igor")
        #expect(saved?.paidByYou == false)
    }
}

struct OrderingTests {
    private func gift(_ id: String, date: Date, createdAt: Date) -> Gift {
        Gift(
            id: id, emoji: "🎁", name: id, giverID: "p",
            recipientID: "you", paidByYou: false, occasion: "", date: date, value: 0, currency: .usd,
            createdAt: createdAt)
    }

    @Test func sameDayOrdersByCreationDescending() {
        let earlier = gift("arbitrary-newer-id", date: AppDate.today, createdAt: AppDate.yesterday)
        let later = gift("arbitrary-older-id", date: AppDate.today, createdAt: AppDate.today)
        #expect(Gift.newestFirst(later, earlier))
        #expect(!Gift.newestFirst(earlier, later))
    }

    @Test func newerGiftDateBeatsCreationTime() {
        let oldDay = gift("old", date: AppDate.yesterday, createdAt: AppDate.today)
        let newDay = gift("new", date: AppDate.today, createdAt: AppDate.yesterday)
        #expect(Gift.newestFirst(newDay, oldDay))
    }
}

@MainActor
struct SubtitleTests {
    @Test func subtitleIsAlwaysGiverArrowReceiver() throws {
        let composition = try makeTestComposition()
        let data = composition.data
        let received = data.gifts.first { $0.id == "g1" }!
        #expect(data.giftSubtitle(received) == "\(data.entityName(received.giverID))  →  \(data.entityName(received.recipientID))")
    }
}
