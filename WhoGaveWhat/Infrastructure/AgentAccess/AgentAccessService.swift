import AuthenticationServices
import Foundation
import Observation

/// The journal as agent access sees it.
@MainActor
protocol SyncedJournal: AnyObject {
    /// Nil before the journal has loaded and while loading fails.
    func snapshotForSync() -> JournalSnapshot?
    /// Stores all the edits in one save, or throws and stores none.
    func apply(_ edits: JournalEdits) throws
    /// Puts a separate copy of the journal as it is now in the person's iCloud, when they use the iCloud backup.
    func setAsideCopy() async throws
}

/// Lets the person's AI agents work with the journal while the app is closed: signs in to the server with a passkey and
/// keeps the server's copy of the journal equal to the one on the phone.
///
/// A sync runs when the app comes to the foreground, a few seconds after a change and when the app goes to the
/// background. `JournalSync` decides what it sends and changes. The sync state is saved only after the journal, so
/// whatever fails in between is repeated by the next sync, which the server and the merge both take without harm.
@MainActor
@Observable
final class AgentAccessService {
    enum Problem: Equatable {
        case offline
        /// The server takes no new accounts.
        case noPlaces
        case unknownPasskey
        /// The passkey cannot decrypt the server's copy.
        case passkeyWithoutKey
        /// The journal is larger than the server allows.
        case journalFull
        case tooManyAgents
        /// The iCloud copy that has to come before agents' deletions could not be written.
        case copyFailed
        case tryLater
    }

    private(set) var status: AgentAccessStatus
    private(set) var lastSyncedAt: Date?
    private(set) var problem: Problem?
    /// Whether `problem` stopped a sync, so another sync is the way to try again.
    private(set) var isSyncProblem = false
    private(set) var isSyncing = false
    /// A sign-in, the switch or the deletion waits for its answer.
    private(set) var isBusy = false
    /// Nil until the list has loaded.
    private(set) var agents: [ConnectedAgent]?

    /// More than enough for the largest journal the server takes.
    private static let maximumRounds = 150

    @ObservationIgnored private let storage: AgentAccessStorage
    @ObservationIgnored private let server: JournalServer
    @ObservationIgnored private let analytics: AnalyticsGateway
    @ObservationIgnored private let debounce: Duration
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let reportUnknownPasskey: (Data) async -> Void
    @ObservationIgnored private weak var journal: SyncedJournal?
    @ObservationIgnored private var state: JournalSync
    @ObservationIgnored private var reportedOperations: Set<String> = []
    /// Grows with every request for the list and every change of it, so that a late answer is not taken for the latest.
    @ObservationIgnored private var agentListVersion = 0
    @ObservationIgnored private lazy var schedule = BackupSchedule(
        debounce: debounce, write: { [weak self] in await self?.sync() }, onFinish: {})

    init(
        storage: AgentAccessStorage,
        server: JournalServer,
        analytics: AnalyticsGateway,
        debounce: Duration = .seconds(3),
        now: @escaping () -> Date = { Date() },
        reportUnknownPasskey: @escaping (Data) async -> Void = Passkeys.reportUnknown
    ) {
        self.storage = storage
        self.server = server
        self.analytics = analytics
        self.debounce = debounce
        self.now = now
        self.reportUnknownPasskey = reportUnknownPasskey
        status = storage.status
        lastSyncedAt = storage.lastSyncedAt
        state = storage.loadSync()
    }

    /// Only people who test the app get agent access for now.
    static func isAvailable(in configuration: MonitoringConfiguration) -> Bool {
        (configuration.isTestFlight || configuration.isDebugBuild) && !configuration.isVerificationLaunch
    }

    func start(journal: SyncedJournal) {
        self.journal = journal
        journalChanged()
    }

    // MARK: - Turning on and off

    /// Signs in with a passkey: a new one, which creates the account, or the one the person already has.
    /// `usePasskey` shows the system sheet.
    func signIn(
        _ ceremony: PasskeyCeremony, usePasskey: (PasskeyOptions) async throws -> PasskeyCredential
    ) async {
        await perform("agent_sign_in") {
            let session = try await openSession(ceremony, usePasskey: usePasskey)
            // Agents may have been turned off before the last session ended.
            if ceremony == .login { try await server.setAgentsEnabled(true, token: session.token) }
            try storage.save(session)
            // The same account goes on from where its last session ended, with the changes made since.
            if state.passkeyID != session.passkeyID { state = JournalSync(passkeyID: session.passkeyID) }
            saveState()
            status = .on
            storage.status = .on
            analytics.track(.agentAccessToggled(isOn: true))
        }
        await syncNow()
    }

    private func openSession(
        _ ceremony: PasskeyCeremony, with passkeyID: Data? = nil,
        usePasskey: (PasskeyOptions) async throws -> PasskeyCredential
    ) async throws -> AgentSession {
        var options = try await server.passkeyOptions(for: ceremony)
        options.passkeyID = passkeyID
        let credential: PasskeyCredential
        do {
            credential = try await usePasskey(options)
        } catch let error as PasskeyWithoutSecret {
            if let id = error.newPasskeyID { await reportUnknownPasskey(id) }
            throw error
        }
        let cipher = credential.secret.map(JournalCipher.init(passkeySecret:))
        if cipher == nil, ceremony == .login { throw PasskeyWithoutSecret() }
        do {
            let token = try await server.signIn(ceremony, with: credential, keyHash: cipher?.keyHash)
            if let cipher { return AgentSession(token: token, passkeyID: credential.id, key: cipher.keyData) }
        } catch let error as JournalServerError {
            // The passkey opens nothing: its account is gone, or was refused right after the passkey was made.
            if error.code == "unknown_passkey" || (ceremony == .register && error.status == 403) {
                await reportUnknownPasskey(credential.id)
            }
            throw error
        }
        // The new passkey gives its secret only once it is used. If the person stops here, they have an account to sign in to.
        status = .expired
        storage.status = .expired
        return try await openSession(.login, with: credential.id, usePasskey: usePasskey)
    }

    /// Off keeps agents out and stops syncing. The session, the server's copy and the sync state stay, so turning
    /// access on again goes on from there.
    func setEnabled(_ isOn: Bool) async {
        guard isOn != (status == .on) else { return }
        let isDone = await perform("agent_access_switch") {
            guard let session = storage.session else { return endSession(as: .expired) }
            // The switch moves at once and comes back if the server was not reached.
            let previous = status
            status = isOn ? .on : .off
            do {
                try await server.setAgentsEnabled(isOn, token: session.token)
            } catch {
                status = previous
                throw error
            }
            storage.status = status
            analytics.track(.agentAccessToggled(isOn: isOn))
        }
        // A sync that works would hide why the switch went back.
        if isDone { await syncNow() }
    }

    /// Erases the server's copy and signs out. The journal on the phone stays.
    func deleteServerData() async {
        await perform("agent_data_deletion") {
            guard let session = storage.session else { return endSession(as: .expired) }
            do {
                try await server.deleteAccount(token: session.token)
            } catch let error as JournalServerError where error.isSignedOut {
                // Already erased, for example when the answer to an earlier try was lost.
            }
            if status == .on { analytics.track(.agentAccessToggled(isOn: false)) }
            endSession(as: .signedOut)
            await reportUnknownPasskey(session.passkeyID)
        }
    }

    // MARK: - Agents

    /// Without a connection the list stays as it was.
    func loadAgents() async {
        guard status == .on || status == .off, let session = storage.session else { return }
        agentListVersion += 1
        let version = agentListVersion
        func isLatest() -> Bool { storage.session == session && version == agentListVersion }
        do {
            let list = try await server.agents(token: session.token)
            if isLatest() { agents = list }
        } catch let error as JournalServerError where isLatest() {
            if error.isSignedOut { return endSession(as: .expired) }
            report(error, operation: "list_agents")
        } catch {}
    }

    /// A key for one more agent, with that agent's ID. The key is not kept anywhere, so it can be shown only now.
    func createAgentKey(named name: String) async -> (agentID: ConnectedAgent.ID, key: AgentKey)? {
        var created: (ConnectedAgent.ID, AgentKey)?
        await perform("create_agent_key") {
            guard let session = storage.session else { return endSession(as: .expired) }
            let key = AgentKey()
            let id = try await server.add(key.registration(named: name, opening: session.cipher), token: session.token)
            // The key of a session that has ended meanwhile must not appear in the next one.
            if storage.session == session { created = (id, key) }
        }
        return created
    }

    func disconnect(_ agent: ConnectedAgent) async {
        await perform("disconnect_agent") {
            guard let session = storage.session else { return endSession(as: .expired) }
            try await server.disconnectAgent(agent.id, token: session.token)
            agentListVersion += 1
            agents?.removeAll { $0.id == agent.id }
        }
    }

    /// Runs one action of the person, and only one at a time. Says whether it succeeded.
    @discardableResult
    private func perform(_ operation: String, _ action: () async throws -> Void) async -> Bool {
        guard !isBusy else { return false }
        isBusy = true
        defer { isBusy = false }
        problem = nil
        isSyncProblem = false
        do {
            try await action()
            return true
        } catch {
            handle(error, operation: operation)
            return false
        }
    }

    private func endSession(as status: AgentAccessStatus) {
        schedule.cancelPending()
        self.status = status
        storage.status = status
        problem = nil
        // A session that could not be removed is ignored in this status.
        try? storage.save(nil)
        if status == .signedOut {
            state = JournalSync()
            saveState()
        }
        lastSyncedAt = nil
        storage.lastSyncedAt = nil
        agents = nil
    }

    // MARK: - Syncing

    /// Something in the journal changed: notice when, and send it once the changes stop for a moment. While access is
    /// off or the session has ended, the change is only noticed.
    func journalChanged() {
        guard status != .signedOut, let snapshot = journal?.snapshotForSync() else { return }
        note(snapshot)
        // A running sync looks for new changes itself before it ends.
        if status == .on, !isSyncing, state.hasChanges(in: snapshot) { schedule.writeAfterPause() }
    }

    /// Sends the phone's changes and takes the server's.
    func syncNow() async {
        guard status == .on else { return }
        await schedule.writeNow()
    }

    /// The app is going to the background: send a waiting change now instead of after the pause.
    func flushPendingChanges() {
        schedule.flushInBackground(taskName: "Agent access sync")
    }

    private func sync() async {
        guard status == .on, let journal, journal.snapshotForSync() != nil else { return }
        guard let session = storage.session else { return endSession(as: .expired) }
        isSyncing = true
        defer { isSyncing = false }
        do {
            for _ in 0..<Self.maximumRounds {
                guard let before = journal.snapshotForSync().map(note) else { return }
                let request = state.request(for: before)
                let response = try await server.sync(request, session: session)
                guard try await take(response, to: request, before: before, session: session),
                    let after = journal.snapshotForSync().map(note)
                else { return }
                if !state.hasChanges(in: after) { break }
            }
            lastSyncedAt = now()
            storage.lastSyncedAt = lastSyncedAt
            problem = nil
        } catch {
            guard isCurrent(session) else { return }
            isSyncProblem = true
            handle(error, operation: "sync_agent_changes")
        }
    }

    /// Stores what the server answered. Says no when the answer is not wanted any more or the journal cannot take it.
    private func take(
        _ response: JournalSyncResponse, to request: JournalSyncRequest, before: JournalSnapshot, session: AgentSession
    ) async throws -> Bool {
        func merge() -> (state: JournalSync, edits: JournalEdits)? {
            guard isCurrent(session), let now = journal?.snapshotForSync() else { return nil }
            var merged = state
            let edits = merged.merge(response, to: request, before: before, now: now)
            return (merged, edits)
        }
        guard var result = merge() else { return false }
        var copied: JournalSnapshot?
        // The journal may change while the copy is written, and a deleted person takes their newest gifts along.
        while result.edits.deletesRecords, let current = journal?.snapshotForSync(), current != copied {
            do {
                try await journal?.setAsideCopy()
            } catch {
                throw CopyFailure(reason: error)
            }
            copied = current
            guard let latest = merge() else { return false }
            result = latest
        }
        // Applying reports a change of the journal, which has to be compared with the new state.
        let previous = state
        state = result.state
        if !result.edits.isEmpty {
            do {
                try journal?.apply(result.edits)
            } catch {
                state = previous
                throw error
            }
        }
        saveState()
        return true
    }

    private struct CopyFailure: Error {
        let reason: Error
    }

    /// False once access was turned off, or the session has ended, while a request was on its way.
    private func isCurrent(_ session: AgentSession) -> Bool {
        status == .on && storage.session == session
    }

    @discardableResult
    private func note(_ snapshot: JournalSnapshot) -> JournalSnapshot {
        let previous = state
        let noted = state.note(snapshot, at: now())
        if state != previous { saveState() }
        return noted
    }

    private func saveState() {
        do {
            try storage.save(state)
        } catch {
            report(error, operation: "save_agent_sync_state")
        }
    }

    // MARK: - Problems

    private func handle(_ error: Error, operation: String) {
        switch error {
        case let error as JournalServerError:
            if error.isSignedOut { return endSession(as: .expired) }
            switch error.code {
            case "accounts_full": problem = .noPlaces
            case "unknown_passkey": problem = .unknownPasskey
            case "wrong_key": problem = .passkeyWithoutKey
            case "too_many_agents": problem = .tooManyAgents
            case "agents_off":
                // Turned off on another device.
                status = .off
                storage.status = .off
            case "journal_full": problem = .journalFull
            case "rate_limited": problem = .tryLater
            default:
                problem = .tryLater
                report(error, operation: operation, details: ["status": .int(error.status), "code": .string(error.code)])
            }
        case let error as ASAuthorizationError where error.code == .canceled:
            break
        case is CancellationError:
            break
        case is PasskeyWithoutSecret:
            problem = .passkeyWithoutKey
        case is URLError:
            problem = .offline
        case let error as CopyFailure:
            problem = .copyFailed
            report(error.reason, operation: "set_aside_backup")
        default:
            problem = .tryLater
            report(error, operation: operation)
        }
    }

    /// Reports each operation once per launch: a failing sync would otherwise report after every change.
    private func report(_ error: Error, operation: String, details: [String: AnalyticsValue] = [:]) {
        guard reportedOperations.insert(operation).inserted else { return }
        analytics.report(AnalyticsFailure(operation: operation, error: error, details: details))
    }
}
