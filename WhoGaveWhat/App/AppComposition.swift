import Foundation
import Observation

@MainActor
@Observable
final class AppComposition {
    let router: AppRouter
    let appDiscovery: AppDiscoveryIndexer
    let data = AppData()
    let analytics: AnalyticsGateway
    let haptics: HapticsGateway
    /// The currency new gifts start in. Saved gifts keep their own currency whatever this is.
    private(set) var defaultCurrency: SupportedCurrency
    /// Whether the app is in the foreground and taking input, kept live from the scene phase.
    private(set) var isSceneActive = false
    let reviewPrompt: ReviewPromptUseCase
    let preferences: PreferencesGateway
    private let giftGateway: GiftGateway
    private let peopleGateway: PeopleGateway
    /// The whole journal for exports and backups, and where restores add records; nil only in tests
    /// that build the app from bare gateways.
    let journalArchive: JournalArchiveGateway?
    /// The automatic backup in the user's iCloud; nil in tests and verification launches.
    let iCloudBackup: ICloudBackupService?
    /// Where agents' changes are stored; nil only in tests that build the app from bare gateways.
    let journalUpdates: JournalUpdateGateway?
    /// The sync with the server that the person's agents work with; nil in App Store builds, tests and most
    /// verification launches.
    let agentAccess: AgentAccessService?

    let saveGiftUseCase: SaveGiftUseCase
    let suggestGift: SuggestGiftUseCase
    /// Icon inferences that keep running after a quick Save closed the gift sheet.
    let pendingGiftIcons: PendingGiftIcons
    let buildTimeline = BuildGiftTimelineUseCase()
    private let personRoster: PersonRoster
    let buildInsights = BuildInsightsUseCase()
    let buildYearReview = BuildYearReviewUseCase()
    /// The current day for Home's offer of a year review. It moves on when the app comes back or a day
    /// begins, so an app left open since November still offers the review in December. It starts at midnight
    /// in the calendar Insights counts years with.
    private(set) var today = Calendar.current.startOfDay(for: Date())
    let rankPickerOptions = RankPickerOptionsUseCase()

    convenience init(
        store: SwiftDataStore, preferences: UserDefaultsPreferencesGateway,
        analytics: AnalyticsGateway,
        haptics: HapticsGateway
    ) {
        let environment = ProcessInfo.processInfo.environment
        let arguments = ProcessInfo.processInfo.arguments
        // Verification launches with `KS_CLOUD_ICONS=stub` get fixed answers only: no network, no on-device model.
        let intelligence: GiftIntelligenceGateway
        if environment["KS_CLOUD_ICONS"] == "stub" {
            intelligence = StubCloudGiftIconGateway()
        } else {
            intelligence = PreferredGiftIntelligenceGateway(
                cloud: CloudGiftIconGateway(preferences: preferences, analytics: analytics),
                onDevice: FoundationModelsGiftIntelligenceGateway(analytics: analytics))
        }
        var giftGateway: GiftGateway = Self.giftGateway(for: store, analytics: analytics)
        var peopleGateway: PeopleGateway = SwiftDataPeopleGateway(context: store.context)
        let iCloudBackup = Self.makeICloudBackup(
            environment: environment, arguments: arguments, analytics: analytics)
        #if DEBUG
            if let fault = LaunchFault(environment: environment, arguments: arguments) {
                giftGateway = fault.wrap(giftGateway)
                peopleGateway = fault.wrap(peopleGateway)
            }
        #endif
        self.init(
            giftGateway: giftGateway,
            peopleGateway: peopleGateway,
            preferences: preferences,
            intelligence: intelligence,
            launchEnvironment: environment,
            launchArguments: arguments,
            analytics: analytics,
            haptics: haptics,
            journalArchive: Self.makeJournalArchive(for: store),
            iCloudBackup: iCloudBackup,
            journalUpdates: SwiftDataJournalUpdateGateway(context: store.context),
            agentAccess: Self.makeAgentAccess(environment: environment, arguments: arguments, analytics: analytics)
        )
    }

    convenience init(
        store: SwiftDataStore,
        preferences: PreferencesGateway,
        intelligence: GiftIntelligenceGateway,
        launchEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        analytics: AnalyticsGateway = NoopAnalyticsGateway(),
        haptics: HapticsGateway = NoopHapticsGateway(),
        giftGateway: GiftGateway? = nil,
        peopleGateway: PeopleGateway? = nil,
        journalArchive: JournalArchiveGateway? = nil,
        iCloudBackup: ICloudBackupService? = nil,
        agentAccess: AgentAccessService? = nil
    ) {
        self.init(
            giftGateway: giftGateway ?? Self.giftGateway(for: store, analytics: analytics),
            peopleGateway: peopleGateway ?? SwiftDataPeopleGateway(context: store.context),
            preferences: preferences,
            intelligence: intelligence,
            launchEnvironment: launchEnvironment,
            analytics: analytics,
            haptics: haptics,
            journalArchive: journalArchive ?? Self.makeJournalArchive(for: store),
            iCloudBackup: iCloudBackup,
            journalUpdates: SwiftDataJournalUpdateGateway(context: store.context),
            agentAccess: agentAccess
        )
    }

    private static func makeJournalArchive(for store: SwiftDataStore) -> SwiftDataJournalArchiveGateway {
        SwiftDataJournalArchiveGateway(context: store.context, legacyGiftCurrency: store.legacyGiftCurrency)
    }

    /// The store's gift gateway. Gifts from 1.2.0 and earlier show in the store's migration currency even when
    /// saving it on them failed at open; that failure is reported here and does not stop the app.
    private static func giftGateway(for store: SwiftDataStore, analytics: AnalyticsGateway) -> SwiftDataGiftGateway {
        if let error = store.legacyGiftCurrencyError {
            analytics.report(AnalyticsFailure(operation: "migrate_gift_currency", error: error))
        }
        return SwiftDataGiftGateway(context: store.context, legacyGiftCurrency: store.legacyGiftCurrency)
    }

    init(
        giftGateway: GiftGateway,
        peopleGateway: PeopleGateway,
        preferences: PreferencesGateway,
        intelligence: GiftIntelligenceGateway,
        launchEnvironment: [String: String] = ProcessInfo.processInfo.environment,
        launchArguments: [String] = [],
        analytics: AnalyticsGateway = NoopAnalyticsGateway(),
        haptics: HapticsGateway = NoopHapticsGateway(),
        journalArchive: JournalArchiveGateway? = nil,
        iCloudBackup: ICloudBackupService? = nil,
        journalUpdates: JournalUpdateGateway? = nil,
        agentAccess: AgentAccessService? = nil
    ) {
        let (giftGateway, peopleGateway) = Self.applyingWriteFailures(
            gifts: giftGateway, people: peopleGateway, launchEnvironment: launchEnvironment)
        let suggestGift = SuggestGiftUseCase(intelligenceGateway: intelligence)

        self.preferences = preferences
        self.analytics = analytics
        self.haptics = haptics
        appDiscovery = AppDiscoveryIndexer(analytics: analytics)
        self.giftGateway = giftGateway
        self.peopleGateway = peopleGateway
        self.journalArchive = journalArchive
        self.iCloudBackup = iCloudBackup
        self.journalUpdates = journalUpdates
        self.agentAccess = agentAccess
        defaultCurrency = preferences.defaultCurrency
        router = AppRouter(launchEnvironment: launchEnvironment, analytics: analytics)
        reviewPrompt = Self.makeReviewPrompt(
            preferences: preferences, launchEnvironment: launchEnvironment, launchArguments: launchArguments)
        saveGiftUseCase = SaveGiftUseCase(giftGateway: giftGateway, suggestGift: suggestGift)
        self.suggestGift = suggestGift
        pendingGiftIcons = PendingGiftIcons(suggestGift: suggestGift, giftGateway: giftGateway)
        personRoster = PersonRoster(gateway: peopleGateway)

        // Verification launches can start without a viewpoint left over from an earlier run.
        if launchEnvironment["KS_RESET_SELF"] == "1" {
            preferences.setSelfPersonID(nil)
        }
        data.setSelfPerson(preferences.selfPersonID)
        reloadData()
        startICloudBackup()
        agentAccess?.start(journal: self)
    }

    /// Debug verification launches can make writes fail on purpose (`KS_FAIL_SAVE`, `KS_FAIL_DELETE`) to show
    /// the error states; Release ignores both.
    private static func applyingWriteFailures(
        gifts: GiftGateway, people: PeopleGateway, launchEnvironment: [String: String]
    ) -> (GiftGateway, PeopleGateway) {
        #if DEBUG
            return WriteFailureInjection(launchEnvironment: launchEnvironment).wrap(gifts: gifts, people: people)
        #else
            return (gifts, people)
        #endif
    }

    /// Verification launches never ask for a rating, except `KS_REVIEW_PROMPT=ready`, which starts on
    /// the third day of use so the next new gift (with five gifts in total) shows the request.
    private static func makeReviewPrompt(
        preferences: PreferencesGateway, launchEnvironment: [String: String], launchArguments: [String]
    ) -> ReviewPromptUseCase {
        let isReadyLaunch = launchEnvironment["KS_REVIEW_PROMPT"] == "ready"
        if isReadyLaunch {
            let now = Date()
            preferences.setReviewPromptState(
                ReviewPromptState(
                    activeDays: 3,
                    lastActiveDay: ReviewPromptPolicy.dayKey(for: now, calendar: .autoupdatingCurrent),
                    firstActiveDate: now.addingTimeInterval(-2 * 86_400)))
        }
        return ReviewPromptUseCase(
            preferences: preferences,
            isEnabled: isReadyLaunch
                || !MonitoringConfiguration.isVerificationLaunch(launchEnvironment, arguments: launchArguments))
    }

    /// Loads gifts and people together and publishes them as one snapshot. When either fetch fails,
    /// the previous snapshot and the viewpoint stay as they were, and the screens offer a retry.
    @discardableResult
    func reloadData() -> Bool {
        let wasLoadFailing = data.isLoadFailing
        let gifts: [Gift]
        let people: PeopleSnapshot
        do {
            gifts = try giftGateway.loadGifts()
        } catch {
            noteLoadFailure(operation: "load_gifts", error: error)
            return false
        }
        do {
            people = try peopleGateway.loadPeople()
        } catch {
            noteLoadFailure(operation: "load_people", error: error)
            return false
        }
        data.replaceSnapshot(gifts: gifts, people: people)
        // The viewpoint goes away with its person, including when they were deleted elsewhere.
        if let selfID = data.selfPersonID, !people.people.contains(where: { $0.id == selfID }) {
            setSelfPerson(nil)
        }
        publishAnalyticsContext()
        iCloudBackup?.journalChanged()
        agentAccess?.journalChanged()
        // A journal that only now loaded may be an empty reinstall with a backup to offer, and has missed the
        // agents' changes.
        if wasLoadFailing {
            lookForBackupToRestore()
            syncAgentChanges()
        }
        return true
    }

    /// While the last load failed the screens show older records, so a change loads again first and is
    /// refused when that fails too: it must not be checked against, or write over, newer stored data.
    func refreshStaleSnapshot() -> Bool {
        guard data.isLoadFailing || !data.hasLoadedSnapshot else { return true }
        return reloadData()
    }

    private func noteLoadFailure(operation: String, error: Error) {
        analytics.report(
            AnalyticsFailure(
                operation: operation, error: error,
                details: ["has_snapshot": .bool(data.hasLoadedSnapshot)]))
        data.noteLoadFailed()
    }

    /// Counts and preferences that travel with every event and crash report.
    private func publishAnalyticsContext() {
        analytics.update(
            AnalyticsContext(
                giftsCount: data.gifts.count,
                peopleCount: data.people.count,
                hasViewpoint: data.selfPersonID != nil,
                currency: defaultCurrency.code))
    }

    @discardableResult
    func continueAppDiscovery(_ activity: NSUserActivity) -> Bool {
        // Spotlight already opens this scene. Keep navigation and any draft intact.
        let recognized = AppDiscoveryIndexer.recognizes(activity)
        if recognized { analytics.track(.openedFromSpotlight) }
        return recognized
    }

    /// Saves the gift and says whether it was stored. Only a stored gift counts as saved and plays the
    /// success haptic; after a failure the store is unchanged and the same input can be saved again.
    /// `iconRequest` is an icon inference that had not answered yet: once the gift is stored the app
    /// keeps following it and gives the gift its icon when the answer arrives.
    @discardableResult
    func saveGift(_ input: SaveGiftInput, iconRequest: GiftIconRequest? = nil) -> GiftSaveResult {
        guard input.canSave else { return .invalid }
        let mode: GiftSheetMode = input.editingGiftID == nil ? .create : .edit
        analytics.track(.giftSaveAttempted(mode: mode))
        // A save against records that could not be reloaded fails like a refused write: the sheet keeps the
        // draft and shows the error. The load failure itself was already reported by `reloadData`.
        guard refreshStaleSnapshot() else {
            analytics.track(.giftSaveFailed(mode: mode))
            haptics.play(.error)
            reviewPrompt.noteSetback()
            return .failed
        }
        // Read only now: the refresh above may have brought a late icon the sheet never saw.
        let input = input.keepingStoredIcon(of: data.gifts)
        let gift: Gift
        do {
            guard let saved = try saveGiftUseCase.execute(input) else { return .invalid }
            gift = saved
        } catch {
            analytics.report(AnalyticsFailure(operation: "save_gift", error: error))
            analytics.track(.giftSaveFailed(mode: mode))
            haptics.play(.error)
            reviewPrompt.noteSetback()
            return .failed
        }
        reloadData()
        analytics.track(.giftSaved(giftSavedProperties(for: gift, input: input)))
        haptics.play(.success)
        pendingGiftIcons.giftSaved(gift, keepsStoredEmoji: input.icon.keepsStored, iconRequest: iconRequest) {
            [weak self] result, request in
            self?.lateIconArrived(result, for: request, giftID: gift.id)
        }
        if input.editingGiftID == nil {
            reviewPrompt.newGiftSaved(giftsCount: data.gifts.count, peopleCount: data.people.count)
        }
        return .saved
    }

    // MARK: - Icons that arrive after Save

    /// Stores the late icon on the gift unless the gift moved on meanwhile. Like any change, it is not
    /// written over records that could not be reloaded; the gift then keeps the icon it was saved with.
    func lateIconArrived(_ result: GiftIntelligenceResult?, for request: GiftIconRequest, giftID: String) {
        analytics.track(
            .giftSuggestionCompleted(
                provider: result?.provider ?? .cloud,
                hasIcon: result?.emoji != nil,
                hasPrice: result?.value != nil,
                latencyMilliseconds: Int(Date().timeIntervalSince(request.startedAt) * 1_000),
                afterSave: true))
        guard let emoji = result?.emoji, refreshStaleSnapshot() else { return }
        do {
            guard try pendingGiftIcons.applyLateIcon(emoji, for: request, giftID: giftID, gifts: data.gifts)
            else { return }
        } catch {
            analytics.report(AnalyticsFailure(operation: "save_late_gift_icon", error: error))
            return
        }
        reloadData()
    }

    // MARK: - App Store rating request

    func sceneBecameActive() {
        isSceneActive = true
        refreshToday()
        reviewPrompt.appBecameActive()
        lookForBackupToRestore()
        syncAgentChanges()
    }

    func refreshToday(now: Date = Date()) {
        let day = buildInsights.calendar.startOfDay(for: now)
        if day != today { today = day }
    }

    /// Control Center, a notification or the app switcher covers the app.
    func sceneBecameInactive() {
        isSceneActive = false
    }

    func sceneEnteredBackground() {
        isSceneActive = false
        reviewPrompt.appEnteredBackground()
        iCloudBackup?.flushPendingBackup()
        agentAccess?.flushPendingChanges()
    }

    /// Asks for an App Store rating a moment after a new gift lands on Home, unless the user has
    /// moved on in the meantime: left Home, opened the gift sheet again or a year review, or left the app. `present` asks
    /// the system for its sheet; it runs at most once per pending request, however many windows wait for it.
    /// Cancelling the wait leaves the request pending.
    func presentPendingReviewRequest(
        pause: @MainActor () async -> Void = { try? await Task.sleep(for: .seconds(2)) },
        present: () -> Void
    ) async {
        guard reviewPrompt.isRequestPending else { return }
        // Lets the gift sheet finish closing and the saved gift show up before the system sheet.
        await pause()
        // Another window of the app may have taken this moment already.
        guard !Task.isCancelled, reviewPrompt.isRequestPending else { return }
        // Only Home is checked: the other tabs' sheets (Add person, Rename, Insights pickers) live there.
        guard isSceneActive, router.tab == .home, router.giftSheet == nil, router.yearReview == nil else {
            reviewPrompt.requestSkipped()
            return
        }
        present()
        guard
            let event = reviewPrompt.requestPresented(
                giftsCount: data.gifts.count, peopleCount: data.people.count)
        else { return }
        analytics.track(event)
    }

    private func giftSavedProperties(for gift: Gift, input: SaveGiftInput) -> GiftSavedProperties {
        let direction: GiftSavedDirection
        if let selfID = data.selfPersonID {
            switch gift.direction(relativeTo: selfID) {
            case .received: direction = .received
            case .given: direction = .given
            case nil: direction = .unrelated
            }
        } else {
            direction = .noViewpoint
        }
        return GiftSavedProperties(
            mode: input.editingGiftID == nil ? .create : .edit,
            direction: direction,
            iconSource: input.icon.isPicked ? .user : .inferred,
            valueSource: input.price.source,
            occasion: OccasionCatalog.analyticsLabel(for: gift.occasion),
            currency: gift.currency.code,
            paidByYou: gift.paidByYou,
            dateOffset: GiftDateOffset.bucket(for: gift.date, today: AppDate.today),
            giftsCount: data.gifts.count)
    }

    /// Deletes the gift and says whether it is gone; after a failure it is still stored and shown.
    @discardableResult
    func deleteGift(id: String, source: GiftDeletionSource) -> DeletionResult {
        guard refreshStaleSnapshot() else {
            haptics.play(.error)
            reviewPrompt.noteSetback()
            return .failed
        }
        do {
            try giftGateway.deleteGift(id: id)
        } catch {
            analytics.report(AnalyticsFailure(operation: "delete_gift", error: error))
            haptics.play(.error)
            reviewPrompt.noteSetback()
            reloadData()
            return .failed
        }
        reviewPrompt.noteSetback()
        pendingGiftIcons.giftsRemoved([id])
        reloadData()
        analytics.track(.giftDeleted(source: source, giftsCount: data.gifts.count))
        return .deleted
    }

    /// People ordered for a picker by recent use in `role`; `data.gifts` is reloaded after every save and delete.
    func rankedPeople(for role: PersonPickerRole) -> [Person] {
        rankPickerOptions.rankPeople(data.people, by: role, in: data.gifts)
    }

    var rankedOccasions: [Occasion] {
        rankPickerOptions.rankOccasions(data.occasions, in: data.gifts)
    }

    /// People for an Insights picker: the current choice, then recent picks in that picker, then alphabetical.
    func insightsPickerPeople(for slot: InsightsPickerSlot, selectedID: String?) -> [Person] {
        rankPickerOptions.rankPeople(
            buildInsights.alphabetical(data.people),
            selectedID: selectedID,
            recentIDs: preferences.recentInsightsPicks(for: slot))
    }

    func recordInsightsPick(_ id: String, for slot: InsightsPickerSlot) {
        let recent = rankPickerOptions.recordingPick(id, in: preferences.recentInsightsPicks(for: slot))
        preferences.setRecentInsightsPicks(recent, for: slot)
        analytics.track(.insightsPersonPicked(slot: slot.rawValue))
    }

    /// Creates the person, or returns the existing one with that name without counting a creation.
    func createPerson(
        name: String, imageData: Data? = nil, birthday: Birthday? = nil, source: PersonCreationSource
    ) -> String? {
        guard refreshStaleSnapshot() else { return nil }
        let id: String?
        do {
            id = try personRoster.create(
                name: name, imageData: imageData, birthday: birthday, current: data.peopleSnapshot)
        } catch {
            analytics.report(AnalyticsFailure(operation: "create_person", error: error))
            reloadData()
            return nil
        }
        let existedBefore = id.map { candidate in data.people.contains { $0.id == candidate } } ?? true
        reloadData()
        if id != nil, !existedBefore {
            analytics.track(.personCreated(source: source, peopleCount: data.people.count))
            haptics.play(.success)
        }
        return id
    }

    /// A taken name finds the stored person, but throws `PersonUpdateError.duplicateName` when the draft has a photo or
    /// birthday that would be lost; a retry after a partial failure has the stored ones. The person stays stored when only the viewpoint failed.
    @discardableResult
    func addPerson(_ draft: PersonDraft, source: PersonCreationSource) throws -> String {
        guard refreshStaleSnapshot() else { throw StaleSnapshotError() }
        let nameKey = PersonRoster.nameKey(draft.name)
        if draft.imageData != nil || draft.birthday != nil,
            data.people.contains(where: {
                PersonRoster.nameKey($0.name) == nameKey
                    && ($0.imageData != draft.imageData || $0.birthday != draft.birthday)
            })
        {
            throw PersonUpdateError.duplicateName
        }
        guard
            let id = createPerson(
                name: draft.name, imageData: draft.imageData, birthday: draft.birthday, source: source)
        else {
            throw CocoaError(.validationMissingMandatoryProperty)
        }
        if draft.isSelf, !markSelf(true, personID: id) {
            throw StaleSnapshotError()
        }
        return id
    }

    func updatePerson(id: String, _ draft: PersonDraft) throws {
        guard refreshStaleSnapshot() else { throw StaleSnapshotError() }
        let previous = data.people.first { $0.id == id }
        do {
            try personRoster.update(
                id: id, name: draft.name, imageData: draft.imageData, birthday: draft.birthday,
                current: data.peopleSnapshot)
        } catch {
            // A duplicate name is the user's to fix; only unexpected failures are reported.
            if !(error is PersonUpdateError) {
                analytics.report(AnalyticsFailure(operation: "update_person", error: error))
            }
            throw error
        }
        reloadData()
        analytics.track(
            .personUpdated(
                nameChanged: previous?.name != draft.name.trimmingCharacters(in: .whitespaces),
                photo: Self.photoChange(from: previous?.imageData, to: draft.imageData)))
        haptics.play(.success)
        if draft.isSelf != data.isSelf(id), !markSelf(draft.isSelf, personID: id) {
            throw StaleSnapshotError()
        }
    }

    static func photoChange(from previous: Data?, to current: Data?) -> PersonPhotoChange {
        switch (previous, current) {
        case (nil, nil): .unchanged
        case (nil, .some): .added
        case (.some, nil): .removed
        case (.some(let before), .some(let after)): before == after ? .unchanged : .replaced
        }
    }

    /// Deletes the person with their gifts and says whether they are gone; after a failure the person,
    /// their gifts and the viewpoint are unchanged.
    @discardableResult
    func deletePerson(id: String, source: PersonDeletionSource) -> DeletionResult {
        guard refreshStaleSnapshot() else {
            haptics.play(.error)
            reviewPrompt.noteSetback()
            return .failed
        }
        let removedGiftIDs = PersonGiftHistory(personID: id, gifts: data.gifts).all.map(\.id)
        let giftsRemoved = removedGiftIDs.count
        let deleted: Bool
        do {
            try personRoster.delete(id: id)
            deleted = true
            // Their gifts went with them, so nothing waits for those icons any more.
            pendingGiftIcons.giftsRemoved(removedGiftIDs)
        } catch {
            analytics.report(AnalyticsFailure(operation: "delete_person", error: error))
            haptics.play(.error)
            deleted = false
        }
        // Removing someone, or failing to, is not a moment to ask for a rating.
        reviewPrompt.noteSetback()
        // Clear the viewpoint before reloading so a failing reload cannot leave it pointing at a deleted person.
        if deleted, data.isSelf(id) {
            setSelfPerson(nil)
        }
        reloadData()
        guard deleted else { return .failed }
        analytics.track(.personDeleted(source: source, giftsRemoved: giftsRemoved, peopleCount: data.people.count))
        return .deleted
    }

    /// Applies the "This is me" choice made on the person screen.
    /// Says whether the person now is (or is not) the viewpoint as asked.
    @discardableResult
    func markSelf(_ isSelf: Bool, personID id: String) -> Bool {
        if isSelf {
            guard !data.isSelf(id) else { return true }
            // Only someone in a current snapshot can become the viewpoint, never a person deleted while
            // loading kept failing. Clearing the viewpoint needs no check.
            guard refreshStaleSnapshot(), data.people.contains(where: { $0.id == id }) else {
                haptics.play(.error)
                return false
            }
            setSelfPerson(id)
        } else if data.isSelf(id) {
            setSelfPerson(nil)
        } else {
            return true
        }
        analytics.track(.viewpointChanged(isSet: isSelf))
        publishAnalyticsContext()
        return true
    }

    /// Marks exactly one person as the user's viewpoint, or clears it with nil.
    func setSelfPerson(_ id: String?) {
        preferences.setSelfPersonID(id)
        data.setSelfPerson(id)
        iCloudBackup?.journalChanged()
        agentAccess?.journalChanged()
    }

    /// A restore into an empty journal brings back the backup's default currency and viewpoint, without
    /// counting as the user changing them.
    func applyRestoredPreferences(currency: SupportedCurrency?, selfPersonID: String?) {
        if let currency, currency != defaultCurrency {
            preferences.setCurrencyCode(currency.code)
            defaultCurrency = currency
        }
        if let selfPersonID {
            setSelfPerson(selfPersonID)
        }
    }

    /// Changes only the currency new gifts start in; saved gifts keep their amounts and currencies.
    func setDefaultCurrency(_ currency: SupportedCurrency) {
        guard defaultCurrency != currency else { return }
        preferences.setCurrencyCode(currency.code)
        defaultCurrency = currency
        analytics.track(.currencyChanged(currency: currency.code))
        publishAnalyticsContext()
        iCloudBackup?.journalChanged()
    }
}

/// A change was refused because the records on screen could not be brought up to date first.
struct StaleSnapshotError: Error {}
