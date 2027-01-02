import Foundation
import Testing
@testable import WhoGaveWhat

/// "Add a gift" over a person's screen opens the sheet with that person already in it, and choosing the person
/// from the other side turns the gift around.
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

        composition.router.visiblePersonID = "maria"
        composition.router.presentNewGift(from: .floatingButton)

        #expect(composition.router.giftSheet == .createWithPerson(personID: "maria"))
        #expect(composition.router.giftSheet?.mode == .create)
        #expect(analytics.events.last == .giftSheetOpened(mode: .create, source: .personDetail))
        #expect(analytics.events.last?.properties["source"] == .string("person_detail"))

        composition.router.visiblePersonID = nil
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
        composition.router.visiblePersonID = "maria"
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
