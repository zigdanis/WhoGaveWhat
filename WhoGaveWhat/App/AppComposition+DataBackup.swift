import Foundation
import UIKit

enum DataRestoreResult: Equatable {
    case restored(DataRestoreSummary)
    /// Nothing was added: the store refused the records, or the journal could not be loaded first.
    case failed
}

/// The journal could not be read for an export.
struct DataExportError: Error {}

extension AppComposition {
    /// The iCloud backup for a real launch. Verification launches never write to the user's iCloud; in
    /// Debug, `KS_BACKUP=local` (or `-KS_BACKUP local`) backs up to a folder on the device instead, so the
    /// backup screens can be walked on a simulator without an iCloud account.
    static func makeICloudBackup(
        environment: [String: String], arguments: [String], analytics: AnalyticsGateway
    ) -> ICloudBackupService? {
        #if DEBUG
            if LaunchFlags.value("KS_BACKUP", environment: environment, arguments: arguments) == "local" {
                return LaunchFlags.localBackup(environment: environment, arguments: arguments, analytics: analytics)
            }
        #endif
        guard !MonitoringConfiguration.isVerificationLaunch(environment, arguments: arguments) else { return nil }
        return .iCloud(analytics: analytics)
    }

    func startICloudBackup() {
        guard let iCloudBackup else { return }
        Task { [weak self] in
            await iCloudBackup.start { [weak self] in self?.makeBackup() }
            self?.lookForBackupToRestore()
        }
    }

    /// An empty journal may be a reinstall: look for a backup to offer on Home.
    func lookForBackupToRestore() {
        guard let iCloudBackup, data.isJournalEmpty, iCloudBackup.isEnabled else { return }
        Task { await iCloudBackup.refreshCandidates() }
    }

    /// The whole journal as stored, with the preferences that refer to it. Nil before the journal has
    /// loaded or while loading fails, since the records on screen may then be out of date.
    func makeBackup(createdAt: Date = Date()) -> DataBackup? {
        guard let journalArchive, data.hasLoadedSnapshot, !data.isLoadFailing else { return nil }
        do {
            let archive = try journalArchive.loadArchive()
            return DataBackup(
                createdAt: createdAt,
                appVersion: Self.appVersion,
                deviceModel: UIDevice.current.model,
                defaultCurrency: defaultCurrency,
                selfPersonID: data.selfPersonID,
                people: archive.people,
                gifts: archive.gifts)
        } catch {
            analytics.report(AnalyticsFailure(operation: "read_backup", error: error))
            return nil
        }
    }

    /// Adds the backup's records that the journal lacks; nothing already here is changed or deleted. Into an
    /// empty journal it also brings back the default currency and "This is me".
    @discardableResult
    func restore(_ backup: DataBackup, source: DataRestoreSource) -> DataRestoreResult {
        // Restoring next to records that could not be reloaded would match them against an old snapshot.
        guard let journalArchive, refreshStaleSnapshot() else {
            haptics.play(.error)
            return .failed
        }
        let summary: DataRestoreSummary
        do {
            summary = try journalArchive.restore(backup)
        } catch {
            analytics.report(
                AnalyticsFailure(operation: "restore_backup", error: error, details: ["source": .string(source.rawValue)]))
            haptics.play(.error)
            reloadData()
            return .failed
        }
        if summary.restoredIntoEmptyJournal {
            applyRestoredPreferences(currency: backup.defaultCurrency, selfPersonID: summary.restoredSelfPersonID)
        }
        reloadData()
        analytics.track(
            .dataRestored(
                source: source, peopleAdded: summary.peopleAdded, giftsAdded: summary.giftsAdded,
                intoEmptyJournal: summary.restoredIntoEmptyJournal))
        haptics.play(summary.addedAnything ? .success : .softImpact)
        return .restored(summary)
    }

    /// Writes every record, photo and preference to one `.whogavewhat` file for the share sheet.
    func exportBackupFile(now: Date = Date()) async throws -> URL {
        guard let backup = makeBackup(createdAt: now) else { throw DataExportError() }
        let url: URL
        do {
            url = try await BackupFile.write(backup)
        } catch {
            analytics.report(AnalyticsFailure(operation: "export_data", error: error))
            throw error
        }
        analytics.track(.dataExported(peopleCount: backup.people.count, giftsCount: backup.gifts.count))
        return url
    }

    /// Reads a file the user picked, e.g. from Files or iCloud Drive, downloading it first if needed.
    func readBackupFile(at url: URL) async throws -> DataBackup {
        try await BackupFile.read(at: url)
    }

    private static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? ""
        let build = info?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? version : "\(version) (\(build))"
    }
}
