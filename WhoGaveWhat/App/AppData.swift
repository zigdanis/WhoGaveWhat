import Foundation
import Observation

@MainActor
@Observable
final class AppData {
    private(set) var gifts: [Gift] = []
    private(set) var people: [Person] = []
    private(set) var selfPersonID: String?
    private var occasionCatalog = OccasionCatalog()
    /// Whether `gifts` and `people` hold a complete snapshot from the store. Until the first load
    /// succeeds both are empty without meaning that the journal is.
    private(set) var hasLoadedSnapshot = false
    /// Whether the latest load failed. The previous snapshot, if any, stays on screen meanwhile.
    private(set) var isLoadFailing = false

    var occasions: [Occasion] {
        occasionCatalog.occasions
    }

    /// Publishes gifts and people loaded together, so the screens never mix two loads.
    func replaceSnapshot(gifts: [Gift], people: PeopleSnapshot) {
        self.gifts = gifts
        self.people = people.people
        occasionCatalog = OccasionCatalog(gifts: gifts)
        hasLoadedSnapshot = true
        isLoadFailing = false
    }

    /// Keeps the last snapshot (or none) and lets the screens offer a retry.
    func noteLoadFailed() {
        isLoadFailing = true
    }

    /// The first-run welcomes stand for an empty journal, so they need a loaded snapshot that is current:
    /// after a failed load an empty snapshot may be out of date.
    var showsGiftsWelcome: Bool {
        hasLoadedSnapshot && !isLoadFailing && gifts.isEmpty
    }

    var showsPeopleWelcome: Bool {
        hasLoadedSnapshot && !isLoadFailing && people.isEmpty
    }

    /// No people and no gifts, according to a current snapshot: a first run, or a reinstall that may
    /// have a backup to restore.
    var isJournalEmpty: Bool {
        hasLoadedSnapshot && !isLoadFailing && gifts.isEmpty && people.isEmpty
    }

    /// The name to use for the gift, see `OccasionCatalog.add`.
    func addOccasion(_ occasion: String) -> String? {
        // Mutating the observed catalog in place would notify observers even when the add is refused.
        var catalog = occasionCatalog
        let listedName = catalog.add(occasion)
        if catalog != occasionCatalog { occasionCatalog = catalog }
        return listedName
    }

    var peopleSnapshot: PeopleSnapshot {
        PeopleSnapshot(people: people)
    }

    /// The viewpoint person when one is set and still exists.
    var selfPerson: Person? {
        guard let selfPersonID else { return nil }
        return people.first { $0.id == selfPersonID }
    }

    func isSelf(_ id: String) -> Bool {
        selfPersonID == id
    }

    func setSelfPerson(_ id: String?) {
        selfPersonID = id
    }

    func entityName(_ id: String) -> String {
        people.first { $0.id == id }?.name ?? id
    }

    func entityColorHex(_ id: String) -> UInt {
        people.first { $0.id == id }?.colorHex ?? 0x12161C
    }

    func entityImageData(_ id: String) -> Data? {
        people.first { $0.id == id }?.imageData
    }

    func giftSubtitle(_ gift: Gift) -> String {
        "\(entityName(gift.giverID))  →  \(entityName(gift.recipientID))"
    }

    func localizedOccasion(_ occasion: String) -> String {
        String(localized: String.LocalizationValue(occasion))
    }
}
