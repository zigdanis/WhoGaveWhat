import Foundation

extension AppComposition: SyncedJournal {
    /// Agent access for testers. Verification launches have none, except in Debug with `KS_AGENTS=live` (or
    /// `-KS_AGENTS live`), which talks to the real server but keeps the session and the sync state in memory only.
    static func makeAgentAccess(
        environment: [String: String], arguments: [String], analytics: AnalyticsGateway
    ) -> AgentAccessService? {
        #if DEBUG
            if LaunchFlags.value("KS_AGENTS", environment: environment, arguments: arguments) == "live" {
                return AgentAccessService(storage: MemoryAgentAccessStorage(), server: JournalServer(), analytics: analytics)
            }
        #endif
        let configuration = MonitoringConfiguration.current(launchEnvironment: environment, launchArguments: arguments)
        guard AgentAccessService.isAvailable(in: configuration) else { return nil }
        return AgentAccessService(storage: DeviceAgentAccessStorage(), server: JournalServer(), analytics: analytics)
    }

    func syncAgentChanges() {
        guard let agentAccess else { return }
        Task { await agentAccess.syncNow() }
    }

    // MARK: - SyncedJournal

    func snapshotForSync() -> JournalSnapshot? {
        guard data.hasLoadedSnapshot, !data.isLoadFailing else { return nil }
        return JournalSnapshot(people: data.people, gifts: data.gifts, selfPersonID: data.selfPersonID)
    }

    func apply(_ edits: JournalEdits) throws {
        guard let journalUpdates else { return }
        let update = JournalUpdate(
            edits, people: data.people, gifts: data.gifts, defaultCurrency: defaultCurrency, suggestGift: suggestGift)
        let deletedIDs = Set(update.deletedPersonIDs + update.deletedGiftIDs)
        let keptIDs = Set(update.gifts.map(\.id))
        let removedGifts = data.gifts.filter {
            !keptIDs.contains($0.id) && !deletedIDs.isDisjoint(with: [$0.id, $0.giverID, $0.recipientID])
        }
        let knownIDs = Set(data.people.map(\.id) + data.gifts.map(\.id))
        try journalUpdates.apply(update)

        pendingGiftIcons.giftsRemoved(removedGifts.map(\.id))
        reloadData()
        if let selfID = edits.selfPersonID { setSelfPerson(selfID) }
        for gift in update.gifts {
            let request =
                update.giftIDsToInferIconFor.contains(gift.id)
                ? GiftIconRequest(
                    name: GiftInferenceName(gift.name), currency: gift.currency, startedAt: Date(), task: nil) : nil
            pendingGiftIcons.giftSaved(gift, keepsStoredEmoji: true, iconRequest: request) { [weak self] result, request in
                self?.lateIconArrived(result, for: request, giftID: gift.id)
            }
        }
        guard !edits.changes.isEmpty else { return }
        let storedIDs = update.people.map(\.id) + update.gifts.map(\.id)
        let addedCount = storedIDs.count { !knownIDs.contains($0) }
        analytics.track(
            .agentChangesApplied(
                added: addedCount, changed: storedIDs.count - addedCount, deleted: deletedIDs.count))
    }

    func setAsideCopy() async throws {
        guard let iCloudBackup, iCloudBackup.isEnabled else { return }
        guard let backup = makeBackup() else { throw DataExportError() }
        try await iCloudBackup.setAside(backup)
    }
}
