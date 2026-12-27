import Foundation
import Testing

@testable import WhoGaveWhat

struct BackupCandidateListTests {
    /// A backup written `day` days in, so a higher day is newer.
    private func candidate(
        _ folder: String, day: Double, gifts: Int = 1, isThisDevice: Bool = false, isPreviousCopy: Bool = false
    ) -> BackupCandidate {
        BackupCandidate(
            folderName: folder,
            summary: DataBackupSummary(
                createdAt: Date(timeIntervalSince1970: day * 86_400), deviceModel: "iPhone", peopleCount: 0, giftsCount: gifts),
            isThisDevice: isThisDevice, isPreviousCopy: isPreviousCopy)
    }

    @Test func theNewestBackupComesFirst() {
        let list = BackupCandidateList([candidate("a", day: 2), candidate("b", day: 3), candidate("c", day: 1)])
        #expect(list.all.map(\.folderName) == ["b", "a", "c"])
        #expect(BackupCandidateList().all.isEmpty)
    }

    @Test func theOfferIsTheNewestLatestCopyFromAnotherInstall() {
        let list = BackupCandidateList([
            candidate("older", day: 1),
            candidate("newest", day: 2),
            candidate("emptied", day: 3, isPreviousCopy: true),
            candidate("emptied", day: 4, gifts: 0),
            candidate("this", day: 5, isThisDevice: true)
        ])
        #expect(list.offer == candidate("newest", day: 2))
    }

    @Test func nothingIsOfferedWhenNoBackupQualifies() {
        #expect(BackupCandidateList().offer == nil)
        let list = BackupCandidateList([
            candidate("emptied", day: 1, isPreviousCopy: true),
            candidate("emptied", day: 2, gifts: 0),
            candidate("this", day: 3, isThisDevice: true)
        ])
        #expect(list.offer == nil)
    }

    @Test func removingAnEarlierCopyKeepsTheLatest() {
        let latest = candidate("a", day: 3)
        let earlier = candidate("a", day: 1, isPreviousCopy: true)
        let otherEarlier = candidate("b", day: 2, isPreviousCopy: true)
        var list = BackupCandidateList([latest, earlier, otherEarlier])

        list.remove(earlier)
        #expect(list.all == [latest, otherEarlier])
    }

    @Test func removingTheLatestCopyRemovesTheWholeFolder() {
        let latest = candidate("a", day: 4)
        let other = candidate("b", day: 3)
        let otherEarlier = candidate("b", day: 1, isPreviousCopy: true)
        var list = BackupCandidateList([latest, candidate("a", day: 2, isPreviousCopy: true), other, otherEarlier])

        list.remove(latest)
        #expect(list.all == [other, otherEarlier])
    }

    @Test func anAddedEarlierCopyLandsInDateOrder() {
        let latest = candidate("a", day: 4)
        let newer = candidate("b", day: 3)
        let older = candidate("c", day: 1)
        let earlier = candidate("a", day: 2, isPreviousCopy: true)
        var list = BackupCandidateList([latest, newer, older])
        #expect(!list.listsEarlierCopy(of: latest))

        list.addEarlierCopy(earlier)
        #expect(list.all == [latest, newer, earlier, older])
        #expect(list.listsEarlierCopy(of: latest))
        #expect(!list.listsEarlierCopy(of: newer))
    }
}
