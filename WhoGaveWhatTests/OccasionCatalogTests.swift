import Foundation
import Testing

@testable import WhoGaveWhat

struct OccasionCatalogTests {
    private func gift(_ id: String, occasion: String) -> Gift {
        Gift(
            id: id, emoji: "🎁", name: id, giverID: "a", recipientID: "b",
            paidByYou: false, occasion: occasion, date: AppDate.today, value: 0, currency: .usd,
            createdAt: Date(timeIntervalSince1970: 0))
    }

    private func names(_ catalog: OccasionCatalog) -> [String] {
        catalog.occasions.map(\.name)
    }

    private let builtInNames = [
        "Birthday", "New Year", "Wedding", "Anniversary", "Graduation", "Housewarming", "Just because"
    ]

    @Test func anEmptyCatalogHoldsTheBuiltInsInOrder() {
        #expect(names(OccasionCatalog()) == builtInNames)
        #expect(OccasionCatalog.builtIn.map(\.name) == builtInNames)
        #expect(OccasionCatalog.builtIn.last?.name == OccasionCatalog.fallback)
    }

    @Test func savedCustomOccasionsFollowTheBuiltInsOnceInGiftOrder() {
        let catalog = OccasionCatalog(gifts: [
            gift("g1", occasion: "Name day"),
            gift("g2", occasion: "Birthday"),
            gift("g3", occasion: ""),
            gift("g4", occasion: "Promotion"),
            gift("g5", occasion: "Name day")
        ])
        #expect(names(catalog) == builtInNames + ["Name day", "Promotion"])
    }

    @Test func savedOccasionsAreMatchedInExactLetterCase() {
        let catalog = OccasionCatalog(gifts: [gift("g1", occasion: "birthday")])
        #expect(names(catalog) == builtInNames + ["birthday"])
    }

    @Test func anAddedOccasionIsTrimmedAndGoesFirst() {
        var catalog = OccasionCatalog()
        #expect(catalog.add("  Name day ") == "Name day")
        #expect(names(catalog) == ["Name day"] + builtInNames)
    }

    @Test func addingAKnownOccasionInAnyLetterCaseChangesNothing() {
        var catalog = OccasionCatalog(gifts: [gift("g1", occasion: "Name day")])
        let before = catalog
        #expect(catalog.add("birthday") == "Birthday")
        #expect(catalog.add(" NAME DAY") == "Name day")
        #expect(catalog == before)
    }

    @Test func aBlankOccasionIsNotAdded() {
        var catalog = OccasionCatalog()
        #expect(catalog.add("   ") == nil)
        #expect(catalog.add("") == nil)
        #expect(catalog == OccasionCatalog())
    }

    @MainActor
    @Test func anAddedOccasionIsOfferedUntilTheNextLoad() {
        let data = AppData()
        #expect(data.addOccasion("Name day") == "Name day")
        #expect(data.occasions.map(\.name) == ["Name day"] + builtInNames)

        data.replaceSnapshot(gifts: [gift("g1", occasion: "Promotion")], people: PeopleSnapshot(people: []))
        #expect(data.occasions.map(\.name) == builtInNames + ["Promotion"])
    }

    @Test func analyticsLabelsOnlyNameBuiltInOccasions() {
        #expect(OccasionCatalog.analyticsLabel(for: "Housewarming") == "housewarming")
        #expect(OccasionCatalog.analyticsLabel(for: "New Year") == "new_year")
        #expect(OccasionCatalog.analyticsLabel(for: "new year") == "custom")
        #expect(OccasionCatalog.analyticsLabel(for: "Name day") == "custom")
    }
}
