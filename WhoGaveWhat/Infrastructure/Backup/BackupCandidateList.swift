import Foundation

/// The backups the user can restore, newest first. One install's folder can have two rows, its latest copy
/// and its earlier copy; what that means for the restore offer and for deleting is decided here.
struct BackupCandidateList: Equatable, Sendable {
    private(set) var all: [BackupCandidate]

    init(_ candidates: [BackupCandidate] = []) {
        all = candidates.sorted { $0.summary.createdAt > $1.summary.createdAt }
    }

    /// The newest backup from another install, for Home to offer.
    var offer: BackupCandidate? {
        // An earlier copy stays in Settings: its install emptied the journal on purpose. So does a copy made before
        // agents' deletions: the install that made it has a newer backup of its own.
        all.first { !$0.isThisDevice && !$0.isPreviousCopy && !$0.isBeforeAgentDeletions && !$0.summary.isEmpty }
    }

    /// Whether the earlier copy from `candidate`'s folder already has a row.
    func listsEarlierCopy(of candidate: BackupCandidate) -> Bool {
        all.contains { $0.folderName == candidate.folderName && $0.isPreviousCopy }
    }

    /// Does not look for a row it would repeat; ask `listsEarlierCopy(of:)` first.
    mutating func addEarlierCopy(_ earlier: BackupCandidate) {
        self = BackupCandidateList(all + [earlier])
    }

    /// Drops the rows deleting `candidate` leaves without files: an earlier copy goes alone, a latest copy
    /// takes its whole folder with it.
    mutating func remove(_ candidate: BackupCandidate) {
        all.removeAll { $0.folderName == candidate.folderName && (!candidate.isPreviousCopy || $0.isPreviousCopy) }
    }
}

/// One install's backup, as the restore list shows it.
struct BackupCandidate: Identifiable, Equatable, Sendable {
    let folderName: String
    let summary: DataBackupSummary
    /// Written by this install of the app.
    let isThisDevice: Bool
    /// The copy before the latest one, listed when the latest is empty or cannot be restored whole.
    var isPreviousCopy = false
    /// Made just before agents' deletions were applied. It is not an install's backup.
    var isBeforeAgentDeletions: Bool { BackupFolderStore.setAsideTime(of: folderName) != nil }

    var id: String { isPreviousCopy ? folderName + "/previous" : folderName }
}
