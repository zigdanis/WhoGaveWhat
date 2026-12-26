import Foundation
import Observation

/// What this install last wrote to iCloud, when, and for which iCloud account. It survives a relaunch.
@MainActor
@Observable
final class LastBackupRecord {
    /// When the last backup was made, nil when iCloud has none from this install.
    private(set) var date: Date?

    @ObservationIgnored private let settings: BackupSettings

    init(settings: BackupSettings) {
        self.settings = settings
        date = settings.lastBackupAt
    }

    var contentHash: String? { settings.lastContentHash }

    func wrote(contentHash: String, at date: Date) {
        settings.lastContentHash = contentHash
        settings.lastBackupAt = date
        self.date = date
    }

    /// The next backup is written even if its content has not changed.
    func forget() {
        settings.lastContentHash = nil
        settings.lastBackupAt = nil
        date = nil
    }

    /// The account can change while the app is not running: a write remembered for another account must
    /// not let this one skip its backup. Nil (no account) changes nothing.
    func noteAccount(_ identity: NSObject?) {
        guard let identity,
            let archived = try? NSKeyedArchiver.archivedData(withRootObject: identity, requiringSecureCoding: true)
        else { return }
        defer { settings.accountIdentity = archived }
        guard let stored = settings.accountIdentity, stored != archived else { return }
        // Apple compares tokens with isEqual; differing archives of an equal token change nothing.
        if let previous = (try? NSKeyedUnarchiver.unarchivedObject(ofClasses: [NSObject.self], from: stored)) as? NSObject,
            previous.isEqual(identity)
        {
            return
        }
        forget()
    }
}
