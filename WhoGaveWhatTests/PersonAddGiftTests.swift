import Foundation
import Testing
@testable import WhoGaveWhat

@MainActor
struct PersonAddGiftTests {
    private func sheetState(
        for personID: String,
        in composition: AppComposition,
        analytics: AnalyticsGateway = NoopAnalyticsGateway()
    ) -> AddGiftState {
        AddGiftState(
            route: .createWithPerson(personID: personID), data: composition.data,
            suggestGift: composition.suggestGift, analytics: analytics)
    }

    @Test func thePersonScreenOpensTheSheetWithThatPerson() throws {
        let analytics = RecordingAnalyticsGateway()
        let composition = try makeTestComposition(analytics: analytics)

        let screen = UUID()
        composition.router.personScreenAppeared(screen, personID: "maria")
        composition.router.presentNewGift(from: .floatingButton)

        #expect(composition.router.giftSheet == .createWithPerson(personID: "maria"))
        #expect(composition.router.giftSheet?.mode == .create)
        #expect(analytics.events.last == .giftSheetOpened(mode: .create, source: .personDetail))
        #expect(analytics.events.last?.properties["source"] == .string("person_detail"))

        // The same person open in another tab: its screen leaves after this one appeared.
        let next = UUID()
        composition.router.personScreenAppeared(next, personID: "maria")
        composition.router.personScreenDisappeared(screen)
        #expect(composition.router.visiblePersonID == "maria")

        composition.router.personScreenDisappeared(next)
        composition.router.presentNewGift(from: .floatingButton)
        #expect(composition.router.giftSheet == .create)
        #expect(analytics.events.last == .giftSheetOpened(mode: .create, source: .floatingButton))
    }

    @Test func choosingThePersonFromTheOtherSideTurnsTheGiftAround() throws {
        let analytics = RecordingAnalyticsGateway()
        let composition = try makeTestComposition(selfPersonID: "anton")
        let state = sheetState(for: "maria", in: composition, analytics: analytics)

        state.selectFace("anton", for: .giver)

        #expect(state.draft.fromID == "anton")
        #expect(state.draft.toID == "maria")
        #expect(analytics.events == [.giftPeopleSwapped])
        #expect(analytics.events.last?.name == "gift_people_swapped")
    }

    @Test func choosingTheOnlyPersonForTheEmptySideMovesThem() throws {
        let composition = try makeTestComposition(selfPersonID: nil)
        let state = sheetState(for: "maria", in: composition)

        state.selectFace("maria", for: .recipient)

        #expect(state.draft.fromID == nil)
        #expect(state.draft.toID == "maria")
    }

    @Test func choosingSomeoneElseOrTheSamePersonIsNotASwap() throws {
        let analytics = RecordingAnalyticsGateway()
        let composition = try makeTestComposition(selfPersonID: "anton")
        let state = sheetState(for: "maria", in: composition, analytics: analytics)

        state.selectFace("maria", for: .giver)
        state.selectFace("igor", for: .recipient)

        #expect(state.draft.fromID == "maria")
        #expect(state.draft.toID == "igor")
        #expect(analytics.events.isEmpty)
    }

    @Test func aGiftSavedFromThePersonScreenStaysThere() throws {
        let composition = try makeTestComposition(selfPersonID: "anton")
        composition.router.tab = .people
        composition.router.personScreenAppeared(UUID(), personID: "maria")
        composition.router.presentNewGift(from: .floatingButton)
        let state = sheetState(for: "maria", in: composition)
        state.name = "Silk scarf"

        state.save(using: composition)

        #expect(composition.router.giftSheet == nil)
        #expect(composition.router.tab == .people)
        let saved = try #require(composition.data.gifts.first { $0.name == "Silk scarf" })
        #expect(saved.giverID == "maria" && saved.recipientID == "anton")
    }
}
